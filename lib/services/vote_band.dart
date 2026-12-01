import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import 'geo_utils.dart';
import 'position_filter.dart';

// Voti e conferme pesati sulla distanza da chi vota (punto 32): chi è vicino
// all'ostacolo vota «sul posto», chi è lontano (o non ha una posizione
// recente e precisa) vota «da remoto». I voti da remoto si vedono, ma non
// tolgono l'ostacolo dalla mappa, non contano per «si passa» e non ne
// allungano la durata.
//
// La banda la decide il dispositivo: le regole di Firestore controllano
// solo che gli elenchi restino coerenti (un uid in un solo elenco per tipo,
// ora del server, niente voti sulle proprie segnalazioni). La posizione di
// chi vota non viene salvata: si salva solo in quale elenco finisce il suo
// uid.

/// Dove si trovava chi vota rispetto all'ostacolo.
enum VoteBand { onSite, remote }

/// Raggio di base del voto «sul posto», in metri, a cui si aggiunge la
/// precisione della posizione.
const double kOnSiteBase = 150;

/// Raggio massimo del voto «sul posto», in metri: oltre questa precisione la
/// posizione non basta a dire che si è lì.
const double kOnSiteMax = 200;

/// Una posizione più vecchia di così non dice dove si è adesso.
const Duration kFixMaxAge = Duration(minutes: 2);

/// La banda di un voto su [target] dalla posizione [fix] all'ora [now].
///
/// Da remoto se manca la posizione, se è più vecchia di [kFixMaxAge] o se la
/// precisione è peggiore di [kOnSiteMax] metri. Altrimenti sul posto se la
/// distanza è entro `min(kOnSiteBase + precisione, kOnSiteMax)` metri (una
/// precisione non nota, 0, non allarga il raggio).
VoteBand voteBandFor({
  required LatLng target,
  PositionFix? fix,
  required DateTime now,
}) {
  if (fix == null) return VoteBand.remote;
  if (now.difference(fix.time) > kFixMaxAge) return VoteBand.remote;
  final accuracy = fix.accuracy.isFinite ? math.max(fix.accuracy, 0.0) : 0.0;
  if (!fix.accuracy.isFinite || accuracy > kOnSiteMax) return VoteBand.remote;
  final radius = math.min(kOnSiteBase + accuracy, kOnSiteMax);
  return haversineDistance(fix.position, target) <= radius
      ? VoteBand.onSite
      : VoteBand.remote;
}

/// Distanza arrotondata da dire a chi vota: «circa 400 m», «circa 1,2 km».
String distanceText(double meters) {
  if (meters < 1000) {
    final step = meters < 100 ? 10 : 100;
    final rounded = math.max(step, (meters / step).round() * step);
    if (rounded < 1000) return 'circa $rounded m';
  }
  final km = (meters / 100).round() / 10;
  final text = km == km.roundToDouble()
      ? km.toStringAsFixed(0)
      : km.toStringAsFixed(1).replaceAll('.', ',');
  return 'circa $text km';
}
