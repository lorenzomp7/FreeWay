import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/obstacle.dart';
import 'package:latlong2/latlong.dart';

const step = 'Gradino che rende impossibile il passaggio';
const potholes = 'Buche o pavimentazione accidentata';
const works = 'Cantieri con percorsi accessibili bloccati';

Map<String, dynamic> report(String type, [Object? impact]) => {
  'lat': 45.54,
  'lng': 10.22,
  'type': type,
  'userId': 'alice',
  'impact': ?impact,
};

Obstacle obstacle(
  String type, {
  ObstacleImpact? reported,
  List<String> yes = const [],
  List<String> hard = const [],
  List<String> no = const [],
}) => Obstacle(
  id: 'o',
  position: const LatLng(45.54, 10.22),
  type: type,
  reportedImpact: reported,
  passYesBy: yes,
  passHardBy: hard,
  passNoBy: no,
);

void main() {
  group('tabella kObstacleImpact', () {
    test('ha una gravità per ognuno dei 14 tipi', () {
      final types = {
        for (final list in obstacleTypesByCategory.values) ...list,
      };
      expect(types, hasLength(14));
      expect(kObstacleImpact.keys.toSet(), types);
    });

    test('l\'elenco predefinito sono i tipi che bloccano', () {
      final blocking = {
        for (final entry in kObstacleImpact.entries)
          if (entry.value == ObstacleImpact.blocks) entry.key,
      };
      expect(kDefaultBlockingTypes, blocking);
      expect(kDefaultBlockingTypes, hasLength(6));
      expect(kDefaultBlockingTypes, contains('Tratto di strada troppo ripido'));
      expect(kDefaultBlockingTypes, contains('Tornelli non accessibili'));
    });

    test('i testi delle versioni precedenti seguono le parole chiave', () {
      expect(obstacleImpactOf('Gradino'), ObstacleImpact.blocks);
      expect(obstacleImpactOf('Manca segnaletica'), ObstacleImpact.informs);
      expect(obstacleImpactOf('x'), ObstacleImpact.slows);
      expect(obstacleImpactOf(potholes), ObstacleImpact.slows);
      expect(
        obstacleImpactOf('Mancanza di segnaletica adeguata'),
        ObstacleImpact.informs,
      );
    });
  });

  group('risposta di chi segnala', () {
    test('si legge solo blocca o rallenta', () {
      expect(
        Obstacle.fromMap('o', report(potholes, 'blocca')).reportedImpact,
        ObstacleImpact.blocks,
      );
      expect(
        Obstacle.fromMap('o', report(step, 'rallenta')).reportedImpact,
        ObstacleImpact.slows,
      );
      expect(Obstacle.fromMap('o', report(step)).reportedImpact, isNull);
      expect(
        Obstacle.fromMap('o', report(step, 'informa')).reportedImpact,
        isNull,
      );
      expect(Obstacle.fromMap('o', report(step, 'boh')).reportedImpact, isNull);
      expect(Obstacle.fromMap('o', report(step, 1)).reportedImpact, isNull);
    });

    test('stesso tipo, risposta diversa: gravità diversa', () {
      expect(
        Obstacle.fromMap('o', report(potholes)).impact,
        ObstacleImpact.slows,
      );
      expect(
        Obstacle.fromMap('o', report(potholes, 'blocca')).impact,
        ObstacleImpact.blocks,
      );
      expect(
        Obstacle.fromMap('o', report(works, 'rallenta')).impact,
        ObstacleImpact.slows,
      );
      expect(Obstacle.fromMap('o', report(works)).impact, ObstacleImpact.blocks);
    });

    test('i «No» della maggioranza valgono più della risposta', () {
      expect(
        obstacle(step, reported: ObstacleImpact.slows, no: ['a']).impact,
        ObstacleImpact.blocks,
      );
    });
  });

  test('isVotedImpassable: più «No» che «Sì» e «A fatica» insieme', () {
    expect(obstacle(potholes).isVotedImpassable, isFalse);
    expect(obstacle(potholes, no: ['a']).isVotedImpassable, isTrue);
    expect(obstacle(potholes, no: ['a'], yes: ['b']).isVotedImpassable, isFalse);
    expect(
      obstacle(potholes, no: ['a', 'b'], hard: ['c']).isVotedImpassable,
      isTrue,
    );
  });
}
