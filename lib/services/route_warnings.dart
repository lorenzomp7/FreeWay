import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../models/route_option.dart';
import 'geo_utils.dart';
import 'map_announcements.dart' show metersFromStartText;

/// Dati aggiuntivi chiesti a OpenRouteService per ogni percorso.
const List<String> kOrsExtraInfo = ['steepness', 'surface', 'waytype'];

/// Fondi stradali di OpenRouteService difficili in sedia a rotelle, con il
/// nome italiano. https://giscience.github.io/openrouteservice/api-reference/endpoints/directions/extra-info/
const Map<int, String> _roughSurfaces = {
  2: 'non asfaltato',
  5: 'ciottoli',
  9: 'ghiaia fine',
  10: 'ghiaia',
  11: 'sterrato',
  12: 'terra',
  13: 'ghiaccio',
  15: 'sabbia',
  16: 'trucioli',
  17: 'erba',
  18: 'grigliato erboso',
};

/// Nome italiano di un fondo sconnesso di OpenRouteService (per esempio
/// "ghiaia"); `null` se il fondo non è sconnesso.
String? roughSurfaceName(int code) => _roughSurfaces[code];

const int _waytypeSteps = 8;
const int _waytypeConstruction = 10;

/// Metri minimi perché una difficoltà venga segnalata: brevi tratti sono
/// spesso solo imprecisioni dei dati.
const double _minSteepMeters = 5;
const double _minModerateMeters = 30;
const double _minRoughMeters = 10;

/// Pendenze massime della persona, in %, nel verso di marcia.
class SlopeLimits {
  const SlopeLimits({this.uphill = 7, this.downhill = 7});

  final int uphill;
  final int downhill;

  /// Le soglie senza un profilo personale: ripido dal 7%, in salita e in
  /// discesa.
  static const SlopeLimits standard = SlopeLimits();
}

/// Pendenza minima, in %, di una classe `steepness` di OpenRouteService:
/// ±1 è l'1–4%, ±2 il 4–7%, ±3 il 7–10%, ±4 il 10–16%, ±5 dal 16%.
@visibleForTesting
int steepnessLowerBound(int cls) => switch (cls.abs()) {
  0 => 0,
  1 => 1,
  2 => 4,
  3 => 7,
  4 => 10,
  _ => 16,
};

/// Pendenza massima, in %, di una classe `steepness`; `null` per la classe
/// ±5, che non ha limite («oltre il 16%»).
@visibleForTesting
int? steepnessUpperBound(int cls) => switch (cls.abs()) {
  0 => 0,
  1 => 4,
  2 => 7,
  3 => 10,
  4 => 16,
  _ => null,
};

/// `true` se la classe [cls] (positiva in salita, negativa in discesa)
/// supera il limite di quel verso: anche il valore più basso della classe
/// arriva al limite.
@visibleForTesting
bool exceedsSlope(int cls, SlopeLimits limits) {
  if (cls > 0) return steepnessLowerBound(cls) >= limits.uphill;
  if (cls < 0) return steepnessLowerBound(cls) >= limits.downhill;
  return false;
}

/// Pendenza massima di un tratto entro i limiti, per l'avviso «Pendenza»:
/// vuoto per il 4–7% (il testo predefinito).
String _moderateDetail(int cls) => switch (cls) {
  <= 2 => '',
  3 => 'fino al 10%',
  4 => 'fino al 16%',
  _ => 'oltre il 16%',
};

