import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/obstacle.dart';
import 'package:freeway/services/obstacle_service.dart';
import 'package:freeway/services/vote_band.dart';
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

  group('dati salvati su Firestore', () {
    const position = LatLng(45.54, 10.22);

    test('impact si salva solo con blocca o rallenta', () {
      Map<String, Object?> data(ObstacleImpact? impact) =>
          ObstacleService.reportData(
            position,
            potholes,
            'alice',
            impact: impact,
            timestamp: 0,
          );
      expect(data(ObstacleImpact.blocks)['impact'], 'blocca');
      expect(data(ObstacleImpact.slows)['impact'], 'rallenta');
      expect(data(ObstacleImpact.informs).containsKey('impact'), isFalse);
      expect(data(null).containsKey('impact'), isFalse);
      expect(data(null)['category'], 'Dislivello e pavimentazione');
      expect(
        ObstacleService.reportData(
          position,
          potholes,
          'alice',
          withCategory: false,
          timestamp: 0,
        ).keys,
        // Anche nel formato originale: cella, stato e aggiornatoIl.
        unorderedEquals([
          'lat',
          'lng',
          'type',
          'timestamp',
          'userId',
          'cella',
          'stato',
          'aggiornatoIl',
        ]),
      );
    });

    test('le regole accettano tutti i campi che l\'app scrive', () {
      final rules = File('firestore.rules').readAsStringSync();
      final function = rules.substring(
        rules.indexOf('function validReport('),
      );
      final match = RegExp(
        r'data\.keys\(\)\.hasOnly\(\[([^\]]*)\]\)',
      ).firstMatch(function);
      expect(match, isNotNull);
      final allowed = RegExp(
        r"'([^']+)'",
      ).allMatches(match!.group(1)!).map((m) => m.group(1)).toSet();
      final written = ObstacleService.reportData(
        position,
        step,
        'alice',
        impact: ObstacleImpact.blocks,
        withPhoto: true,
        remote: true,
        timestamp: 0,
      ).keys.toSet();
      expect(allowed.containsAll(written), isTrue, reason: '$written');
      expect(allowed, contains('impact'));
      expect(allowed, contains('remote'));
    });

    test('remote si salva solo come true', () {
      Map<String, Object?> data({required bool remote}) =>
          ObstacleService.reportData(
            position,
            potholes,
            'alice',
            remote: remote,
            timestamp: 0,
          );
      expect(data(remote: true)['remote'], true);
      expect(data(remote: false).containsKey('remote'), isFalse);
    });

    test('le regole conoscono tutti i campi di voto che l\'app scrive', () {
      final rules = File('firestore.rules').readAsStringSync();
      for (final kind in VoteKind.values) {
        for (final band in VoteBand.values) {
          for (final pass in PassVote.values) {
            final fields = ObstacleService.voteFields(kind, band, pass: pass);
            for (final field in [
              fields.list,
              ?fields.stamp,
              ...fields.demote,
            ]) {
              expect(rules, contains("'$field'"), reason: '$kind $band');
            }
          }
        }
      }
    });

    test('voteFields: sul posto e da remoto', () {
      final onSite = ObstacleService.voteFields(
        VoteKind.confirm,
        VoteBand.onSite,
      );
      expect(onSite.list, 'confirmedBy');
      expect(onSite.stamp, 'lastConfirmedAt');
      expect(onSite.demote, ['confirmedRemoteBy']);
      final remote = ObstacleService.voteFields(
        VoteKind.confirm,
        VoteBand.remote,
      );
      expect(remote.list, 'confirmedRemoteBy');
      expect(remote.stamp, 'lastRemoteVoteAt');
      expect(remote.demote, isEmpty);
      final no = ObstacleService.voteFields(
        VoteKind.pass,
        VoteBand.onSite,
        pass: PassVote.no,
      );
      expect(no.list, 'passNoBy');
      expect(no.stamp, 'lastPassVoteAt');
      expect(no.demote, [
        'passYesRemoteBy',
        'passHardRemoteBy',
        'passNoRemoteBy',
      ]);
      expect(
        ObstacleService.voteFields(
          VoteKind.notThere,
          VoteBand.remote,
        ).list,
        'notThereRemoteBy',
      );
    });
  });
}
