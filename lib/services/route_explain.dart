import 'package:flutter/foundation.dart' show immutable;
import 'package:latlong2/latlong.dart';

import '../models/obstacle.dart';
import '../models/route_option.dart';
import 'geo_utils.dart';
import 'map_announcements.dart' show metersFromStartText;
import 'route_warnings.dart';

/// Un segno sulla mappa per un avviso: il tratto da colorare (vuoto per gli
/// avvisi con la sola posizione, come i cordoli) e il punto dell'icona.
@immutable
class WarningMapMark {
  const WarningMapMark({
    required this.kind,
    required this.points,
    required this.center,
    required this.along,
    required this.place,
  });

  final RouteWarningKind kind;

  /// Il pezzo di percorso del tratto; vuoto se l'avviso ha solo una
  /// posizione.
  final List<LatLng> points;

  /// Dove va l'icona: a metà del tratto o nel punto dell'avviso.
  final LatLng center;

  /// Metri dalla partenza all'inizio del tratto o alla posizione.
  final double along;

  /// L'avviso e il tratto, per i testi (etichetta e lettore di schermo).
  final WarningPlace place;
}

/// I segni da disegnare sulla mappa per gli avvisi di [route], in ordine di
/// distanza dalla partenza: una linea colorata e un'icona al centro per ogni
/// tratto, la sola icona per i cordoli e i cantieri.
List<WarningMapMark> warningMapMarks(RouteOption route) {
  if (route.points.isEmpty || route.warnings.isEmpty) return const [];
  final measure = PolylineMeasure(route.points);
  return [
    for (final place in warningPlaces(route.warnings))
      if (place.segment case final segment?)
        WarningMapMark(
          kind: place.warning.kind,
          points: measure.slice(segment.from, segment.to),
          center: measure.pointAt(segment.center),
          along: segment.from,
          place: place,
        )
      else
        WarningMapMark(
          kind: place.warning.kind,
          points: const [],
          center: measure.pointAt(place.along),
          along: place.along,
          place: place,
        ),
  ];
}

/// Nome breve di un tipo di ostacolo per le frasi («gradino», «2 auto sul
/// marciapiede»): [plural] per più ostacoli dello stesso tipo. I tipi che non
/// sono nell'elenco (testi delle versioni precedenti) sono «ostacolo».
String obstacleShortName(String type, {required bool plural}) {
  final names = _obstacleShortNames[type];
  if (names == null) return plural ? 'ostacoli' : 'ostacolo';
  return plural ? names.$2 : names.$1;
}

const Map<String, (String, String)> _obstacleShortNames = {
  'Mancanza di rampa/ascensore': (
    'rampa o ascensore mancante',
    'rampe o ascensori mancanti',
  ),
  'Gradino che rende impossibile il passaggio': ('gradino', 'gradini'),
  'Tratto di strada troppo ripido': (
    'tratto troppo ripido',
    'tratti troppo ripidi',
  ),
  'Buche o pavimentazione accidentata': ('buche', 'buche'),
  'Tratto con sassi/ghiaia': ('sassi o ghiaia', 'sassi o ghiaia'),
  'Porte strette o con apertura difficile': ('porta stretta', 'porte strette'),
  'Tornelli non accessibili': ('tornello', 'tornelli'),
  'Palo o colonna lungo la via pedonale': ('palo', 'pali'),
  'Incrocio o passaggio con scarsa visibilità': (
    'incrocio poco visibile',
    'incroci poco visibili',
  ),
  'Mancanza di segnaletica adeguata': (
    'segnaletica mancante',
    'segnaletica mancante',
  ),
  kOutOfServiceType: ('ascensore fuori servizio', 'ascensori fuori servizio'),
  'Auto parcheggiata su scivolo o marciapiede': (
    'auto sul marciapiede',
    'auto sul marciapiede',
  ),
  'Cantieri con percorsi accessibili bloccati': ('cantiere', 'cantieri'),
  'Rifiuti o ingombri che ostruiscono il passaggio': ('ingombro', 'ingombri'),
};

/// Il nome della via a [along] metri dalla partenza di [route], dai passi
/// delle indicazioni; vuoto se non si sa.
String streetAt(RouteOption route, double along) {
  var end = 0.0;
  for (final step in route.steps) {
    end += step.distance;
    if (along < end) return step.streetName;
  }
  return '';
}

/// Il percorso più corto tra gli altri di [all] (non [recommended]); a parità
/// il primo della lista. `null` se non ce ne sono.
RouteOption? shortestAlternative(
  RouteOption recommended,
  List<RouteOption> all,
) {
  RouteOption? shortest;
  for (final other in all) {
    if (identical(other, recommended)) continue;
    if (shortest == null || other.distance < shortest.distance) {
      shortest = other;
    }
  }
  return shortest;
}

/// Perché il percorso consigliato è più lungo del più corto: quanto in più e
/// quali ostacoli e avvisi del più corto il consigliato non ha.
@immutable
class DetourExplanation {
  const DetourExplanation({required this.extraMeters, required this.avoided});

  /// Metri in più del consigliato rispetto al più corto.
  final double extraMeters;

