import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/obstacle.dart';
import 'package:freeway/services/obstacle_avoidance.dart';
import 'package:latlong2/latlong.dart';

const step = 'Gradino che rende impossibile il passaggio';
const potholes = 'Buche o pavimentazione accidentata';
const signage = 'Mancanza di segnaletica adeguata';

Obstacle obstacle(
  String type, {
  String id = 'o',
  ObstacleImpact? reported,
  List<String> yes = const [],
  List<String> hard = const [],
  List<String> no = const [],
}) => Obstacle(
  id: id,
  position: const LatLng(45.54, 10.22),
  type: type,
  reportedImpact: reported,
  passYesBy: yes,
  passHardBy: hard,
  passNoBy: no,
);

void main() {
  group('blocksFor con l\'elenco predefinito', () {
    const types = kDefaultBlockingTypes;

    test('gradino sì, buche e segnaletica no', () {
      expect(blocksFor(obstacle(step), types), isTrue);
      expect(blocksFor(obstacle(potholes), types), isFalse);
      expect(blocksFor(obstacle(signage), types), isFalse);
    });

    test('la maggioranza di «No» blocca qualunque tipo', () {
      expect(blocksFor(obstacle(signage, no: ['a']), types), isTrue);
    });

    test('chi segnala decide per la sua segnalazione', () {
      expect(
        blocksFor(obstacle(step, reported: ObstacleImpact.slows), types),
        isFalse,
      );
      expect(
        blocksFor(
          obstacle(potholes, reported: ObstacleImpact.blocks),
          const <String>{},
        ),
        isTrue,
      );
    });

    test('superabile per più persone: non blocca mai', () {
      expect(
        blocksFor(obstacle(step, yes: ['a', 'b'], no: ['c']), types),
        isFalse,
      );
      expect(
        blocksFor(
          obstacle(step, yes: ['a', 'b'], reported: ObstacleImpact.blocks),
          types,
        ),
        isFalse,
      );
    });

    test('i testi vecchi seguono le parole chiave', () {
      expect(blocksFor(obstacle('Gradino'), types), isTrue);
      expect(blocksFor(obstacle('x'), types), isFalse);
      // Anche con l'elenco vuoto: non si possono scegliere.
      expect(blocksFor(obstacle('Gradino'), const <String>{}), isTrue);
    });
  });

  group('elenco scelto dall\'utente', () {
    test('aggiungere le buche le fa evitare, toglierle no', () {
      final withPotholes = {...kDefaultBlockingTypes, potholes};
      expect(blocksFor(obstacle(potholes), withPotholes), isTrue);
      final without = {...withPotholes}..remove(potholes);
      expect(blocksFor(obstacle(potholes), without), isFalse);
    });

    test('togliere i gradini: non si evitano più', () {
      final without = {...kDefaultBlockingTypes}..remove(step);
      expect(blocksFor(obstacle(step), without), isFalse);
    });

    test('blockingFor tiene solo quelli che bloccano', () {
      final list = [
        obstacle(step, id: 'g'),
        obstacle(potholes, id: 'b'),
        obstacle(signage, id: 's'),
      ];
      expect(
        blockingFor(list, kDefaultBlockingTypes).map((o) => o.id),
        ['g'],
      );
      expect(
        blockingFor(list, {...kDefaultBlockingTypes, potholes})
            .map((o) => o.id),
        ['g', 'b'],
      );
    });
  });

  test('avoidRank: prima chi blocca per gravità', () {
    expect(avoidRank(obstacle(step)), 0);
    expect(avoidRank(obstacle(potholes)), 1);
    expect(avoidRank(obstacle(potholes, reported: ObstacleImpact.blocks)), 0);
    expect(avoidRank(obstacle(signage, no: ['a'])), 0);
  });
}
