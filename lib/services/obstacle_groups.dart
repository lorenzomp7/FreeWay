import '../models/obstacle.dart';
import 'geo_utils.dart';

// Raggruppamento in lettura delle segnalazioni doppie (punto 9): più persone
// che segnalano lo stesso problema, anche con tipi diversi della stessa
// categoria, diventano un solo ostacolo sulla mappa e nel conteggio dei
// percorsi. Sul server ogni segnalazione resta un documento a sé; il gruppo
// si ricalcola sul dispositivo a ogni aggiornamento.

/// Raggio entro cui due segnalazioni puntuali sono lo stesso ostacolo.
const double kPointGroupRadius = 10;

/// Raggio per due cantieri, che occupano più spazio.
const double kWorksGroupRadius = 25;

/// Lato della cella della griglia che velocizza la ricerca, in gradi (circa
/// 55 m di latitudine). Si guardano le celle fino a due di distanza: bastano
/// per [kWorksGroupRadius] fin oltre i 60° di latitudine.
const double _cell = 0.0005;

/// Un cantiere o lavori in corso.
bool isWorksType(String type) => type.contains('Cantieri');

/// Raggio di raggruppamento tra [a] e [b]: 25 m solo se sono entrambe
/// cantieri, altrimenti 10 m.
double groupRadiusFor(Obstacle a, Obstacle b) =>
    isWorksType(a.type) && isWorksType(b.type)
    ? kWorksGroupRadius
    : kPointGroupRadius;

/// Raggruppa le segnalazioni [visible] (solo quelle mostrate ora: non
/// risolte, non scadute, non tolte dai voti).
///
/// Dalla più vecchia, ogni segnalazione entra nel gruppo con l'«ancora» (la
/// prima segnalazione del gruppo) più vicina della stessa categoria entro
/// [groupRadiusFor]; altrimenti apre un gruppo nuovo. Le singole restano la
/// stessa istanza, i gruppi diventano [Obstacle.merged]. Il risultato non
/// dipende dall'ordine di [visible].
List<Obstacle> groupObstacles(Iterable<Obstacle> visible) {
  final sorted = visible.toList()..sort(Obstacle.compareByAge);
  final anchors = <Obstacle>[];
  final groups = <List<Obstacle>>[];
  final grid = <(int, int), List<int>>{};
  (int, int) cellOf(Obstacle o) => (
    (o.position.latitude / _cell).floor(),
    (o.position.longitude / _cell).floor(),
  );
  for (final o in sorted) {
    final (row, col) = cellOf(o);
    final category = o.category;
    int? best;
    var bestDistance = double.infinity;
    for (var dr = -2; dr <= 2; dr++) {
      for (var dc = -2; dc <= 2; dc++) {
        for (final index in grid[(row + dr, col + dc)] ?? const <int>[]) {
          final anchor = anchors[index];
          if (anchor.category != category) continue;
          final distance = haversineDistance(anchor.position, o.position);
          if (distance <= groupRadiusFor(anchor, o) &&
              (distance < bestDistance ||
                  (distance == bestDistance && index < best!))) {
            best = index;
            bestDistance = distance;
          }
        }
      }
    }
    if (best != null) {
      groups[best].add(o);
    } else {
      grid.putIfAbsent((row, col), () => []).add(anchors.length);
      anchors.add(o);
      groups.add([o]);
    }
  }
  return [
    for (final group in groups)
      group.length == 1 ? group.single : Obstacle.merged(group),
  ];
}

/// Il gruppo di [groups] che contiene la segnalazione [docId], se c'è.
Obstacle? groupContaining(Iterable<Obstacle> groups, String docId) {
  for (final group in groups) {
    if (group.documents.any((d) => d.id == docId)) return group;
  }
  return null;
}
