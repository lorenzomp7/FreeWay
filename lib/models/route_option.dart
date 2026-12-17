import 'package:flutter/foundation.dart' show immutable;
import 'package:latlong2/latlong.dart';

import 'disabled_parking.dart';
import 'obstacle.dart';
import 'transit.dart';

/// Singola manovra restituita da OSRM.
///
/// [instruction] è codificata come `tipo|modificatore|nome via` e viene
/// tradotta da `InstructionTranslator`.
class RouteStep {
  RouteStep({
    required this.instruction,
    required this.location,
    required this.maneuverType,
    required this.modifier,
    this.streetName = '',
    this.distance = 0,
    this.duration = 0,
  });

  final String instruction;
  final LatLng location;
  final String maneuverType;
  final String modifier;
  final String streetName;
  final double distance;
  final double duration;
}

/// Tipo di difficoltà lungo un percorso, ricavata dai dati di
/// OpenRouteService (pendenza, fondo stradale e tipo di via).
enum RouteWarningKind {
  steps,
  steepUp,
  steepDown,
  moderateSlope,
  roughSurface,
  construction,

  /// Strade principali con traffico intenso in quel momento (TomTom).
  busyRoad,

  /// Cordoli più alti del limite scelto, nel verso di marcia (OpenStreetMap
  /// tramite Overpass).
  highKerb,

  /// Cantieri e chiusure stradali in quel momento lungo il percorso (HERE,
  /// solo con un account). Riguardano le strade: non vuol dire che il
  /// marciapiede sia chiuso, quindi è un'informazione e non blocca.
  roadIncident,
}

/// Un tratto di un avviso: gli indici in [RouteOption.points] e i metri dalla
/// partenza (in auto dalla partenza in macchina).
@immutable
class WarningSegment {
  const WarningSegment({
    required this.fromIndex,
    required this.toIndex,
    required this.from,
    required this.to,
    this.value = 0,
  });

  /// Indice del primo e dell'ultimo punto del tratto.
  final int fromIndex;
  final int toIndex;

  /// Metri dalla partenza all'inizio e alla fine del tratto.
  final double from;
  final double to;

  /// Classe di pendenza di OpenRouteService (da -5 a 5, positiva in salita)
  /// o codice del fondo; 0 per gradini e lavori.
  final int value;

  double get meters => to - from;

  /// Metri dalla partenza a metà del tratto.
  double get center => (from + to) / 2;

  /// Lo stesso tratto spostato di [meters] e di [indexOffset] punti (per
  /// esempio dopo il tratto in auto).
  WarningSegment shifted(double meters, int indexOffset) => WarningSegment(
    fromIndex: fromIndex + indexOffset,
    toIndex: toIndex + indexOffset,
    from: from + meters,
    to: to + meters,
    value: value,
  );
}

/// Una difficoltà sul percorso con i metri che copre, come gli avvisi
/// "This route has stairs" o "Steep hill" delle indicazioni di Google Maps.
class RouteWarning {
  const RouteWarning(
    this.kind,
    this.meters, {
    this.detail = '',
    this.count = 0,
    this.limit = '',
    this.positions = const [],
    this.segments = const [],
  });

  final RouteWarningKind kind;
  final double meters;

  /// Dove sono i tratti dell'avviso, in ordine di distanza dalla partenza
  /// (pendenze, fondi, gradini e lavori di OpenRouteService). Vuoto per gli
  /// avvisi che hanno solo [positions] o nessuna posizione.
  final List<WarningSegment> segments;

  /// Lo stesso avviso con i tratti spostati di [meters] e di [indexOffset]
  /// punti, per il tratto a piedi dopo quello in auto. Le [positions] non si
  /// toccano: dei cordoli sono già misurate dalla partenza in auto.
  RouteWarning shifted(double meters, int indexOffset) => RouteWarning(
    kind,
    this.meters,
    detail: detail,
    count: count,
    limit: limit,
    positions: positions,
    segments: [for (final s in segments) s.shifted(meters, indexOffset)],
  );

  /// Dove sono i punti dell'avviso, in metri dalla partenza del percorso
  /// (in auto dalla partenza in macchina): per i cordoli, uno per ogni
  /// cordolo oltre i limiti. Vuoto se la posizione non si sa (avvisi che
  /// coprono tratti: per quelli valgono [RouteOption.terrainSpans]).
  final List<double> positions;

  /// Per il traffico: punti del percorso su strade trafficate. Per i
  /// cordoli: quanti superano i limiti.
  final int count;

  /// Per il fondo stradale: i tipi trovati, per esempio "ghiaia, sterrato".
  /// Per una pendenza entro i limiti: fino a quanto arriva ("fino al 10%").
  /// Per i cordoli: verso e altezza ("da scendere di 4 cm") o, se sono più
  /// di uno, la più alta ("fino a 6 cm").
  final String detail;