/// Ricava gli avvisi dal campo `extras` di una risposta di OpenRouteService.
///
/// Ogni valore è `[da, a, codice]`, con `da` e `a` indici dei punti di
/// [points]. Le pendenze vanno da -5 a 5 nel verso di marcia (positive in
/// salita): una classe che supera i [limits] della persona diventa salita o
/// discesa ripida, le altre dal 4% in su un avviso «Pendenza». Senza
/// [limits] vale il 7% nei due versi e i testi non parlano di limiti.
List<RouteWarning> parseRouteWarnings(
  Map<String, dynamic> extras,
  List<LatLng> points, {
  SlopeLimits? limits,
}) {
  final slope = limits ?? SlopeLimits.standard;
  final measure = points.length < 2 ? null : PolylineMeasure(points);
  var steps = 0.0;
  var construction = 0.0;
  var steepUp = 0.0;
  var steepDown = 0.0;
  var moderate = 0.0;
  var maxModerateClass = 0;
  var rough = 0.0;
  final roughKinds = <String>[];
  final stepsSegments = <WarningSegment>[];
  final constructionSegments = <WarningSegment>[];
  final steepUpSegments = <WarningSegment>[];
  final steepDownSegments = <WarningSegment>[];
  final moderateSegments = <WarningSegment>[];
  final roughSegments = <WarningSegment>[];

  void addSegment(
    List<WarningSegment> list,
    int from,
    int to,
    int value,
    _MergeBy by,
  ) {
    if (measure == null) return;
    final start = from.clamp(0, points.length - 1);
    final end = to.clamp(0, points.length - 1);
    final segment = WarningSegment(
      fromIndex: start,
      toIndex: end,
      from: measure.alongAtIndex(start),
      to: measure.alongAtIndex(end),
      value: value,
    );
    if (segment.to <= segment.from) return;
    list.add(segment);
    list.sort((a, b) => a.fromIndex.compareTo(b.fromIndex));
    _mergeSegments(list, by);
  }

  for (final (from, to, value) in _ranges(extras['waytype'])) {
    final meters = _length(points, from, to);
    if (value == _waytypeSteps) {
      steps += meters;
      addSegment(stepsSegments, from, to, 0, _MergeBy.any);
    }
    if (value == _waytypeConstruction) {
      construction += meters;
      addSegment(constructionSegments, from, to, 0, _MergeBy.any);
    }
  }
  for (final (from, to, value) in _ranges(extras['steepness'])) {
    final meters = _length(points, from, to);
    final exceeds = exceedsSlope(value, slope);
    if (value > 0 && exceeds) {
      steepUp += meters;
      addSegment(steepUpSegments, from, to, value, _MergeBy.any);
    } else if (value < 0 && exceeds) {
      steepDown += meters;
      addSegment(steepDownSegments, from, to, value, _MergeBy.any);
    } else if (value.abs() >= 2) {
      moderate += meters;
      maxModerateClass = math.max(maxModerateClass, value.abs());
      addSegment(moderateSegments, from, to, value, _MergeBy.sign);
    }
  }
  for (final (from, to, value) in _ranges(extras['surface'])) {
    final name = _roughSurfaces[value];
    if (name == null) continue;
    rough += _length(points, from, to);
    if (!roughKinds.contains(name)) roughKinds.add(name);
    addSegment(roughSegments, from, to, value, _MergeBy.value);
  }

  return [
    if (steps > 0)
      RouteWarning(RouteWarningKind.steps, steps, segments: stepsSegments),
    if (steepUp >= _minSteepMeters)
      RouteWarning(
        RouteWarningKind.steepUp,
        steepUp,
        limit: limits == null ? '' : '${limits.uphill}%',
        segments: steepUpSegments,
      ),
    if (steepDown >= _minSteepMeters)
      RouteWarning(
        RouteWarningKind.steepDown,
        steepDown,
        limit: limits == null ? '' : '${limits.downhill}%',
        segments: steepDownSegments,
      ),
    if (construction > 0)
      RouteWarning(
        RouteWarningKind.construction,
        construction,
        segments: constructionSegments,
      ),
    if (rough >= _minRoughMeters)
      RouteWarning(
        RouteWarningKind.roughSurface,
        rough,
        detail: roughKinds.join(', '),
        segments: roughSegments,
      ),
    if (moderate >= _minModerateMeters)
      RouteWarning(
        RouteWarningKind.moderateSlope,
        moderate,
        detail: _moderateDetail(maxModerateClass),
        segments: moderateSegments,
      ),
  ];
}

/// Quota del percorso con il fondo stradale noto, dai `surface` di
/// OpenRouteService: i metri dei tratti con un codice diverso da 0
/// («sconosciuto») sul totale. Senza `surface` o senza punti è 0.
RouteDataCoverage parseDataCoverage(
  Map<String, dynamic> extras,
  List<LatLng> points,
) {
  final total = _length(points, 0, points.length - 1);
  if (total <= 0) return const RouteDataCoverage(surface: 0);
  var known = 0.0;
  for (final (from, to, value) in _ranges(extras['surface'])) {
    if (value != 0) known += _length(points, from, to);
  }
  return RouteDataCoverage(surface: (known / total).clamp(0.0, 1.0));
}

/// Come si decide se due tratti contigui sono lo stesso tratto.
enum _MergeBy {
  /// Sempre (gradini, lavori, pendenze oltre i limiti: il verso è già nel
  /// tipo di avviso).
  any,

  /// Se salgono o scendono nello stesso modo (pendenze entro i limiti).
  sign,

  /// Se hanno lo stesso codice (fondi sconnessi).
  value,
}

