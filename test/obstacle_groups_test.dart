import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/obstacle.dart';
import 'package:freeway/services/obstacle_groups.dart';
import 'package:freeway/services/obstacle_service.dart';
import 'package:freeway/services/routing_service.dart';
import 'package:freeway/services/vote_band.dart';
import 'package:latlong2/latlong.dart';

const step = 'Gradino che rende impossibile il passaggio';
const ramp = 'Mancanza di rampa/ascensore';
const steep = 'Tratto di strada troppo ripido';
const potholes = 'Buche o pavimentazione accidentata';
const pole = 'Palo o colonna lungo la via pedonale';
const works = 'Cantieri con percorsi accessibili bloccati';
const car = 'Auto parcheggiata su scivolo o marciapiede';

const LatLng origin = LatLng(45.54, 10.22);
final DateTime day0 = DateTime(2026, 11, 1);

/// Il punto [east] metri a est e [north] metri a nord di [origin].
LatLng at(double east, [double north = 0]) {
  const metersPerDegree = 6371e3 * math.pi / 180;
  return LatLng(
    origin.latitude + north / metersPerDegree,
    origin.longitude +
        east / (metersPerDegree * math.cos(origin.latitude * math.pi / 180)),
  );
}

Obstacle report(
  String id,
  String type,
  LatLng position, {
  String? by,
  int minutes = 0,
  DateTime? reportedAt,
  bool noTime = false,
  List<String> passYes = const [],
  List<String> confirmed = const [],
  List<String> confirmedRemote = const [],
  List<String> thanked = const [],
}) => Obstacle(
  id: id,
  position: position,
  type: type,
  userId: by ?? 'u-$id',
  reportedAt: noTime
      ? null
      : (reportedAt ?? day0).add(Duration(minutes: minutes)),
  passYesBy: passYes,
  confirmedBy: confirmed,
  confirmedRemoteBy: confirmedRemote,
  thankedBy: thanked,
);

