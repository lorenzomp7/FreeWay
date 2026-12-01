import '../models/obstacle.dart';

// Affidabilità di un ostacolo (punto 9): quante persone diverse lo hanno
// segnalato o confermato, quanto di recente, e quante dicono che non c'è
// più o che la segnalazione non è affidabile. I voti dati da lontano (punto
// 32) e «non affidabile» (punto 33) pesano metà. «Non sono sicuro» non si
// salva e non conta.

/// Livello di affidabilità mostrato nella scheda e letto dai lettori di
/// schermo.
enum ReliabilityLevel {
  low('Da verificare'),
  medium('Segnalato'),
  high('Confermato da più persone');

  const ReliabilityLevel(this.label);

  final String label;
}

/// Punteggio da cui l'affidabilità è alta.
const double kHighReliability = 2.5;

/// Punteggio da cui l'affidabilità è media.
const double kMediumReliability = 1;

/// Peso di un voto sul posto e di un voto da lontano.
const double _onSite = 1, _remote = 0.5;

/// Peso delle segnalazioni viste per l'ultima volta da [age]: fino a 90
/// giorni 1, fino a un anno 0,75, oltre 0,5.
double freshnessFactor(Duration age) {
  if (age <= const Duration(days: 90)) return 1;
  if (age <= const Duration(days: 365)) return 0.75;
  return 0.5;
}

/// Affidabilità di [o] (una segnalazione o un gruppo) all'ora [now].
///
/// A favore, una volta per persona e col peso più alto: chi ha segnalato (1,
/// 0,5 se da remoto), chi ha confermato o risposto a «Si passa?» sul posto
/// (1) o da lontano (0,5). Contro, una volta per persona: «non c'è più» sul
/// posto più recenti dell'ultima conferma (1), da lontano (0,5), «non
/// affidabile» (0,5). Il punteggio è (a favore − contro) per la freschezza
/// ([freshnessFactor] dell'ultima segnalazione o conferma), mai sotto zero.
///
/// [voterWeight], se c'è, moltiplica il peso di ogni persona (per esempio in
/// base a quante volte è stata d'accordo con l'esito finale).
({double score, ReliabilityLevel level}) reliabilityOf(
  Obstacle o,
  DateTime now, {
  double Function(String uid)? voterWeight,
}) {
  final pro = <String, double>{};
  final con = <String, double>{};
  void add(Map<String, double> side, String uid, double weight) {
    final current = side[uid];
    if (current == null || weight > current) side[uid] = weight;
  }

  DateTime? lastSeen;
  for (final d in o.documents) {
    add(pro, d.userId ?? 'doc:${d.id}', d.reportedRemotely ? _remote : _onSite);
    for (final uid in [
      ...d.confirmedBy,
      ...d.passYesBy,
      ...d.passHardBy,
      ...d.passNoBy,
    ]) {
      add(pro, uid, _onSite);
    }
    for (final uid in [
      ...d.confirmedRemoteBy,
      ...d.passYesRemoteBy,
      ...d.passHardRemoteBy,
      ...d.passNoRemoteBy,
    ]) {
      add(pro, uid, _remote);
    }
    // I «non c'è più» sul posto contano solo se dopo non c'è stata una
    // conferma (come per [Obstacle.isDismissedByVotes]).
    final confirmed = d.lastConfirmedAt;
    final voted = d.lastNotThereAt;
    if (confirmed == null || (voted != null && voted.isAfter(confirmed))) {
      for (final uid in d.notThereBy) {
        add(con, uid, _onSite);
      }
    }
    for (final uid in d.notThereRemoteBy) {
      add(con, uid, _remote);
    }
    for (final uid in d.unreliableBy) {
      add(con, uid, _remote);
    }
    final seen = d.lastSeenAt;
    if (seen != null && (lastSeen == null || seen.isAfter(lastSeen))) {
      lastSeen = seen;
    }
  }
  double total(Map<String, double> side) => side.entries.fold<double>(
    0,
    (sum, e) => sum + e.value * (voterWeight?.call(e.key) ?? 1),
  );
  final freshness = lastSeen == null
      ? freshnessFactor(const Duration(days: 366))
      : freshnessFactor(now.difference(lastSeen));
  final raw = (total(pro) - total(con)) * freshness;
  final score = raw < 0 ? 0.0 : raw;
  final level = score >= kHighReliability
      ? ReliabilityLevel.high
      : score >= kMediumReliability
      ? ReliabilityLevel.medium
      : ReliabilityLevel.low;
  return (score: score, level: level);
}

/// Descrizione di un ostacolo sulla mappa per i lettori di schermo, per
/// esempio «Ostacolo: Gradino, segnalato da 3 persone, affidabilità:
/// confermato da più persone». Per una segnalazione singola restano il tipo
/// e, se c'è, «segnalato da remoto».
String obstacleMarkerLabel(Obstacle o, DateTime now) {
  final parts = ['Ostacolo: ${o.type}'];
  final count = o.reporterCount;
  if (count >= 2) {
    parts
      ..add('segnalato da $count persone')
      ..add(
        'affidabilità: ${reliabilityOf(o, now).level.label.toLowerCase()}',
      );
  }
  if (o.isRemoteUnconfirmed) parts.add('segnalato da remoto');
  return parts.join(', ');
}