/// Unisce i tratti contigui (l'inizio di uno non dopo la fine del
/// precedente) della lista [list], già ordinata per indice. Il valore è
/// quello con la pendenza più ripida.
void _mergeSegments(List<WarningSegment> list, _MergeBy by) {
  var i = 1;
  while (i < list.length) {
    final previous = list[i - 1];
    final current = list[i];
    final compatible = switch (by) {
      _MergeBy.any => true,
      _MergeBy.sign => previous.value.sign == current.value.sign,
      _MergeBy.value => previous.value == current.value,
    };
    if (current.fromIndex <= previous.toIndex && compatible) {
      final steeper = current.value.abs() > previous.value.abs()
          ? current.value
          : previous.value;
      final last = current.toIndex > previous.toIndex ? current : previous;
      list[i - 1] = WarningSegment(
        fromIndex: previous.fromIndex,
        toIndex: last.toIndex,
        from: previous.from,
        to: last.to,
        value: steeper,
      );
      list.removeAt(i);
    } else {
      i++;
    }
  }
}

/// I tratti con una posizione dal campo `extras` di OpenRouteService, in
/// metri dalla partenza di [points]: pendenze con classe diversa da 0
/// (oltre i limiti solo se ci sono [limits]), fondi sconnessi, gradini e
/// lavori. A differenza di [parseRouteWarnings] non somma e non scarta i
/// tratti brevi: servono all'accessibilità per pezzi, agli avvisi sulla
/// mappa e alla linea colorata per tratti.
List<TerrainSpan> parseTerrainSpans(
  Map<String, dynamic> extras,
  List<LatLng> points, {
  SlopeLimits? limits,
}) {
  if (points.length < 2) return const [];
  final measure = PolylineMeasure(points);
  final spans = <TerrainSpan>[];
  void add(
    TerrainKind kind,
    int from,
    int to, {
    int value = 0,
    bool over = false,
  }) {
    final start = measure.alongAtIndex(from);
    final end = measure.alongAtIndex(to);
    if (end <= start) return;
    spans.add(TerrainSpan(kind, start, end, value: value, overLimit: over));
  }

  for (final (from, to, value) in _ranges(extras['waytype'])) {
    if (value == _waytypeSteps) add(TerrainKind.steps, from, to);
    if (value == _waytypeConstruction) add(TerrainKind.construction, from, to);
  }
  for (final (from, to, value) in _ranges(extras['steepness'])) {
    if (value == 0) continue;
    add(
      TerrainKind.slope,
      from,
      to,
      value: value,
      over: limits != null && exceedsSlope(value, limits),
    );
  }
  for (final (from, to, value) in _ranges(extras['surface'])) {
    if (_roughSurfaces.containsKey(value)) {
      add(TerrainKind.surface, from, to, value: value);
    }
  }
  return spans;
}

Iterable<(int, int, int)> _ranges(Object? extra) sync* {
  if (extra is! Map) return;
  final values = extra['values'];
  if (values is! List) return;
  for (final value in values) {
    if (value is List &&
        value.length >= 3 &&
        value[0] is num &&
        value[1] is num &&
        value[2] is num) {
      yield (
        (value[0] as num).toInt(),
        (value[1] as num).toInt(),
        (value[2] as num).toInt(),
      );
    }
  }
}

double _length(List<LatLng> points, int from, int to) {
  if (points.length < 2) return 0;
  final start = from.clamp(0, points.length - 1);
  final end = to.clamp(0, points.length - 1);
  var meters = 0.0;
  for (var i = start; i < end; i++) {
    meters += haversineDistance(points[i], points[i + 1]);
  }
  return meters;
}

/// Un punto dell'elenco «a 350 m: …»: un tratto o una posizione di un avviso.
@immutable
class WarningPlace {
  const WarningPlace(this.warning, this.along, this.segment);

  final RouteWarning warning;

  /// Metri dalla partenza (inizio del tratto o posizione).
  final double along;

  /// Il tratto; `null` per gli avvisi che hanno solo una posizione.
  final WarningSegment? segment;

  /// Testo a schermo, per esempio «a 350 m: 40 m di salita al 7–10%».
  String get label => segment == null
      ? warningPositionLabel(warning, along)
      : warningSegmentLabel(warning, segment!);

  /// Testo per il lettore di schermo, senza trattini.
  String get semantics => segment == null
      ? warningPositionSemantics(warning, along)
      : warningSegmentSemantics(warning, segment!);
}

