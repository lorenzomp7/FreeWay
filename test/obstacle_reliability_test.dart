import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/obstacle.dart';
import 'package:freeway/services/obstacle_reliability.dart';
import 'package:latlong2/latlong.dart';

const step = 'Gradino che rende impossibile il passaggio';
final DateTime now = DateTime(2026, 12, 1, 12);

Obstacle doc(
  String id, {
  String by = 'a',
  int daysAgo = 1,
  bool remote = false,
  List<String> confirmed = const [],
  DateTime? confirmedAt,
  List<String> notThere = const [],
  DateTime? notThereAt,
  List<String> unreliable = const [],
}) => Obstacle(
  id: id,
  position: const LatLng(45.54, 10.22),
  type: step,
  userId: by,
  reportedAt: now.subtract(Duration(days: daysAgo)),
  reportedRemotely: remote,
  confirmedBy: confirmed,
  lastConfirmedAt: confirmedAt,
  notThereBy: notThere,
  lastNotThereAt: notThereAt,
  unreliableBy: unreliable,
);

Obstacle three({int daysAgo = 1, List<String> notThere = const []}) =>
    Obstacle.merged([
      doc('m1', by: 'a', daysAgo: daysAgo),
      doc(
        'm2',
        by: 'b',
        daysAgo: daysAgo,
        notThere: notThere,
        notThereAt: notThere.isEmpty ? null : now,
      ),
      doc('m3', by: 'c', daysAgo: daysAgo),
    ]);

void main() {
  void expectReliability(
    Obstacle o,
    double score,
    ReliabilityLevel level,
  ) {
    final result = reliabilityOf(o, now);
    expect(result.score, closeTo(score, 1e-9));
    expect(result.level, level);
  }

  test('una segnalazione sul posto recente: 1,0, segnalato', () {
    expectReliability(doc('o'), 1.0, ReliabilityLevel.medium);
  });

  test('da remoto: 0,5, da verificare', () {
    expectReliability(doc('o', remote: true), 0.5, ReliabilityLevel.low);
  });

  test('da remoto con una conferma sul posto: 1,5, segnalato', () {
    expectReliability(
      doc('o', remote: true, confirmed: ['b'], confirmedAt: now),
      1.5,
      ReliabilityLevel.medium,
    );
  });

  test('tre persone sul posto: 3,0, confermato da più persone', () {
    expectReliability(three(), 3.0, ReliabilityLevel.high);
  });

  test("tre persone e un «non c'è più» recente: 2,0", () {
    expectReliability(three(notThere: ['d']), 2.0, ReliabilityLevel.medium);
  });

  test('una persona e due «non affidabile»: 0,0', () {
    expectReliability(
      doc('o', unreliable: ['x', 'y']),
      0.0,
      ReliabilityLevel.low,
    );
  });

  test('segnalazioni vecchie pesano meno', () {
    expectReliability(three(daysAgo: 200), 2.25, ReliabilityLevel.medium);
    expectReliability(three(daysAgo: 400), 1.5, ReliabilityLevel.medium);
  });

  test("chi ha segnalato e confermato conta una volta", () {
    final group = Obstacle.merged([
      doc('m1', by: 'a'),
      doc('m2', by: 'b', confirmed: ['a'], confirmedAt: now),
    ]);
    expectReliability(group, 2.0, ReliabilityLevel.medium);
  });

  test("un «non c'è più» prima dell'ultima conferma non conta", () {
    expectReliability(
      doc(
        'o',
        confirmed: ['b'],
        confirmedAt: now,
        notThere: ['c'],
        notThereAt: now.subtract(const Duration(hours: 1)),
      ),
      2.0,
      ReliabilityLevel.medium,
    );
  });

  test('il peso di chi vota si può cambiare', () {
    final result = reliabilityOf(
      three(),
      now,
      voterWeight: (uid) => uid == 'a' ? 0 : 1,
    );
    expect(result.score, closeTo(2.0, 1e-9));
  });

  test('etichetta del marker per i lettori di schermo', () {
    expect(obstacleMarkerLabel(doc('o'), now), 'Ostacolo: $step');
    expect(
      obstacleMarkerLabel(three(), now),
      'Ostacolo: $step, segnalato da 3 persone, affidabilità: '
      'confermato da più persone',
    );
    expect(
      obstacleMarkerLabel(doc('o', remote: true), now),
      'Ostacolo: $step, segnalato da remoto',
    );
  });
}
