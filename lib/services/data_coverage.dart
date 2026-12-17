import 'dart:math' as math;

import 'package:flutter/foundation.dart' show immutable;
import 'package:latlong2/latlong.dart';

import '../models/obstacle.dart';
import '../models/route_option.dart';
import 'geo_utils.dart';

/// Quanto indietro contano le segnalazioni e le conferme per i «controlli
/// recenti» e per lo strato «Copertura».
const Duration kCoverageWindow = Duration(days: 30);

/// Lato, in metri, delle celle dello strato «Copertura».
const double kCoverageCellMeters = 200;

/// Distanza massima dal percorso, in metri, di una segnalazione che conta
/// come controllo recente.
const double kCoverageRadius = 30;

/// I controlli recenti di un documento: al massimo una segnalazione e una
/// conferma negli ultimi [kCoverageWindow] (Firestore salva solo l'ultima
/// data di conferma). Contano anche le segnalazioni nascoste (risolte, «non
/// c'è più»): sono comunque controlli.
int recentChecksOf(Obstacle doc, DateTime now) {
  final cutoff = now.subtract(kCoverageWindow);
  var checks = 0;
  final reported = doc.reportedAt;
  if (reported != null && !reported.isBefore(cutoff)) checks++;
  final confirmed = doc.lastConfirmedAt;
  if (confirmed != null && !confirmed.isBefore(cutoff)) checks++;
  return checks;
}

/// Quante segnalazioni e conferme degli ultimi 30 giorni ci sono entro 30 m
/// dal percorso [points]. Calcolo sul dispositivo dagli ostacoli già in
/// memoria [docs]: nessuna lettura di rete.
int recentChecksAlong(List<LatLng> points, Iterable<Obstacle> docs, DateTime now) {
  if (points.length < 2) return 0;
  final measure = PolylineMeasure(points);
  var checks = 0;
  for (final doc in docs) {
    final own = recentChecksOf(doc, now);
    if (own == 0) continue;
    if (measure.nearest(doc.position, maxDistance: kCoverageRadius) == null) {
      continue;
    }
    checks += own;
  }
  return checks;
}

/// «Dati sul fondo per il 45% del tragitto · 3 controlli recenti».
String coverageText(RouteDataCoverage coverage, int recentChecks) {
  final checks = switch (recentChecks) {
    0 => 'nessun controllo recente',
    1 => '1 controllo recente',
    _ => '$recentChecks controlli recenti',
  };
  return 'Dati sul fondo per il ${coverage.surfacePercent}% del tragitto · '
      '$checks';
}

/// Quanto è colorata una cella dello strato «Copertura».
enum CoverageLevel {
  /// Nessun controllo recente: la cella non si colora.
  none(0),

  /// 1 segnalazione o conferma recente.
  low(0.15),

  /// 2 o 3.
  medium(0.30),

  /// 4 o più.
  high(0.45);

  const CoverageLevel(this.opacity);

  /// Opacità del verde della cella.
  final double opacity;
}

/// Il livello di una cella con [count] segnalazioni e conferme recenti.
CoverageLevel coverageLevelFor(int count) {
  if (count <= 0) return CoverageLevel.none;
  if (count == 1) return CoverageLevel.low;
  if (count <= 3) return CoverageLevel.medium;
  return CoverageLevel.high;
}

/// Una cella di circa 200 m dello strato «Copertura» con [count]
/// segnalazioni e conferme degli ultimi 30 giorni.
@immutable
class CoverageCell {
  const CoverageCell({
    required this.row,
    required this.col,
    required this.corners,
    required this.count,
  });

  final int row;
  final int col;

  /// Gli angoli: sud-ovest, sud-est, nord-est, nord-ovest.
  final List<LatLng> corners;
  final int count;

  CoverageLevel get level => coverageLevelFor(count);
}

/// Le celle con almeno un controllo recente: una griglia fissa di circa
/// 200 m (non dipende dalla vista) calcolata sugli ostacoli [docs] già in
/// memoria, senza chiedere altro alla rete. Le celle senza controlli non
/// ci sono: nessuno ha controllato lì.
List<CoverageCell> coverageCells(Iterable<Obstacle> docs, DateTime now) {
  const metersPerDegree = 111320.0;
  const dLat = kCoverageCellMeters / metersPerDegree;
  double dLngOf(int row) {
    final centerLat = (row + 0.5) * dLat;
    final cos = math.max(0.01, math.cos(centerLat * math.pi / 180));
    return kCoverageCellMeters / (metersPerDegree * cos);
  }

  final counts = <(int, int), int>{};
  for (final doc in docs) {
    final checks = recentChecksOf(doc, now);
    if (checks == 0) continue;
    final row = (doc.position.latitude / dLat).floor();
    final col = (doc.position.longitude / dLngOf(row)).floor();
    counts.update((row, col), (n) => n + checks, ifAbsent: () => checks);
  }
  return [
    for (final entry in counts.entries)
      () {
        final (row, col) = entry.key;
        final south = row * dLat;
        final north = (row + 1) * dLat;
        final dLng = dLngOf(row);
        final west = col * dLng;
        final east = (col + 1) * dLng;
        return CoverageCell(
          row: row,
          col: col,
          corners: [
            LatLng(south, west),
            LatLng(south, east),
            LatLng(north, east),
            LatLng(north, west),
          ],
          count: entry.value,
        );
      }(),
  ];
}