  /// Il limite personale superato, per esempio "7%": vuoto senza un profilo
  /// personale (a piedi) o se l'avviso non riguarda un limite. Per i
  /// cordoli: "3 cm".
  final String limit;

  /// Supera un limite scelto nelle "Opzioni del percorso": il percorso
  /// scende in classifica e non è «Consigliato».
  bool get overLimit =>
      limit.isNotEmpty &&
      (kind == RouteWarningKind.steepUp ||
          kind == RouteWarningKind.steepDown ||
          kind == RouteWarningKind.highKerb);

  /// Difficoltà che può rendere il percorso impraticabile in sedia a rotelle.
  bool get isHard =>
      kind != RouteWarningKind.moderateSlope &&
      kind != RouteWarningKind.roughSurface &&
      kind != RouteWarningKind.busyRoad &&
      kind != RouteWarningKind.roadIncident;

  String get _length => meters >= 1000
      ? '${(meters / 1000).toStringAsFixed(1).replaceAll('.', ',')} km'
      : '${(meters / 5).ceil() * 5} m';

  /// Testo breve, per la scheda del percorso.
  String get shortLabel {
    switch (kind) {
      case RouteWarningKind.steps:
        return 'Gradini';
      case RouteWarningKind.steepUp:
        return 'Salita ripida';
      case RouteWarningKind.steepDown:
        return 'Discesa ripida';
      case RouteWarningKind.moderateSlope:
        return 'Pendenza';
      case RouteWarningKind.roughSurface:
        return 'Fondo sconnesso';
      case RouteWarningKind.construction:
        return 'Lavori';
      case RouteWarningKind.busyRoad:
        return 'Traffico';
      case RouteWarningKind.highKerb:
        return 'Cordolo alto';
      case RouteWarningKind.roadIncident:
        return 'Cantieri';
    }
  }

  /// Testo completo, per l'elenco sotto le schede e per i lettori di schermo.
  String get label {
    switch (kind) {
      case RouteWarningKind.steps:
        return 'Gradini o scale per $_length';
      case RouteWarningKind.steepUp:
        return limit.isEmpty
            ? 'Salita ripida (oltre il 7%) per $_length'
            : 'Salita oltre il tuo limite ($limit) per $_length';
      case RouteWarningKind.steepDown:
        return limit.isEmpty
            ? 'Discesa ripida (oltre il 7%) per $_length'
            : 'Discesa oltre il tuo limite ($limit) per $_length';
      case RouteWarningKind.moderateSlope:
        return detail.isEmpty
            ? 'Pendenza del 4–6% per $_length'
            : 'Pendenza $detail (entro i tuoi limiti) per $_length';
      case RouteWarningKind.roughSurface:
        return detail.isEmpty
            ? 'Fondo sconnesso per $_length'
            : 'Fondo sconnesso ($detail) per $_length';
      case RouteWarningKind.construction:
        return 'Tratto in costruzione per $_length';
      case RouteWarningKind.busyRoad:
        final where = count == 1 ? 'in 1 punto' : 'in $count punti';
        return detail.isEmpty
            ? 'Strade trafficate $where, adesso'
            : 'Strade trafficate $where, adesso ($detail)';
      case RouteWarningKind.highKerb:
        return count > 1
            ? '$count cordoli oltre i tuoi limiti ($detail)'
            : 'Cordolo $detail (il tuo limite è $limit)';
      case RouteWarningKind.roadIncident:
        final what = count == 1
            ? '1 cantiere o chiusura stradale'
            : '$count cantieri o chiusure stradali';
        return detail.isEmpty
            ? '$what sul percorso, adesso (HERE)'
            : '$what sul percorso, adesso ($detail, HERE)';
    }
  }
}

/// Quanto sappiamo dell'accessibilità di un percorso in sedia a rotelle,
/// secondo il servizio che l'ha calcolato.
enum RouteDataLevel {
  /// OpenRouteService con pendenze, fondi e tipi di via.
  complete,

  /// Valhalla: vincoli per la sedia a rotelle, ma pochi avvisi sul terreno.
  partial,

  /// OSRM a piedi: nessun controllo per la sedia a rotelle.
  unverified,
}

extension RouteDataLevelText on RouteDataLevel {
  /// Per la riga «Calcolato con … · dati …».
  String get label => switch (this) {
    RouteDataLevel.complete => 'completi',
    RouteDataLevel.partial => 'parziali',
    RouteDataLevel.unverified => 'non verificati',
  };
}

/// Un ostacolo segnalato che il percorso incontra.
class ObstacleOnRoute {
  const ObstacleOnRoute(
    this.obstacle,
    this.along,
    this.offset, {
    this.blocks = false,
  });

