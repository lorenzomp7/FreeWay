import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../models/obstacle.dart';
import '../models/route_option.dart';
import 'geo_utils.dart';
import 'route_cost_tuning.dart';
import 'route_warnings.dart' show roughSurfaceName;

// Costo unico dei percorsi (N°4) e accessibilità per pezzi con il tratto
// peggiore (N°64). Funzioni pure sui dati di RouteOption; le costanti sono
// in RouteCostTuning.

/// Perché un pezzo del percorso ha il suo punteggio. A parità di punteggio
/// vale la prima ragione di questo elenco.
enum StretchReason {
  steps('gradini o scale'),
  blockingObstacle('ostacolo che non puoi superare'),
  construction('lavori'),
  kerb('cordolo alto'),
  slopeOverLimit('pendenza oltre i tuoi limiti'),
  obstacle('ostacolo segnalato'),
  slope('pendenza'),
  rough('fondo sconnesso');

  const StretchReason(this.label);

  /// Testo per la scheda e per il lettore di schermo.
  final String label;
}

/// Un pezzo del percorso (al massimo [RouteCostTuning.pieceMeters]) con il
/// suo punteggio da 0 a 100, in metri dalla partenza del percorso.
@immutable
class RatedPiece {
  const RatedPiece(
    this.from,
    this.to,
    this.score, {
    this.reason,
    this.detail = '',
  });

  final double from;
  final double to;
  final int score;

  /// Il fattore più grave del pezzo; `null` se il punteggio è 100.
  final StretchReason? reason;

  /// Per esempio la pendenza ("salita 7–10%"), il fondo ("ghiaia") o il
  /// tipo di ostacolo.
  final String detail;

  double get length => to - from;
}

/// Il tratto peggiore del percorso: i pezzi consecutivi con il punteggio
/// più basso, a partire dal primo. [center] e [points] servono a centrare
/// la mappa e, in futuro, agli avvisi sulla mappa (N°7) e alla linea
/// colorata (N°14).
@immutable
class WorstStretch {
  const WorstStretch({
    required this.from,
    required this.to,
    required this.score,
    required this.reason,
    required this.center,
    required this.points,
    this.detail = '',
  });

  /// Inizio e fine in metri dalla partenza del percorso.
  final double from;
  final double to;
  final int score;
  final StretchReason reason;
  final String detail;

  /// Il punto a metà del tratto.
  final LatLng center;

  /// Il tratto come polilinea (inizio, vertici in mezzo, fine).
  final List<LatLng> points;

  /// Metri dalla partenza al centro del tratto.
  double get along => (from + to) / 2;
}

/// Accessibilità di un percorso: la media pesata sulla lunghezza dei pezzi
/// e il punteggio del pezzo peggiore, da 0 a 100.
@immutable
class RouteAccessibility {
  const RouteAccessibility({
    required this.average,
    required this.worst,
    this.stretch,
    this.reason,
  });

  final int average;
  final int worst;

  /// Dove sta il tratto peggiore; `null` se il minimo viene da un avviso
  /// senza posizione (per esempio un gradino di cui si sanno solo i metri)
  /// o se il percorso non ha difficoltà ([worst] 100).
  final WorstStretch? stretch;

  /// Perché il tratto peggiore è il peggiore; `null` con [worst] 100.
  final StretchReason? reason;
}

/// Il costo di un percorso in secondi, per componenti.
@immutable
class RouteCost {
  const RouteCost({
    required this.tier,
    required this.moveSeconds,
    this.obstacleSeconds = 0,
    this.warningSeconds = 0,
    this.trafficSeconds = 0,
    this.dataSeconds = 0,
    this.worstSeconds = 0,
  });

  /// Fascia: +2 con dati non verificati, +1 oltre i limiti della persona.
  final int tier;

  /// Tempo per percorrerlo, con la pendenza (Tobler) e la velocità
  /// personale già nella durata.
  final int moveSeconds;
  final int obstacleSeconds;
  final int warningSeconds;
  final int trafficSeconds;
  final int dataSeconds;

  /// Penalità per un tratto peggiore sotto la soglia.
  final int worstSeconds;

  /// Tempo più penalità, senza la fascia.
  int get softSeconds =>
      moveSeconds +
      obstacleSeconds +
      warningSeconds +
      trafficSeconds +
      dataSeconds +
      worstSeconds;