void main() {
  group('groupObstacles', () {
    final three = [
      report('a', step, origin, by: 'a'),
      report('b', ramp, at(6), by: 'b', minutes: 1),
      report('c', steep, at(0, 6), by: 'c', minutes: 2),
    ];

    test('3 segnalazioni di tipi vicini a 6 m diventano un gruppo', () {
      final groups = groupObstacles(three);
      expect(groups, hasLength(1));
      final group = groups.single;
      expect(group.isGroup, isTrue);
      expect(group.reporterCount, 3);
      expect(group.type, step);
      expect(group.id, 'a');
      expect(group.otherTypes, unorderedEquals([ramp, steep]));
      expect(groupContaining(groups, 'c'), same(group));
      expect(groupContaining(groups, 'z'), isNull);
    });

    test('due buche a 15 m restano due ostacoli', () {
      expect(
        groupObstacles([
          report('a', potholes, origin),
          report('b', potholes, at(15), minutes: 1),
        ]),
        hasLength(2),
      );
    });

    test('due cantieri si raggruppano entro 25 m', () {
      expect(
        groupObstacles([
          report('a', works, origin),
          report('b', works, at(20), minutes: 1),
        ]),
        hasLength(1),
      );
      expect(
        groupObstacles([
          report('a', works, origin),
          report('b', works, at(30), minutes: 1),
        ]),
        hasLength(2),
      );
    });

    test('un cantiere e un\'auto a 20 m restano separati', () {
      expect(
        groupObstacles([
          report('a', works, origin),
          report('b', car, at(20), minutes: 1),
        ]),
        hasLength(2),
      );
    });

    test('categorie diverse non si raggruppano anche a 3 m', () {
      expect(
        groupObstacles([
          report('a', step, origin),
          report('b', pole, at(3), minutes: 1),
        ]),
        hasLength(2),
      );
    });

    test('lo stesso utente con due invii conta una persona', () {
      final groups = groupObstacles([
        report('a', step, origin, by: 'u'),
        report('b', step, at(5), by: 'u', minutes: 1),
      ]);
      expect(groups, hasLength(1));
      expect(groups.single.reporterCount, 1);
      expect(groups.single.isReportedBy('u'), isTrue);
      expect(groups.single.canBeConfirmedBy('u'), isFalse);
    });

    test('il gruppo prende la gravità più alta', () {
      final group = groupObstacles([
        report('a', potholes, origin),
        report('b', step, at(5), minutes: 1),
      ]).single;
      expect(group.impact, ObstacleImpact.blocks);
      expect(group.type, step);
      expect(group.id, 'a');
    });

    test('la scadenza del gruppo è la più lontana', () {
      final group = groupObstacles([
        report('a', car, origin),
        report('b', works, at(5), minutes: 1),
      ]).single;
      expect(
        group.expiresAt,
        day0.add(const Duration(minutes: 1)).add(Obstacle.worksLifetime),
      );
      // Un membro senza scadenza (qui senza data) rende il gruppo
      // permanente.
      final permanent = groupObstacles([
        report('a', works, origin),
        report('b', works, at(5), noTime: true),
      ]).single;
      expect(permanent.expiresAt, isNull);
    });

    test("l'ordine di arrivo non cambia i gruppi", () {
      final shuffled = [three[2], three[0], three[1]];
      final groups = groupObstacles(shuffled);
      expect(groups, hasLength(1));
      expect(groups.single.id, 'a');
      expect(groups.single.documents.map((d) => d.id), ['a', 'b', 'c']);
    });

    test('le singole restano la stessa istanza', () {
      final single = report('a', step, origin);
      expect(groupObstacles([single]).single, same(single));
    });

    test('i «sì» su segnalazioni diverse del gruppo si sommano', () {
      final group = groupObstacles([
        report('a', step, origin, passYes: ['x']),
        report('b', step, at(5), minutes: 1, passYes: ['y']),
      ]).single;
      expect(group.isWheelchairPassable, isTrue);
    });

    test('sul percorso il gruppo conta una volta', () {
      final line = [at(-100), at(100)];
      expect(RoutingService.obstaclesAlong(line, three), hasLength(3));
      expect(
        RoutingService.obstaclesAlong(line, groupObstacles(three)),
        hasLength(1),
      );
    });
  });

  group('voteTargets', () {
    final group = Obstacle.merged([
      report('m1', step, origin, by: 'a', confirmedRemote: ['x']),
      report(
        'm2',
        step,
        at(3),
        by: 'b',
        minutes: 1,
        confirmed: ['x'],
        thanked: ['x'],
      ),
      report('m3', step, at(0, 3), by: 'x', minutes: 2),
      report('m4', step, at(3, 3), by: 'a', minutes: 3),
    ]);

    test('niente voti sulle proprie né doppi', () {
      expect(
        ObstacleService.voteTargets(group, 'x', VoteKind.confirm),
        ['m1', 'm4'],
      );
      expect(
        ObstacleService.voteTargets(
          group,
          'x',
          VoteKind.confirm,
          band: VoteBand.remote,
        ),
        ['m4'],
      );
    });

    test('un «grazie» per autore', () {
      expect(ObstacleService.voteTargets(group, 'y', VoteKind.thank), [
        'm1',
        'm2',
        'm3',
      ]);
      expect(ObstacleService.voteTargets(group, 'x', VoteKind.thank), ['m1']);
    });

    test('«non c\'è più» risolve tutte le segnalazioni del gruppo', () {
      expect(ObstacleService.voteTargets(group, 'x', VoteKind.resolve), [
        'm1',
        'm2',
        'm3',
        'm4',
      ]);
    });

    test('con tipi diversi risolve solo il tipo principale', () {
      final mixed = Obstacle.merged([
        report('s1', step, origin, by: 'a'),
        report('p1', potholes, at(3), by: 'b', minutes: 1),
        report('s2', step, at(0, 3), by: 'c', minutes: 2),
      ]);
      expect(mixed.type, step);
      expect(ObstacleService.voteTargets(mixed, 'x', VoteKind.resolve), [
        's1',
        's2',
      ]);
      // La buca resta: da sola è di nuovo un ostacolo sulla mappa.
      final left = [
        for (final d in mixed.documents)
          if (d.id == 'p1') d,
      ];
      expect(groupObstacles(left).single.id, 'p1');
    });

    test('anche i voti «non c\'è più» vanno solo al tipo principale', () {
      final mixed = Obstacle.merged([
        report('s1', step, origin, by: 'a'),
        report('p1', potholes, at(3), by: 'b', minutes: 1),
        report('s2', step, at(0, 3), by: 'c', minutes: 2),
      ]);
      expect(ObstacleService.voteTargets(mixed, 'x', VoteKind.notThere), [
        's1',
        's2',
      ]);
      expect(
        ObstacleService.voteTargets(
          mixed,
          'x',
          VoteKind.notThere,
          band: VoteBand.remote,
        ),
        ['s1', 's2'],
      );
      // Chi ha già votato su tutti i gradini non vota sulla buca.
      final voted = Obstacle.merged([
        Obstacle(
          id: 's1',
          position: origin,
          type: step,
          userId: 'a',
          reportedAt: day0,
          notThereBy: const ['x'],
        ),
        report('p1', potholes, at(3), by: 'b', minutes: 1),
      ]);
      expect(voted.canVoteNotThereBy('x'), isFalse);
      expect(ObstacleService.voteTargets(voted, 'x', VoteKind.notThere), isEmpty);
      // Le conferme invece vanno a tutte.
      expect(ObstacleService.voteTargets(voted, 'x', VoteKind.confirm), [
        's1',
        'p1',
      ]);
    });

    test('un gruppo è tolto dai voti solo se lo sono tutte le segnalazioni', () {
      final voted = DateTime(2026, 11, 20);
      Obstacle withVotes(String id, List<String> votes, int minutes) => Obstacle(
        id: id,
        position: origin,
        type: step,
        userId: 'u-$id',
        reportedAt: day0.add(Duration(minutes: minutes)),
        notThereBy: votes,
        lastNotThereAt: votes.isEmpty ? null : voted,
      );
      // Un voto su ognuna: unendo gli elenchi sarebbero due, ma nessuna
      // segnalazione è tolta.
      final split = Obstacle.merged([
        withVotes('a', ['x'], 0),
        withVotes('b', ['y'], 1),
      ]);
      expect(split.notThereBy, hasLength(2));
      expect(split.isDismissedByVotes, isFalse);
      final both = Obstacle.merged([
        withVotes('a', ['x', 'y'], 0),
        withVotes('b', ['x', 'z'], 1),
      ]);
      expect(both.isDismissedByVotes, isTrue);
      final one = Obstacle.merged([
        withVotes('a', ['x', 'y'], 0),
        withVotes('b', const [], 1),
      ]);
      expect(one.isDismissedByVotes, isFalse);
    });

    test('voteFields: elenchi sul posto, da remoto e da cui togliersi', () {
      final confirm = ObstacleService.voteFields(
        VoteKind.confirm,
        VoteBand.onSite,
      );
      expect(confirm.list, 'confirmedBy');
      expect(confirm.stamp, 'lastConfirmedAt');
      expect(confirm.demote, ['confirmedRemoteBy']);
      final remote = ObstacleService.voteFields(
        VoteKind.confirm,
        VoteBand.remote,
      );
      expect(remote.list, 'confirmedRemoteBy');
      expect(remote.stamp, 'lastRemoteVoteAt');
      expect(remote.demote, isEmpty);
      expect(
        ObstacleService.voteFields(
          VoteKind.pass,
          VoteBand.onSite,
          pass: PassVote.no,
        ).demote,
        ['passYesRemoteBy', 'passHardRemoteBy', 'passNoRemoteBy'],
      );
    });
  });
}