  final Obstacle obstacle;

  /// Metri lungo il percorso dalla partenza al punto più vicino
  /// all'ostacolo.
  final double along;

  /// Metri tra l'ostacolo e il tracciato.
  final double offset;

  /// L'utente non lo può superare: in sedia a rotelle secondo «Ostacoli che
  /// non posso superare» (e voti, risposta di chi ha segnalato), a piedi se
  /// la sua gravità è «blocca». Conta nel costo e nell'accessibilità del
  /// tratto.
  final bool blocks;
}

/// Tipo di tratto del terreno con una posizione lungo il percorso.
enum TerrainKind {
  /// Pendenza: [TerrainSpan.value] è la classe `steepness` di
  /// OpenRouteService, da -5 a 5 (positiva in salita nel verso di marcia).
  slope,

  /// Fondo sconnesso: [TerrainSpan.value] è il codice `surface` di
  /// OpenRouteService.
  surface,

  /// Gradini o scale (anche scale mobili, da Valhalla).
  steps,

  /// Tratto in costruzione.
  construction,
}

/// Un tratto del percorso con una caratteristica del terreno, misurato in
/// metri dalla partenza del percorso (in auto dalla partenza in macchina).
///
/// A differenza di [RouteWarning], che somma i metri per tipo, dice dove
/// sta ogni tratto: serve all'accessibilità per pezzi (tratto peggiore) e
/// servirà agli avvisi sulla mappa e alla linea colorata per tratti.
class TerrainSpan {
  const TerrainSpan(
    this.kind,
    this.from,
    this.to, {
    this.value = 0,
    this.overLimit = false,
  });

  final TerrainKind kind;

  /// Inizio e fine del tratto, in metri dalla partenza ([from] ≤ [to]).
  final double from;
  final double to;

  /// Classe di pendenza (da -5 a 5) o codice del fondo di OpenRouteService;
  /// 0 per gradini e lavori.
  final int value;

  /// Per le pendenze: oltre i limiti scelti dalla persona nel verso di
  /// marcia.
  final bool overLimit;

  double get length => to - from;

  /// Lo stesso tratto spostato di [meters] (per esempio dopo il tratto in
  /// auto).
  TerrainSpan shifted(double meters) => TerrainSpan(
    kind,
    from + meters,
    to + meters,
    value: value,
    overLimit: overLimit,
  );
}

/// Quanta parte del percorso ha dati noti, secondo OpenRouteService.
@immutable
class RouteDataCoverage {
  const RouteDataCoverage({required this.surface});

  /// Quota della lunghezza, da 0 a 1, con il fondo stradale noto (codice
  /// `surface` diverso da 0, «sconosciuto»). La levigatezza non c'è tra i
  /// dati di OpenRouteService e la pendenza non ha un valore «sconosciuto».
  final double surface;

  /// Per esempio 45 per «Dati sul fondo per il 45% del tragitto».
  int get surfacePercent => (surface.clamp(0.0, 1.0) * 100).round();
}

/// Percorso pedonale proposto all'utente.
class RouteOption {
  RouteOption({
    required this.points,
    required this.distance,
    required this.duration,
    required this.steps,
    required this.index,
  });

  final List<LatLng> points;

  /// Distanza in metri.
  final double distance;

  /// Durata in secondi.
  final double duration;
  final List<RouteStep> steps;
  final int index;

  /// Ostacoli segnalati sul percorso, anche quelli che si superano.
  int obstacleCount = 0;

  /// Ostacoli sul percorso che l'utente non può superare (in sedia a
  /// rotelle, quelli di «Ostacoli che non posso superare»): pesano nel
  /// costo con cui si ordinano i percorsi e nel punteggio di accessibilità.
  int blockingCount = 0;

  /// Gli ostacoli segnalati sul percorso, in ordine di distanza dalla
  /// partenza. Serviranno per gli avvisi sulla mappa e per spiegare una
  /// deviazione.
  List<ObstacleOnRoute> obstaclesOnRoute = const [];

  bool isRecommended = false;
  String label = '';

  /// Difficoltà note lungo il tragitto, dalla più grave.
  ///
  /// Questa lista, [obstaclesOnRoute] e [terrainSpans] si sostituiscono
  /// sempre con una nuova lista e non si modificano sul posto: costo e
  /// accessibilità (`route_cost.dart`) si ricalcolano quando cambia la
  /// lista, non il suo contenuto.
  List<RouteWarning> warnings = const [];

  /// Tratti di pendenza, fondo sconnesso, gradini e lavori con la loro
  /// posizione (OpenRouteService; per Valhalla solo le scale).
  List<TerrainSpan> terrainSpans = const [];

