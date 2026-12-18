import 'package:latlong2/latlong.dart';

import '../models/obstacle.dart';
import 'geo_utils.dart';

/// Quanti tipi nella griglia e raggio della «zona».
const int kQuickTypeCount = 6;
const double kQuickTypeRadius = 1000; // metri dal punto da segnalare

/// Se in zona non bastano: i tipi più comuni, in quest'ordine.
const List<String> kQuickTypeDefaults = [
  'Auto parcheggiata su scivolo o marciapiede',
  'Gradino che rende impossibile il passaggio',
  'Buche o pavimentazione accidentata',
  'Cantieri con percorsi accessibili bloccati',
  'Mancanza di rampa/ascensore',
  'Rifiuti o ingombri che ostruiscono il passaggio',
];

/// Tutti i tipi del catalogo, nell'ordine di [obstacleTypesByCategory].
List<String> get catalogTypes => [
  for (final types in obstacleTypesByCategory.values) ...types,
];

/// I [count] tipi più segnalati entro [radius] da [point] tra [docs]
/// (una voce per documento, risolti e nascosti compresi: contano le
/// segnalazioni fatte). Solo tipi del catalogo. Parità: ordine del catalogo.
/// Se non bastano si completa con [kQuickTypeDefaults], poi con il catalogo,
/// senza doppioni.
List<String> quickReportTypes(
  Iterable<Obstacle> docs,
  LatLng point, {
  double radius = kQuickTypeRadius,
  int count = kQuickTypeCount,
}) {
  final catalog = catalogTypes;
  final counts = <String, int>{};
  for (final doc in docs) {
    if (!catalog.contains(doc.type)) continue;
    if (haversineDistance(doc.position, point) > radius) continue;
    counts[doc.type] = (counts[doc.type] ?? 0) + 1;
  }
  final nearby = counts.keys.toList()
    ..sort((a, b) {
      final byCount = counts[b]!.compareTo(counts[a]!);
      return byCount != 0
          ? byCount
          : catalog.indexOf(a).compareTo(catalog.indexOf(b));
    });
  final result = <String>[];
  for (final type in [...nearby, ...kQuickTypeDefaults, ...catalog]) {
    if (result.length >= count) break;
    if (!result.contains(type)) result.add(type);
  }
  return result;
}

/// Gli altri tipi del catalogo (sotto «Altro»), nell'ordine del catalogo.
List<String> otherReportTypes(List<String> quick) => [
  for (final type in catalogTypes)
    if (!quick.contains(type)) type,
];
