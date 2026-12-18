import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart' show Icons;
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/obstacle.dart';
import 'package:freeway/services/obstacle_service.dart';
import 'package:latlong2/latlong.dart';
import 'package:freeway/widgets/obstacle_sheets.dart';

Map<String, dynamic> report({Map<String, dynamic> extra = const {}}) => {
  'lat': 45.54,
  'lng': 10.22,
  'type': 'Gradino che rende impossibile il passaggio',
  'timestamp': Timestamp.fromDate(DateTime(2025, 3, 1, 10, 30)),
  'userId': 'alice',
  ...extra,
};

void main() {
  group('Obstacle.fromMap', () {
    test('legge i campi della segnalazione', () {
      final obstacle = Obstacle.fromMap('o1', report());
      expect(obstacle.id, 'o1');
      expect(obstacle.position.latitude, 45.54);
      expect(obstacle.userId, 'alice');
      expect(obstacle.reportedAt, DateTime(2025, 3, 1, 10, 30));
      expect(obstacle.confirmationCount, 0);
    });

    test('una segnalazione risolta resta salvata ma sparisce dalla mappa', () {
      final open = Obstacle.fromMap('o1', report());
      expect(open.isResolved, isFalse);
      expect(open.isHidden(DateTime(2025, 3, 2)), isFalse);
      final resolved = Obstacle.fromMap(
        'o1',
        report(
          extra: {
            'resolvedAt': Timestamp.fromDate(DateTime(2025, 3, 2, 9)),
            'resolvedBy': 'bob',
          },
        ),
      );
      expect(resolved.isResolved, isTrue);
      expect(resolved.resolvedBy, 'bob');
      expect(resolved.resolvedAt, DateTime(2025, 3, 2, 9));
      expect(resolved.isHidden(DateTime(2025, 3, 2)), isTrue);
      // Appena scritta l'ora del server non c'è ancora: è già risolta.
      final pending = Obstacle.fromMap(
        'o1',
        report(extra: {'resolvedBy': 'alice'}),
      );
      expect(pending.isResolved, isTrue);
    });

    test('usa la categoria salvata se valida', () {
      final obstacle = Obstacle.fromMap(
        'o1',
        report(extra: {'category': 'Sicurezza'}),
      );
      expect(obstacle.category, 'Sicurezza');
    });

    test('senza categoria salvata la ricava dal tipo', () {
      expect(
        Obstacle.fromMap('o1', report()).category,
        'Dislivello e pavimentazione',
      );
      final invalid = Obstacle.fromMap('o1', report(extra: {'category': 'x'}));
      expect(invalid.category, 'Dislivello e pavimentazione');
    });

    test('legge le conferme', () {
      final obstacle = Obstacle.fromMap(
        'o1',
        report(
          extra: {
            'confirmedBy': ['bob', 'carla'],
            'lastConfirmedAt': Timestamp.fromDate(DateTime(2025, 3, 5)),
          },
        ),
      );
      expect(obstacle.confirmationCount, 2);
      expect(obstacle.lastConfirmedAt, DateTime(2025, 3, 5));
    });
  });

  test('chi può confermare un ostacolo', () {
    final obstacle = Obstacle.fromMap(
      'o1',
      report(
        extra: {
          'confirmedBy': ['bob'],
        },
      ),
    );
    expect(obstacle.canBeConfirmedBy('alice'), isFalse, reason: 'autrice');
    expect(obstacle.canBeConfirmedBy('bob'), isFalse, reason: 'già confermato');
    expect(obstacle.canBeConfirmedBy('carla'), isTrue);
    expect(obstacle.canBeConfirmedBy(null), isFalse);
  });

  test('obstacleCategoryOf riconosce i tipi della lista e quelli vecchi', () {
    for (final entry in obstacleTypesByCategory.entries) {
      for (final type in entry.value) {
        expect(obstacleCategoryOf(type), entry.key);
      }
    }
    expect(
      obstacleCategoryOf('Cantieri sul marciapiede'),
      'Ostacoli temporanei',
    );
    expect(obstacleCategoryOf('Qualcos\'altro'), 'Altro');
  });

  test('timeAgo', () {
    final now = DateTime(2025, 3, 10, 12);
    expect(
      timeAgo(now.subtract(const Duration(seconds: 20)), now: now),
      'proprio ora',
    );
    expect(
      timeAgo(now.subtract(const Duration(minutes: 5)), now: now),
      '5 min fa',
    );
    expect(timeAgo(now.subtract(const Duration(days: 1)), now: now), 'ieri');
    expect(
      timeAgo(now.subtract(const Duration(days: 65)), now: now),
      '2 mesi fa',
    );
  });

  group('scadenza degli ostacoli temporanei', () {
    final reported = DateTime(2025, 3, 1);
    Obstacle make(String type, {DateTime? confirmed}) => Obstacle.fromMap('o', {
      'lat': 45.54,
      'lng': 10.22,
      'type': type,
      'timestamp': Timestamp.fromDate(reported),
      if (confirmed != null) 'lastConfirmedAt': Timestamp.fromDate(confirmed),
    });

    test('gli ostacoli permanenti non scadono', () {
      final step = make('Gradino che rende impossibile il passaggio');
      expect(step.expiresAt, isNull);
      expect(step.isExpired(DateTime(2030)), isFalse);
    });

    test('la durata dipende dal tipo di ostacolo', () {
      final car = make('Auto parcheggiata su scivolo o marciapiede');
      expect(car.expiresAt, DateTime(2025, 3, 2));
      expect(car.isExpired(DateTime(2025, 3, 1, 20)), isFalse);
      expect(car.isExpired(DateTime(2025, 3, 2, 1)), isTrue);

      final clutter = make('Rifiuti o ingombri che ostruiscono il passaggio');
      expect(clutter.expiresAt, DateTime(2025, 3, 4));

      final works = make('Cantieri con percorsi accessibili bloccati');
      expect(works.expiresAt, DateTime(2025, 3, 31));
      expect(works.isExpired(DateTime(2025, 3, 20)), isFalse);
    });

    test('un ascensore fuori servizio scade dopo 2 giorni', () {
      final lift = make(kOutOfServiceType);
      expect(lift.isTemporary, isTrue);
      expect(lift.isOutOfService, isTrue);
      expect(lift.category, 'Ostacoli temporanei');
      expect(lift.lifetime, const Duration(days: 2));
      expect(lift.expiresAt, reported.add(const Duration(days: 2)));
      expect(lift.icon, Icons.elevator_outlined);
    });

    test('un temporaneo di tipo non noto scade dopo 14 giorni', () {
      final old = Obstacle.fromMap('o', {
        'lat': 45.54,
        'lng': 10.22,
        'type': 'Ingombro vecchio stile',
        'category': 'Ostacoli temporanei',
        'timestamp': Timestamp.fromDate(reported),
      });
      expect(old.lifetime, Obstacle.temporaryLifetime);
      expect(old.expiresAt, DateTime(2025, 3, 15));
    });

    test('una conferma sposta la scadenza', () {
      final works = make(
        'Cantieri con percorsi accessibili bloccati',
        confirmed: DateTime(2025, 3, 10),
      );
      expect(works.expiresAt, DateTime(2025, 4, 9));
      final car = make(
        'Auto parcheggiata su scivolo o marciapiede',
        confirmed: DateTime(2025, 3, 10, 8),
      );
      expect(car.expiresAt, DateTime(2025, 3, 11, 8));
    });

    test('senza data (scrittura non ancora confermata) non scade', () {
      final pending = Obstacle.fromMap('o', {
        'lat': 1,
        'lng': 1,
        'type': 'Rifiuti o ingombri che ostruiscono il passaggio',
        'timestamp': null,
      });
      expect(pending.isExpired(DateTime(2030)), isFalse);
    });
  });

  group('findDuplicate', () {
    Obstacle at(String id, double lat, double lng, String type) =>
        Obstacle(id: id, position: LatLng(lat, lng), type: type);
    const step = 'Gradino che rende impossibile il passaggio';
    const car = 'Auto parcheggiata su scivolo o marciapiede';
    final obstacles = [
      at('far', 45.5420, 10.2200, step), // circa 220 m
      at('other-type', 45.5400, 10.2201, car), // circa 8 m, tipo diverso
      at('near', 45.5401, 10.2200, step), // circa 11 m
      at('nearest', 45.54005, 10.2200, step), // circa 6 m
    ];

    test('trova la segnalazione uguale più vicina', () {
      final found = findDuplicate(
        obstacles,
        const LatLng(45.5400, 10.2200),
        step,
      );
      expect(found?.id, 'nearest');
    });

    test('ignora tipi diversi e segnalazioni lontane', () {
      expect(
        findDuplicate(obstacles, const LatLng(45.5430, 10.2200), step),
        isNull,
      );
      expect(
        findDuplicate(
          obstacles,
          const LatLng(45.5400, 10.2200),
          'Tornelli non accessibili',
        ),
        isNull,
      );
    });
  });

  group("voti \"non c'è più\"", () {
    Obstacle withVotes(
      List<String> votes, {
      DateTime? votedAt,
      DateTime? confirmedAt,
    }) => Obstacle(
      id: 'v',
      position: const LatLng(45.54, 10.22),
      type: 'Gradino',
      userId: 'autore',
      notThereBy: votes,
      lastNotThereAt: votedAt,
      lastConfirmedAt: confirmedAt,
    );

    test('un voto non basta, due nascondono l\'ostacolo', () {
      final now = DateTime(2026, 11, 18);
      expect(withVotes(['a'], votedAt: now).isHidden(now), isFalse);
      expect(withVotes(['a', 'b'], votedAt: now).isHidden(now), isTrue);
    });

    test('una conferma dopo i voti lo fa ricomparire', () {
      final voted = DateTime(2026, 11, 18, 10);
      expect(
        withVotes(
          ['a', 'b'],
          votedAt: voted,
          confirmedAt: voted.add(const Duration(hours: 1)),
        ).isDismissedByVotes,
        isFalse,
      );
      expect(
        withVotes(
          ['a', 'b'],
          votedAt: voted,
          confirmedAt: voted.subtract(const Duration(hours: 1)),
        ).isDismissedByVotes,
        isTrue,
      );
    });

    test("chi può votare: non l'autore e non due volte", () {
      final o = withVotes(['a']);
      expect(o.canVoteNotThereBy('b'), isTrue);
      expect(o.canVoteNotThereBy('a'), isFalse);
      expect(o.canVoteNotThereBy('autore'), isFalse);
      expect(o.canVoteNotThereBy(null), isFalse);
    });
  });

  group('voti da remoto (punto 32)', () {
    test('fromMap legge i campi da remoto', () {
      final o = Obstacle.fromMap(
        'o1',
        report(
          extra: {
            'remote': true,
            'confirmedRemoteBy': ['a'],
            'notThereRemoteBy': ['b', 'c'],
            'passYesRemoteBy': ['d'],
            'passHardRemoteBy': ['e'],
            'passNoRemoteBy': ['f', 7],
          },
        ),
      );
      expect(o.reportedRemotely, isTrue);
      expect(o.confirmedRemoteBy, ['a']);
      expect(o.notThereRemoteBy, ['b', 'c']);
      expect(o.passYesRemoteBy, ['d']);
      expect(o.passHardRemoteBy, ['e']);
      expect(o.passNoRemoteBy, ['f']);
      expect(o.remotePassVoteCount, 3);
      expect(o.uidsIn('notThereRemoteBy'), ['b', 'c']);
      expect(Obstacle.fromMap('o2', report()).reportedRemotely, isFalse);
      expect(
        Obstacle.fromMap('o3', report(extra: {'remote': 'si'})).reportedRemotely,
        isFalse,
      );
    });

    Obstacle remoteVotes({
      List<String> notThereRemote = const [],
      List<String> passYesRemote = const [],
      List<String> confirmedRemote = const [],
      List<String> confirmed = const [],
      bool remote = false,
    }) => Obstacle(
      id: 'r',
      position: const LatLng(45.54, 10.22),
      type: 'Cantieri con percorsi accessibili bloccati',
      userId: 'autore',
      reportedAt: DateTime(2026, 11, 1),
      notThereRemoteBy: notThereRemote,
      passYesRemoteBy: passYesRemote,
      confirmedRemoteBy: confirmedRemote,
      confirmedBy: confirmed,
      reportedRemotely: remote,
    );

    test("due «non c'è più» da remoto non nascondono l'ostacolo", () {
      final o = remoteVotes(notThereRemote: ['a', 'b']);
      expect(o.isDismissedByVotes, isFalse);
      expect(o.isHidden(DateTime(2026, 11, 2)), isFalse);
    });

    test('due «si passa» da remoto non lo rendono superabile', () {
      expect(remoteVotes(passYesRemote: ['a', 'b']).isWheelchairPassable,
          isFalse);
    });

    test('una conferma da remoto non allunga la durata', () {
      expect(
        remoteVotes(confirmedRemote: ['a']).expiresAt,
        remoteVotes().expiresAt,
      );
    });

    test('«Segnalata da remoto» finché nessuno conferma sul posto', () {
      expect(remoteVotes(remote: true).isRemoteUnconfirmed, isTrue);
      expect(
        remoteVotes(remote: true, confirmedRemote: ['a']).isRemoteUnconfirmed,
        isTrue,
      );
      expect(
        remoteVotes(remote: true, confirmed: ['a']).isRemoteUnconfirmed,
        isFalse,
      );
      expect(remoteVotes().isRemoteUnconfirmed, isFalse);
    });

    test('da lontano non si vota due volte; da vicino il voto si ridà', () {
      final o = remoteVotes(confirmedRemote: ['a'], notThereRemote: ['b']);
      expect(o.canBeConfirmedBy('a', remote: true), isFalse);
      expect(o.canBeConfirmedBy('a'), isTrue);
      expect(o.canVoteNotThereBy('b', remote: true), isFalse);
      expect(o.canVoteNotThereBy('b'), isTrue);
      final p = remoteVotes(passYesRemote: ['c']);
      expect(p.canVotePassBy('c', remote: true), isFalse);
      expect(p.canVotePassBy('c'), isTrue);
      expect(p.canVotePassBy('autore'), isFalse);
    });
  });

  group('nota e icone dei tipi', () {
    test('nota si legge da data[\'nota\']; vuota o strana → null', () {
      expect(Obstacle.fromMap('o1', report()).note, isNull);
      expect(
        Obstacle.fromMap('o1', report(extra: {'nota': 'Gradino alto'})).note,
        'Gradino alto',
      );
      expect(Obstacle.fromMap('o1', report(extra: {'nota': '  '})).note, isNull);
      expect(Obstacle.fromMap('o1', report(extra: {'nota': 5})).note, isNull);
    });

    test('notes di un gruppo le raccoglie tutte', () {
      final a = Obstacle.fromMap('a', report(extra: {'nota': 'Prima'}));
      final b = Obstacle.fromMap('b', report());
      final c = Obstacle.fromMap('c', report(extra: {'nota': 'Terza'}));
      expect(Obstacle.merged([a, b, c]).notes, ['Prima', 'Terza']);
      expect(a.notes, ['Prima']);
      expect(b.notes, isEmpty);
    });

    test('obstacleIconOf dà le stesse icone del getter icon (14 tipi)', () {
      final types = [for (final l in obstacleTypesByCategory.values) ...l];
      expect(types, hasLength(14));
      for (final type in types) {
        final doc = Obstacle(
          id: 'x',
          position: const LatLng(45.5, 10.2),
          type: type,
        );
        expect(obstacleIconOf(type), doc.icon, reason: type);
      }
    });
  });
}
