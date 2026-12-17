import 'package:latlong2/latlong.dart';

import '../models/obstacle.dart';
import '../models/route_option.dart';
import 'geo_utils.dart';

/// Quanto indietro contano le segnalazioni e le conferme per i «controlli
/// recenti» e per lo strato «Copertura».
const Duration kCoverageWindow = Duration(days: 30);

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