/// I tratti e le posizioni di tutti gli [warnings], in ordine di distanza
/// dalla partenza (a parità, l'ordine degli avvisi).
List<WarningPlace> warningPlaces(List<RouteWarning> warnings) {
  final places = <WarningPlace>[
    for (final warning in warnings) ...[
      for (final segment in warning.segments)
        WarningPlace(warning, segment.from, segment),
      for (final along in warning.positions) WarningPlace(warning, along, null),
    ],
  ];
  // Il sort di Dart non è stabile: l'indice rende l'ordine ripetibile.
  final order = {for (var i = 0; i < places.length; i++) places[i]: i};
  places.sort((a, b) {
    final byAlong = a.along.compareTo(b.along);
    return byAlong != 0 ? byAlong : order[a]!.compareTo(order[b]!);
  });
  return places;
}

String _lengthText(double meters) => meters >= 1000
    ? '${(meters / 1000).toStringAsFixed(1).replaceAll('.', ',')} km'
    : '${(meters / 5).ceil() * 5} m';

String _slopeRange(int cls, {required bool spoken}) {
  final lower = steepnessLowerBound(cls);
  final upper = steepnessUpperBound(cls);
  if (upper == null) return 'oltre il $lower%';
  return spoken ? 'dal $lower al $upper%' : 'al $lower–$upper%';
}

/// «a 350 m: 40 m di salita al 7–10%».
String warningSegmentLabel(RouteWarning warning, WarningSegment segment) {
  final what = switch (warning.kind) {
    RouteWarningKind.steps => 'gradini o scale',
    RouteWarningKind.construction => 'tratto in costruzione',
    RouteWarningKind.steepUp => 'salita ${_slopeRange(segment.value, spoken: false)}',
    RouteWarningKind.steepDown =>
      'discesa ${_slopeRange(segment.value, spoken: false)}',
    RouteWarningKind.moderateSlope =>
      '${segment.value < 0 ? 'discesa' : 'salita'} '
          '${_slopeRange(segment.value, spoken: false)}',
    RouteWarningKind.roughSurface =>
      'fondo sconnesso (${roughSurfaceName(segment.value) ?? warning.detail})',
    _ => warning.shortLabel.toLowerCase(),
  };
  return 'a ${metersFromStartText(segment.from)}: '
      '${_lengthText(segment.meters)} di $what';
}

/// Per il lettore di schermo: «Salita ripida a 350 m dalla partenza, per
/// 40 m, dal 7 al 10%».
String warningSegmentSemantics(RouteWarning warning, WarningSegment segment) {
  final where = 'a ${metersFromStartText(segment.from)} dalla partenza, '
      'per ${_lengthText(segment.meters)}';
  return switch (warning.kind) {
    RouteWarningKind.steps => 'Gradini o scale $where',
    RouteWarningKind.construction => 'Tratto in costruzione $where',
    RouteWarningKind.steepUp =>
      'Salita ripida $where, ${_slopeRange(segment.value, spoken: true)}',
    RouteWarningKind.steepDown =>
      'Discesa ripida $where, ${_slopeRange(segment.value, spoken: true)}',
    RouteWarningKind.moderateSlope =>
      '${segment.value < 0 ? 'Discesa' : 'Salita'} $where, '
          '${_slopeRange(segment.value, spoken: true)}',
    RouteWarningKind.roughSurface =>
      'Fondo sconnesso '
          '(${roughSurfaceName(segment.value) ?? warning.detail}) $where',
    _ => '${warning.shortLabel} $where',
  };
}

/// «a 120 m: cordolo da scendere di 4 cm» (cordoli e cantieri, che hanno
/// solo una posizione).
String warningPositionLabel(RouteWarning warning, double along) {
  final what = switch (warning.kind) {
    RouteWarningKind.highKerb => 'cordolo ${warning.detail}'.trim(),
    RouteWarningKind.roadIncident => 'cantiere o chiusura stradale',
    _ => warning.shortLabel.toLowerCase(),
  };
  return 'a ${metersFromStartText(along)}: $what';
}

/// Per il lettore di schermo: «Cordolo da scendere di 4 cm a 120 m dalla
/// partenza».
String warningPositionSemantics(RouteWarning warning, double along) {
  final where = 'a ${metersFromStartText(along)} dalla partenza';
  return switch (warning.kind) {
    RouteWarningKind.highKerb => 'Cordolo ${warning.detail} $where'.replaceAll(
      '  ',
      ' ',
    ),
    RouteWarningKind.roadIncident => 'Cantiere o chiusura stradale $where',
    _ => '${warning.shortLabel} $where',
  };
}