  /// Il costo con cui si ordinano i percorsi: la fascia vale più di
  /// qualunque somma di penalità.
  int get total =>
      tier * RouteCostTuning.tierSeconds +
      math.min(softSeconds, RouteCostTuning.tierSeconds - 1);

  /// Solo le penalità (ostacoli, avvisi, traffico, dati, tratto peggiore).
  int get penaltySeconds => softSeconds - moveSeconds;

  /// Per i log e i test: 'move 931 · ostacoli 60 · avvisi 0 · …'.
  String get debugText =>
      'move $moveSeconds · ostacoli $obstacleSeconds · avvisi '
      '$warningSeconds · traffico $trafficSeconds · dati $dataSeconds · '
      'peggiore $worstSeconds · fascia $tier';
}

/// Funzione di Tobler modificata: quanto si va veloci con la pendenza
/// [slope] (frazione, positiva in salita) rispetto al piano. Vale 1 in
/// piano e ha il massimo a [RouteCostTuning.toblerPeakSlope].
@visibleForTesting
double toblerFactor(double slope) {
  const peak = RouteCostTuning.toblerPeakSlope;
  return math.exp(
    -RouteCostTuning.toblerSteepness * ((slope - peak).abs() - peak.abs()),
  );
}

/// Pendenza tipica (frazione) di una classe `steepness` di
/// OpenRouteService, da -5 a 5.
@visibleForTesting
double slopeOfClass(int cls) {
  final value = RouteCostTuning.classSlope[cls.abs().clamp(0, 5)];
  return cls < 0 ? -value : value;
}

String _slopeDetail(int cls) {
  final range = switch (cls.abs()) {
    1 => '1–4%',
    2 => '4–7%',
    3 => '7–10%',
    4 => '10–16%',
    _ => 'oltre il 16%',
  };
  return '${cls > 0 ? 'salita' : 'discesa'} $range';
}

