import '../models/obstacle.dart';
import '../models/travel_mode.dart';

// Quali ostacoli diventano zone da evitare per chi va in sedia a rotelle.
// Solo quelli che l'utente non può superare spostano il percorso; gli altri
// restano sulla mappa e nel conteggio degli ostacoli.

/// [o] blocca chi ha scelto come «Ostacoli che non posso superare» i tipi
/// [blockingTypes]. In ordine di precedenza:
/// 1. più persone dicono che si passa ([Obstacle.isWheelchairPassable]): no;
/// 2. la maggioranza dice «No» ([Obstacle.isVotedImpassable]): sì;
/// 3. la risposta di chi ha segnalato ([Obstacle.reportedImpact]);
/// 4. per i tipi dell'elenco attuale, la scelta dell'utente;
/// 5. per i testi delle versioni precedenti, la gravità tipica.
bool blocksFor(Obstacle o, Set<String> blockingTypes) {
  if (o.isWheelchairPassable) return false;
  if (o.isVotedImpassable) return true;
  switch (o.reportedImpact) {
    case ObstacleImpact.blocks:
      return true;
    case ObstacleImpact.slows:
      return false;
    case ObstacleImpact.informs:
    case null:
      break;
  }
  if (kObstacleImpact.containsKey(o.type)) {
    return blockingTypes.contains(o.type);
  }
  return obstacleImpactOf(o.type) == ObstacleImpact.blocks;
}

/// Importanza di un ostacolo da evitare quando sono troppi per il servizio
/// dei percorsi: 0 se blocca per gravità (tabella, risposta di chi ha
/// segnalato o voti), 1 se si evita solo perché è nell'elenco dell'utente.
int avoidRank(Obstacle o) => o.impact == ObstacleImpact.blocks ? 0 : 1;

/// Gli ostacoli di [obstacles] che bloccano chi ha scelto [blockingTypes].
List<Obstacle> blockingFor(
  Iterable<Obstacle> obstacles,
  Set<String> blockingTypes,
) => [
  for (final o in obstacles)
    if (blocksFor(o, blockingTypes)) o,
];

/// Gli ostacoli per cui avvisare in navigazione: in sedia a rotelle (anche
/// dopo il parcheggio, in auto) solo quelli che l'utente non può superare,
/// salvo [alertAll] (profilo «Ipovedente»); negli altri casi tutti.
List<Obstacle> alertableObstacles(
  Iterable<Obstacle> obstacles, {
  required bool alertAll,
  required TravelMode mode,
  required Set<String> blockingTypes,
}) => !alertAll && (mode == TravelMode.wheelchair || mode == TravelMode.car)
    ? blockingFor(obstacles, blockingTypes)
    : obstacles.toList();