  /// Quota in metri di ogni punto di [points] (OpenRouteService con
  /// `elevation`); vuota se il servizio non la dà.
  List<double> elevations = const [];

  /// Quanto sono noti i dati del percorso; solo OpenRouteService.
  RouteDataCoverage? dataCoverage;

  /// `true` se il servizio ha fornito pendenze e fondi stradali: senza questi
  /// dati (OSRM) l'assenza di avvisi non vuol dire che non ci siano difficoltà.
  bool hasTerrainData = false;

  /// Servizio che ha calcolato il percorso: `openrouteservice`, `valhalla`
  /// oppure `osrm`.
  String provider = '';

  /// In sedia a rotelle: quanto sono affidabili i dati di accessibilità.
  /// `null` se non classificato (a piedi, con i mezzi, solo in auto).
  RouteDataLevel? dataLevel;

  /// Nome del servizio da mostrare all'utente.
  String get providerName => switch (provider) {
    'openrouteservice' => 'OpenRouteService',
    'valhalla' => 'Valhalla (FOSSGIS)',
    'osrm' => 'OSRM',
    'transitous' => 'Transitous',
    'here' => 'HERE',
    _ => '',
  };

  /// In auto: il posto per disabili dove si lascia la macchina. Il tratto
  /// in auto arriva fino al punto [driveEndIndex] di [points]; da lì si
  /// prosegue in sedia a rotelle.
  DisabledParking? parking;
  int driveEndIndex = 0;

  /// Metri e secondi del tratto in sedia a rotelle dopo il parcheggio.
  double walkDistance = 0;
  double walkDuration = 0;

  bool get usesCar => driveEndIndex > 0;

  /// Con i mezzi pubblici: i tratti a piedi e sui mezzi, in ordine, e gli
  /// orari veri di partenza e di arrivo (comprese le attese).
  List<TransitLeg> transitLegs = const [];
  DateTime? departureTime;
  DateTime? arrivalTime;

  bool get usesTransit => transitLegs.isNotEmpty;

  /// Nessun percorso rispettava le opzioni scelte (pendenza, cordoli,
  /// fondo): questo è stato calcolato senza.
  bool ignoresPreferences = false;

  /// Lo stesso percorso con i tempi corretti dalla velocità personale
  /// ([factor] 0,75 = più lento, 1,25 = più veloce).
  RouteOption withPace(double factor) {
    if (factor == 1) return this;
    return RouteOption(
        points: points,
        distance: distance,
        duration: duration / factor,
        steps: [
          for (final s in steps)
            RouteStep(
              instruction: s.instruction,
              location: s.location,
              maneuverType: s.maneuverType,
              modifier: s.modifier,
              streetName: s.streetName,
              distance: s.distance,
              duration: s.duration / factor,
            ),
        ],
        index: index,
      )
      ..obstacleCount = obstacleCount
      ..blockingCount = blockingCount
      ..obstaclesOnRoute = obstaclesOnRoute
      ..isRecommended = isRecommended
      ..label = label
      ..warnings = warnings
      ..terrainSpans = terrainSpans
      ..elevations = elevations
      ..dataCoverage = dataCoverage
      ..hasTerrainData = hasTerrainData
      ..ignoresPreferences = ignoresPreferences
      ..provider = provider
      ..dataLevel = dataLevel
      ..parking = parking
      ..driveEndIndex = driveEndIndex
      ..walkDistance = walkDistance
      ..walkDuration = walkDuration / factor
      // Gli orari dei mezzi non dipendono dal passo.
      ..transitLegs = transitLegs
      ..departureTime = departureTime
      ..arrivalTime = arrivalTime;
  }

  int get hardWarningCount => warnings.where((w) => w.isHard).length;

  /// Ha tratti oltre i limiti scelti dalla persona, nel verso di marcia.
  bool get exceedsLimits => warnings.any((w) => w.overLimit);

  /// Punti su strade trafficate, dai dati del traffico in tempo reale.
  int get busyRoadCount => warnings
      .where((w) => w.kind == RouteWarningKind.busyRoad)
      .fold(0, (sum, w) => sum + w.count);

  String get distanceText {
    if (distance >= 1000) return '${(distance / 1000).toStringAsFixed(1)} km';
    return '${distance.round()} m';
  }

  String get durationText {
    final minutes = (duration / 60).round();
    if (minutes >= 60) return '${minutes ~/ 60}h ${minutes % 60}min';
    return '$minutes min';
  }

  // Costo unico, accessibilità media, tratto peggiore e `accessibilityScore`
  // sono nell'estensione `RouteScoring` di `services/route_cost.dart` (un
  // getter qui avrebbe la precedenza sull'estensione).
}