/// Il percorso diviso in pezzi con il loro punteggio: ogni tratto tra due
/// vertici in pezzi uguali di al massimo [RouteCostTuning.pieceMeters]; in
/// auto solo il tratto dopo il parcheggio. Il punteggio di un pezzo è il
/// più basso tra pendenza, fondo, gradini, lavori (tratti che lo toccano),
/// cordoli e ostacoli (posizioni dentro il pezzo: dall'inizio compreso alla
/// fine esclusa, l'ultimo pezzo comprende anche la fine).
List<RatedPiece> ratePieces(RouteOption route) {
  final points = route.points;
  final first = route.usesCar ? route.driveEndIndex + 1 : 0;
  if (points.length < 2 || first >= points.length - 1) return const [];
  final measure = PolylineMeasure(points);
  final froms = <double>[];
  final tos = <double>[];
  for (var i = first; i < points.length - 1; i++) {
    final from = measure.alongAtIndex(i);
    final to = measure.alongAtIndex(i + 1);
    final length = to - from;
    if (length <= 0) continue;
    final n = (length / RouteCostTuning.pieceMeters).ceil();
    for (var k = 0; k < n; k++) {
      froms.add(from + length * k / n);
      tos.add(k == n - 1 ? to : from + length * (k + 1) / n);
    }
  }
  final count = froms.length;
  if (count == 0) return const [];

  final scores = List<int>.filled(count, 100);
  final reasons = List<StretchReason?>.filled(count, null);
  final details = List<String>.filled(count, '');
  void apply(int j, int score, StretchReason reason, String detail) {
    if (score >= 100 || score > scores[j]) return;
    final current = reasons[j];
    if (score == scores[j] && current != null && current.index <= reason.index) {
      return;
    }
    scores[j] = score;
    reasons[j] = reason;
    details[j] = detail;
  }

  // Un tratto tocca un pezzo se si sovrappongono per più di 0 m.
  void applySpan(double from, double to, int score, StretchReason reason,
      String detail) {
    for (var j = 0; j < count; j++) {
      if (math.min(to, tos[j]) - math.max(from, froms[j]) > 0) {
        apply(j, score, reason, detail);
      }
    }
  }

  // Il pezzo che contiene una posizione, limitata al tratto diviso.
  int pieceAt(double along) {
    final a = along.clamp(froms.first, tos.last);
    var low = 0;
    var high = count - 1;
    while (low < high) {
      final middle = (low + high + 1) ~/ 2;
      if (froms[middle] <= a) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return low;
  }

  for (final span in route.terrainSpans) {
    switch (span.kind) {
      case TerrainKind.slope:
        // Classe 0 (piano): nessuna difficoltà.
        if (span.value != 0 && span.overLimit) {
          applySpan(
            span.from,
            span.to,
            RouteCostTuning.overLimitSlopeScore,
            StretchReason.slopeOverLimit,
            _slopeDetail(span.value),
          );
        } else if (span.value != 0) {
          applySpan(
            span.from,
            span.to,
            RouteCostTuning.slopeScore[span.value.abs().clamp(0, 5)],
            StretchReason.slope,
            _slopeDetail(span.value),
          );
        }
      case TerrainKind.surface:
        applySpan(
          span.from,
          span.to,
          RouteCostTuning.roughScore,
          StretchReason.rough,
          roughSurfaceName(span.value) ?? '',
        );
      case TerrainKind.steps:
        applySpan(
          span.from,
          span.to,
          RouteCostTuning.stepsScore,
          StretchReason.steps,
          '',
        );
      case TerrainKind.construction:
        applySpan(
          span.from,
          span.to,
          RouteCostTuning.constructionScore,
          StretchReason.construction,
          '',
        );
    }
  }
  for (final warning in route.warnings) {
    if (warning.kind != RouteWarningKind.highKerb) continue;
    for (final position in warning.positions) {
      apply(
        pieceAt(position),
        RouteCostTuning.kerbScore,
        StretchReason.kerb,
        warning.count == 1 ? warning.detail : '',
      );
    }
  }
  for (final hit in route.obstaclesOnRoute) {
    final j = pieceAt(hit.along);
    if (hit.blocks) {
      apply(
        j,
        RouteCostTuning.blockingScore,
        StretchReason.blockingObstacle,
        hit.obstacle.type,
      );
    } else if (hit.obstacle.impact == ObstacleImpact.informs) {
      apply(
        j,
        RouteCostTuning.informsScore,
        StretchReason.obstacle,
        hit.obstacle.type,
      );
    } else {
      apply(
        j,
        RouteCostTuning.slowsScore,
        StretchReason.obstacle,
        hit.obstacle.type,
      );
    }
  }
  return [
    for (var j = 0; j < count; j++)
      RatedPiece(
        froms[j],
        tos[j],
        scores[j],
        reason: reasons[j],
        detail: details[j],
      ),
  ];
}

/// Accessibilità media e tratto peggiore di [route]; `null` con dati non
/// verificati (OSRM): senza dati sul terreno l'assenza di difficoltà non
/// vuol dire nulla.
///
/// Gli avvisi senza posizione (gradini, lavori, salite ripide o fondo
/// sconnesso senza un tratto dello stesso tipo, cordoli senza posizione,
/// ostacoli che bloccano contati ma non posizionati) abbassano la media
/// per i loro metri (20 m per cordoli e ostacoli) e possono essere il
/// minimo: in quel caso il tratto peggiore non ha una posizione.
RouteAccessibility? accessibilityOf(RouteOption route) {
  if (route.dataLevel == RouteDataLevel.unverified) return null;
  final pieces = ratePieces(route);
  var total = 0.0;
  var weighted = 0.0;
  var worstIndex = -1;
  for (var i = 0; i < pieces.length; i++) {
    final piece = pieces[i];
    total += piece.length;
    weighted += piece.score * piece.length;
    if (worstIndex < 0 || piece.score < pieces[worstIndex].score) {
      worstIndex = i;
    }
  }
  var average = total > 0 ? weighted / total : 100.0;
  var worst = worstIndex < 0 ? 100 : pieces[worstIndex].score;
  StretchReason? reason = worstIndex < 0 ? null : pieces[worstIndex].reason;
  var worstWithoutPosition = false;
  final spread = math.max(total, RouteCostTuning.pieceMeters);
  void unpositioned(double meters, int score, StretchReason why) {
    if (meters > 0) average -= meters * (100 - score) / spread;
    if (score < worst ||
        (score == worst &&
            worstWithoutPosition &&
            reason != null &&
            why.index < reason!.index)) {
      worst = score;
      reason = why;
      worstWithoutPosition = true;
    }
  }

  final kinds = {for (final span in route.terrainSpans) span.kind};
  for (final warning in route.warnings) {
    switch (warning.kind) {
      case RouteWarningKind.steps:
        if (!kinds.contains(TerrainKind.steps)) {
          unpositioned(
            warning.meters,
            RouteCostTuning.stepsScore,
            StretchReason.steps,
          );
        }
      case RouteWarningKind.construction:
        if (!kinds.contains(TerrainKind.construction)) {
          unpositioned(
            warning.meters,
            RouteCostTuning.constructionScore,
            StretchReason.construction,
          );
        }
      case RouteWarningKind.steepUp:
      case RouteWarningKind.steepDown:
        // Oltre i limiti della persona vale 20; senza limiti personali (a
        // piedi) «ripida» vuol dire oltre il 7%: come la classe 3 (65).
        if (!kinds.contains(TerrainKind.slope)) {
          unpositioned(
            warning.meters,
            warning.overLimit
                ? RouteCostTuning.overLimitSlopeScore
                : RouteCostTuning.slopeScore[3],
            warning.overLimit
                ? StretchReason.slopeOverLimit
                : StretchReason.slope,
          );
        }
      case RouteWarningKind.roughSurface:
        if (!kinds.contains(TerrainKind.surface)) {
          unpositioned(
            warning.meters,
            RouteCostTuning.roughScore,
            StretchReason.rough,
          );
        }
      case RouteWarningKind.highKerb:
        if (warning.count > warning.positions.length) {
          unpositioned(
            (warning.count - warning.positions.length) *
                RouteCostTuning.unpositionedMeters,
            RouteCostTuning.kerbScore,
            StretchReason.kerb,
          );
        }
      case RouteWarningKind.moderateSlope:
      case RouteWarningKind.busyRoad:
      case RouteWarningKind.roadIncident:
        break;
    }
  }
  // Ostacoli che bloccano contati senza posizione (per esempio un percorso
  // costruito a mano o una deviazione): a piedi blockingCount conta tutti
  // gli ostacoli sul percorso, che sono tutti posizionati.
  final missingBlocks = route.blockingCount - route.obstaclesOnRoute.length;
  if (missingBlocks > 0) {
    unpositioned(
      missingBlocks * RouteCostTuning.unpositionedMeters,
      RouteCostTuning.blockingScore,
      StretchReason.blockingObstacle,
    );
  }

  WorstStretch? stretch;
  if (worstIndex >= 0 && !worstWithoutPosition && worst < 100) {
    // I pezzi consecutivi con lo stesso punteggio, dal primo minimo.
    var last = worstIndex;
    while (last + 1 < pieces.length &&
        pieces[last + 1].score == worst &&
        pieces[last + 1].from <= pieces[last].to + 0.001) {
      last++;
    }
    final from = pieces[worstIndex].from;
    final to = pieces[last].to;
    final measure = PolylineMeasure(route.points);
    stretch = WorstStretch(
      from: from,
      to: to,
      score: worst,
      reason: pieces[worstIndex].reason ?? StretchReason.obstacle,
      detail: pieces[worstIndex].detail,
      center: measure.pointAt((from + to) / 2),
      points: measure.slice(from, to),
    );
  }
  return RouteAccessibility(
    average: average.clamp(0.0, 100.0).round(),
    worst: worst,
    stretch: stretch,
    reason: worst < 100 ? reason : null,
  );
}

/// Secondi per percorrere [route]: senza dati di pendenza la sua durata;
/// con i tratti di pendenza il tratto a piedi alla velocità media del
/// servizio (già corretta dalla velocità personale) e ogni tratto in
/// pendenza diviso per [toblerFactor]. In auto si aggiunge il tratto in
/// macchina com'è.
double _moveSeconds(RouteOption route) {
  final slopes = [
    for (final span in route.terrainSpans)
      if (span.kind == TerrainKind.slope && span.value != 0 && span.length > 0)
        span,
  ];
  if (slopes.isEmpty) return route.duration;
  final walkMeters = route.usesCar ? route.walkDistance : route.distance;
  final walkSeconds = route.usesCar ? route.walkDuration : route.duration;
  final driveSeconds = route.duration - walkSeconds;
  final speed = walkMeters > 0 && walkSeconds > 0
      ? walkMeters / walkSeconds
      : RouteCostTuning.defaultSpeed;
  var sloped = 0.0;
  var slopedSeconds = 0.0;
  for (final span in slopes) {
    sloped += span.length;
    slopedSeconds +=
        span.length / (speed * toblerFactor(slopeOfClass(span.value)));
  }
  final flat = math.max(0.0, walkMeters - sloped);
  return driveSeconds + flat / speed + slopedSeconds;
}

/// Il costo unico di [route] (vedi [RouteCost] e [RouteCostTuning]).
RouteCost costOf(RouteOption route) {
  final tier =
      (route.dataLevel == RouteDataLevel.unverified ? 2 : 0) +
      (route.exceedsLimits ? 1 : 0);

  // 2400 s per ogni ostacolo che blocca: quelli posizionati con
  // [ObstacleOnRoute.blocks] più quelli contati senza posizione. A piedi
  // blockingCount conta tutti gli ostacoli, ma bloccano solo i «blocca».
  var obstacles =
      math.max(0, route.blockingCount - route.obstaclesOnRoute.length) *
      RouteCostTuning.blockingObstacleSeconds;
  for (final hit in route.obstaclesOnRoute) {
    if (hit.blocks) {
      obstacles += RouteCostTuning.blockingObstacleSeconds;
      continue;
    }
    // Anche un «blocca» che l'utente ha tolto dall'elenco rallenta.
    obstacles += hit.obstacle.impact == ObstacleImpact.informs
        ? RouteCostTuning.informsObstacleSeconds
        : RouteCostTuning.slowsObstacleSeconds;
  }

  var warnings = 0.0;
  var traffic = 0;
  for (final warning in route.warnings) {
    switch (warning.kind) {
      case RouteWarningKind.steps:
        warnings += RouteCostTuning.stepsSeconds;
      case RouteWarningKind.construction:
        warnings += RouteCostTuning.constructionSeconds;
      case RouteWarningKind.steepUp:
      case RouteWarningKind.steepDown:
        warnings += RouteCostTuning.steepSecondsPerMeter * warning.meters;
      case RouteWarningKind.highKerb:
        warnings += RouteCostTuning.kerbSeconds * warning.count;
      case RouteWarningKind.roughSurface:
        warnings += RouteCostTuning.roughSecondsPerMeter * warning.meters;
      case RouteWarningKind.moderateSlope:
        // La fatica della pendenza è già nel tempo (Tobler).
        break;
      case RouteWarningKind.busyRoad:
        traffic += RouteCostTuning.trafficSecondsPerPoint * warning.count;
      case RouteWarningKind.roadIncident:
        // Solo un avviso: i lavori sulla strada non chiudono per forza il
        // marciapiede.
        break;
    }
  }

  final walkMeters = route.usesCar ? route.walkDistance : route.distance;
  final data = route.dataLevel == RouteDataLevel.partial
      ? RouteCostTuning.partialDataSecondsPerKm * walkMeters / 1000
      : 0.0;

  final accessibility = route.accessibility;
  final worst =
      accessibility != null &&
          accessibility.worst < RouteCostTuning.worstThreshold
      ? RouteCostTuning.worstBelowThresholdSeconds
      : 0;

  return RouteCost(
    tier: tier,
    moveSeconds: _moveSeconds(route).round(),
    obstacleSeconds: obstacles,
    warningSeconds: warnings.round(),
    trafficSeconds: traffic,
    dataSeconds: data.round(),
    worstSeconds: worst,
  );
}

/// Ordine tra due percorsi: costo totale crescente, poi tratto peggiore
/// migliore (senza accessibilità conta -1), poi il più corto, poi l'ordine
/// d'ingresso ([orderA], [orderB]): l'ordine non dipende da come
/// `List.sort` scambia gli elementi.
int compareByCost(RouteOption a, RouteOption b, int orderA, int orderB) {
  final byTotal = a.cost.total.compareTo(b.cost.total);
  if (byTotal != 0) return byTotal;
  final byWorst = (b.accessibility?.worst ?? -1).compareTo(
    a.accessibility?.worst ?? -1,
  );
  if (byWorst != 0) return byWorst;
  final byDistance = a.distance.compareTo(b.distance);
  if (byDistance != 0) return byDistance;
  return orderA.compareTo(orderB);
}

/// Ordina [routes] per costo ([compareByCost]); a parità di tutto resta
/// l'ordine in cui sono arrivati.
void sortByCost(List<RouteOption> routes) {
  // List.sort non è stabile: l'ordine d'ingresso si fissa prima.
  final order = Map<RouteOption, int>.identity();
  for (var i = 0; i < routes.length; i++) {
    order.putIfAbsent(routes[i], () => i);
  }
  routes.sort((a, b) => compareByCost(a, b, order[a]!, order[b]!));
}

/// Perché [chosen] è più lento dell'alternativa più veloce di [all]: per
/// esempio «+4 min per evitare 2 ostacoli». `null` se non è più lento o se
/// la differenza non viene da ostacoli, gradini, limiti o fondo sconnesso.
String? costExplanation(RouteOption chosen, List<RouteOption> all) {
  RouteOption? reference;
  for (final other in all) {
    if (identical(other, chosen)) continue;
    if (reference == null ||
        other.cost.moveSeconds < reference.cost.moveSeconds) {
      reference = other;
    }
  }
  if (reference == null) return null;
  final delta = chosen.cost.moveSeconds - reference.cost.moveSeconds;
  if (delta <= 0) return null;
  final minutes = math.max(1, (delta / 60).ceil());

  // Gli ostacoli da sapere (segnaletica) non si «evitano».
  bool matters(ObstacleOnRoute hit) =>
      hit.blocks || hit.obstacle.impact != ObstacleImpact.informs;
  final mine = {
    for (final hit in chosen.obstaclesOnRoute) hit.obstacle.id,
  };
  final avoided = {
    for (final hit in reference.obstaclesOnRoute)
      if (matters(hit) && !mine.contains(hit.obstacle.id)) hit.obstacle.id,
  }.length;
  if (avoided > 0) {
    return '+$minutes min per evitare $avoided '
        'ostacol${avoided == 1 ? 'o' : 'i'}';
  }
  bool has(RouteOption route, RouteWarningKind kind) =>
      route.warnings.any((w) => w.kind == kind);
  if (has(reference, RouteWarningKind.steps) &&
      !has(chosen, RouteWarningKind.steps)) {
    return '+$minutes min per evitare gradini';
  }
  if (reference.exceedsLimits && !chosen.exceedsLimits) {
    return '+$minutes min per restare nei tuoi limiti';
  }
  if (has(reference, RouteWarningKind.roughSurface) &&
      !has(chosen, RouteWarningKind.roughSurface)) {
    return '+$minutes min per evitare fondo sconnesso';
  }
  return null;
}

/// Risultati già calcolati per un percorso, validi finché non cambiano le
/// liste (sostituite, mai modificate sul posto) e i campi da cui dipendono.
class _Scores {
  _Scores(RouteOption route)
    : warnings = route.warnings,
      obstacles = route.obstaclesOnRoute,
      spans = route.terrainSpans,
      dataLevel = route.dataLevel,
      duration = route.duration,
      driveEndIndex = route.driveEndIndex,
      blockingCount = route.blockingCount,
      walkDistance = route.walkDistance,
      walkDuration = route.walkDuration;

  final List<RouteWarning> warnings;
  final List<ObstacleOnRoute> obstacles;
  final List<TerrainSpan> spans;
  final RouteDataLevel? dataLevel;
  final double duration;
  final int driveEndIndex;
  final int blockingCount;
  final double walkDistance;
  final double walkDuration;

  bool hasAccessibility = false;
  RouteAccessibility? accessibility;
  RouteCost? cost;

  bool matches(RouteOption route) =>
      identical(warnings, route.warnings) &&
      identical(obstacles, route.obstaclesOnRoute) &&
      identical(spans, route.terrainSpans) &&
      dataLevel == route.dataLevel &&
      duration == route.duration &&
      driveEndIndex == route.driveEndIndex &&
      blockingCount == route.blockingCount &&
      walkDistance == route.walkDistance &&
      walkDuration == route.walkDuration;
}

final Expando<_Scores> _scores = Expando<_Scores>('route_cost');

_Scores _scoresOf(RouteOption route) {
  final cached = _scores[route];
  if (cached != null && cached.matches(route)) return cached;
  final fresh = _Scores(route);
  _scores[route] = fresh;
  return fresh;
}

/// Costo e accessibilità di un percorso, calcolati una volta e ricalcolati
/// quando cambiano avvisi, ostacoli, tratti, livello dei dati, durata o
/// ostacoli che bloccano.
extension RouteScoring on RouteOption {
  /// Accessibilità media e tratto peggiore; `null` con dati non verificati.
  RouteAccessibility? get accessibility {
    final scores = _scoresOf(this);
    if (!scores.hasAccessibility) {
      scores
        ..accessibility = accessibilityOf(this)
        ..hasAccessibility = true;
    }
    return scores.accessibility;
  }

  /// Il costo unico con cui si ordinano i percorsi.
  RouteCost get cost => _scoresOf(this).cost ??= costOf(this);

  /// Il punteggio di accessibilità mostrato nella scheda: la media.
  int? get accessibilityScore => accessibility?.average;
}
