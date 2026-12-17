import 'package:flutter/foundation.dart' show immutable;
import 'package:latlong2/latlong.dart';

import '../models/route_option.dart';
import 'geo_utils.dart';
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