  /// Che cosa si evita, per esempio «gradino in Via Roma».
  final List<String> avoided;

  /// «Più lungo di 300 m per evitare: gradino in Via Roma, 2 auto sul
  /// marciapiede».
  String get text =>
      'Più lungo di ${metersFromStartText(extraMeters)} per evitare: '
      '${avoided.join(', ')}';
}

/// Il riquadro «Più lungo di … per evitare: …» per il percorso [recommended]
/// (con gli altri in [all]), o `null` se non è il consigliato, usa i mezzi
/// pubblici, non è più lungo del più corto di almeno 10 m o non c'è un
/// ostacolo o un avviso del più corto che lui non ha.
DetourExplanation? detourExplanation(
  RouteOption recommended,
  List<RouteOption> all,
) {
  if (!recommended.isRecommended || recommended.usesTransit) return null;
  final shortest = shortestAlternative(recommended, all);
  if (shortest == null || shortest.usesTransit) return null;
  final extra = recommended.distance - shortest.distance;
  if (extra < 10) return null;

  final mine = {for (final hit in recommended.obstaclesOnRoute) hit.obstacle.id};
  // Gli ostacoli da sapere (segnaletica) non si «evitano».
  final hits = [
    for (final hit in shortest.obstaclesOnRoute)
      if ((hit.blocks || hit.obstacle.impact != ObstacleImpact.informs) &&
          !mine.contains(hit.obstacle.id))
        hit,
  ]..sort((a, b) => a.along.compareTo(b.along));

  final avoided = <String>[];
  // Ostacoli dello stesso tipo insieme, nell'ordine in cui si incontrano.
  final types = <String>[];
  for (final hit in hits) {
    if (!types.contains(hit.obstacle.type)) types.add(hit.obstacle.type);
  }
  for (final type in types) {
    final group = [
      for (final hit in hits)
        if (hit.obstacle.type == type) hit,
    ];
    final streets = {
      for (final hit in group) streetAt(shortest, hit.along),
    };
    final street = streets.length == 1 ? streets.first : '';
    final where = street.isEmpty ? '' : ' in $street';
    avoided.add(
      group.length == 1
          ? '${obstacleShortName(type, plural: false)}$where'
          : '${group.length} ${obstacleShortName(type, plural: true)}$where',
    );
  }

  final myKinds = {for (final warning in recommended.warnings) warning.kind};
  for (final warning in shortest.warnings) {
    if (myKinds.contains(warning.kind)) continue;
    final along = warning.segments.isNotEmpty
        ? warning.segments.first.from
        : (warning.positions.isNotEmpty ? warning.positions.first : null);
    final street = along == null ? '' : streetAt(shortest, along);
    final text =
        '${warning.shortLabel.toLowerCase()}${street.isEmpty ? '' : ' in $street'}';
    if (!avoided.contains(text)) avoided.add(text);
  }

  if (avoided.isEmpty) return null;
  return DetourExplanation(extraMeters: extra, avoided: avoided);
}

/// Salita, discesa e quote di un percorso, per il profilo altimetrico.
@immutable
class ElevationSummary {
  const ElevationSummary({
    required this.ascent,
    required this.descent,
    required this.min,
    required this.max,
    required this.samples,
  });

  /// Metri di salita e di discesa totali.
  final double ascent;
  final double descent;

  /// Quota minima e massima in metri.
  final double min;
  final double max;

  /// Fino a 60 campioni (metri dalla partenza, quota) per il disegno.
  final List<(double, double)> samples;

  /// «Sale di 24 m · scende di 12 m».
  String get text =>
      'Sale di ${ascent.round()} m · scende di ${descent.round()} m';

  /// Per il lettore di schermo.
  String get semanticsLabel =>
      'Profilo altimetrico: sale di ${ascent.round()} m, '
      'scende di ${descent.round()} m';
}

/// Il profilo altimetrico di un percorso con le quote [elevations] di ogni
/// punto di [points]; `null` se mancano o non sono una per punto.
ElevationSummary? elevationSummary(
  List<double> elevations,
  List<LatLng> points,
) {
  if (elevations.length < 2 || elevations.length != points.length) {
    return null;
  }
  var ascent = 0.0;
  var descent = 0.0;
  var low = elevations.first;
  var high = elevations.first;
  for (var i = 1; i < elevations.length; i++) {
    final delta = elevations[i] - elevations[i - 1];
    if (delta > 0) {
      ascent += delta;
    } else {
      descent -= delta;
    }
    if (elevations[i] < low) low = elevations[i];
    if (elevations[i] > high) high = elevations[i];
  }
  final measure = PolylineMeasure(points);
  const maxSamples = 60;
  final count = elevations.length;
  final picked = count <= maxSamples
      ? [for (var i = 0; i < count; i++) i]
      : [
          for (var k = 0; k < maxSamples; k++)
            ((k * (count - 1)) / (maxSamples - 1)).round(),
        ];
  return ElevationSummary(
    ascent: ascent,
    descent: descent,
    min: low,
    max: high,
    samples: [for (final i in picked) (measure.alongAtIndex(i), elevations[i])],
  );
}
