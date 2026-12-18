import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/services/approval_service.dart';

AccessRequest request(String uid, DateTime? at) =>
    AccessRequest(uid: uid, email: '$uid@example.test', createdAt: at);

class FakeSource implements AccessSource {
  final controller = StreamController<AccessUpdate>();
  final calls = <String>[];
  bool created = true;

  @override
  Stream<AccessUpdate> watchAccess(String uid) => controller.stream;

  @override
  Future<bool> ensureRequest(String uid, String email) async {
    calls.add('$uid/$email');
    return created;
  }
}

void main() {
  group('AccessUpdate.fromSnapshot', () {
    test('documento assente dalla cache: non si sa ancora', () {
      final u = AccessUpdate.fromSnapshot(exists: false, fromCache: true);
      expect(u.status, AccessStatus.unknown);
      expect(u.missingOnServer, isFalse);
    });

    test('documento assente dal server: in attesa e da creare', () {
      final u = AccessUpdate.fromSnapshot(exists: false, fromCache: false);
      expect(u.status, AccessStatus.pending);
      expect(u.missingOnServer, isTrue);
    });

    test('documento presente: legge lo stato e non va creato', () {
      final u = AccessUpdate.fromSnapshot(
        exists: true,
        fromCache: true,
        stato: 'approvato',
      );
      expect(u.status, AccessStatus.approved);
      expect(u.missingOnServer, isFalse);
    });
  });

  group('AccessCheck', () {
    late FakeSource source;
    late List<AccessStatus> statuses;
    var createdCount = 0;

    AccessCheck make({String? email = 'a@example.test', bool Function()? notAdmin}) {
      createdCount = 0;
      return AccessCheck(
        source: source,
        uid: 'u1',
        email: email,
        confirmNotAdmin: notAdmin == null ? null : () async => notAdmin(),
        onStatus: statuses.add,
        onRequestCreated: () => createdCount++,
      )..start();
    }

    setUp(() {
      source = FakeSource();
      statuses = [];
    });

    Future<void> pump() => Future<void>.delayed(Duration.zero);

    test('avvio offline: la richiesta nasce quando il server risponde', () async {
      make();
      source.controller.add(const AccessUpdate(AccessStatus.unknown));
      await pump();
      expect(source.calls, isEmpty);
      expect(createdCount, 0);
      source.controller.add(
        const AccessUpdate(AccessStatus.pending, missingOnServer: true),
      );
      await pump();
      expect(source.calls, ['u1/a@example.test']);
      expect(createdCount, 1);
      expect(statuses, [AccessStatus.unknown, AccessStatus.pending]);
    });

    test('la richiesta si prova una sola volta', () async {
      make();
      for (var i = 0; i < 3; i++) {
        source.controller.add(
          const AccessUpdate(AccessStatus.pending, missingOnServer: true),
        );
      }
      await pump();
      expect(source.calls, hasLength(1));
    });

    test('se la richiesta esiste già non dice «registrazione ricevuta»', () async {
      source.created = false;
      make();
      source.controller.add(
        const AccessUpdate(AccessStatus.pending, missingOnServer: true),
      );
      await pump();
      expect(source.calls, hasLength(1));
      expect(createdCount, 0);
    });

    test('con il documento presente non crea niente', () async {
      make();
      source.controller.add(const AccessUpdate(AccessStatus.approved));
      await pump();
      expect(source.calls, isEmpty);
    });

    test('senza email non crea niente', () async {
      make(email: null);
      source.controller.add(
        const AccessUpdate(AccessStatus.pending, missingOnServer: true),
      );
      await pump();
      expect(source.calls, isEmpty);
    });

    test('se non si sa se è amministratore non crea la richiesta', () async {
      make(notAdmin: () => false);
      source.controller.add(
        const AccessUpdate(AccessStatus.pending, missingOnServer: true),
      );
      await pump();
      expect(source.calls, isEmpty);
    });

    test('verificato che non è amministratore, la crea', () async {
      make(notAdmin: () => true);
      source.controller.add(
        const AccessUpdate(AccessStatus.pending, missingOnServer: true),
      );
      await pump();
      expect(source.calls, hasLength(1));
    });
  });

  group('retryAdminCheck', () {
    test('ripete finché riesce', () async {
      var n = 0;
      final r = await retryAdminCheck(() async {
        if (++n < 3) throw Exception('rete');
        return true;
      }, delay: Duration.zero);
      expect(r, isTrue);
      expect(n, 3);
    });

    test('dopo i tentativi falliti restituisce null, non false', () async {
      var n = 0;
      final r = await retryAdminCheck(() async {
        n++;
        throw Exception('rete');
      }, delay: Duration.zero);
      expect(r, isNull);
      expect(n, 3);
    });

    test('un esito false è definitivo', () async {
      var n = 0;
      final r = await retryAdminCheck(() async {
        n++;
        return false;
      }, delay: Duration.zero);
      expect(r, isFalse);
      expect(n, 1);
    });
  });

  group('writeBlockFor', () {
    test('ospite e stati che non scrivono', () {
      expect(
        writeBlockFor(isGuest: true, status: AccessStatus.approved),
        WriteBlock.askSignIn,
      );
      expect(
        writeBlockFor(isGuest: false, status: AccessStatus.guest),
        WriteBlock.askSignIn,
      );
      expect(
        writeBlockFor(isGuest: false, status: AccessStatus.pending),
        WriteBlock.pending,
      );
      expect(
        writeBlockFor(isGuest: false, status: AccessStatus.rejected),
        WriteBlock.rejected,
      );
    });

    test('approvato e non ancora noto scrivono', () {
      expect(
        writeBlockFor(isGuest: false, status: AccessStatus.approved),
        WriteBlock.none,
      );
      expect(
        writeBlockFor(isGuest: false, status: AccessStatus.unknown),
        WriteBlock.none,
      );
    });
  });

  group('AccessStatus.from', () {
    test('senza documento è in attesa', () {
      expect(AccessStatus.from(exists: false), AccessStatus.pending);
    });

    test('legge i tre stati; uno sconosciuto resta in attesa', () {
      expect(
        AccessStatus.from(exists: true, stato: 'approvato'),
        AccessStatus.approved,
      );
      expect(
        AccessStatus.from(exists: true, stato: 'rifiutato'),
        AccessStatus.rejected,
      );
      expect(
        AccessStatus.from(exists: true, stato: 'in_attesa'),
        AccessStatus.pending,
      );
      expect(
        AccessStatus.from(exists: true, stato: 'inventato'),
        AccessStatus.pending,
      );
    });

    test("l'amministratore conta come approvato, l'anonimo come ospite", () {
      expect(AccessStatus.from(exists: false, admin: true),
          AccessStatus.approved);
      expect(
        AccessStatus.from(exists: true, stato: 'rifiutato', admin: true),
        AccessStatus.approved,
      );
      expect(AccessStatus.from(anonymous: true), AccessStatus.guest);
    });

    test('canWrite: solo approvato e non ancora noto', () {
      expect(AccessStatus.approved.canWrite, isTrue);
      expect(AccessStatus.unknown.canWrite, isTrue);
      expect(AccessStatus.pending.canWrite, isFalse);
      expect(AccessStatus.rejected.canWrite, isFalse);
      expect(AccessStatus.guest.canWrite, isFalse);
    });
  });

  test('i messaggi sono quelli previsti e diversi tra loro', () {
    expect(
      kPendingApproval,
      'Registrazione ricevuta: un amministratore deve approvarla. '
      'Intanto puoi usare FreeWay come ospite.',
    );
    expect(kRejected, isNot(kPendingApproval));
    expect(kDeleteAccountLabel, "Elimina l'account");
  });

  test('i documenti hanno solo i campi ammessi dalle regole', () {
    final created = ApprovalService.requestData('a@example.test');
    expect(created.keys.toSet(), {'stato', 'email', 'creatoIl'});
    expect(created['stato'], 'in_attesa');
    expect(created['creatoIl'], isA<FieldValue>());

    final decision = ApprovalService.decisionData(true, 'admin1');
    expect(decision.keys.toSet(), {'stato', 'decisoDa', 'decisoIl'});
    expect(decision['stato'], 'approvato');
    expect(decision['decisoDa'], 'admin1');
    expect(decision['decisoIl'], isA<FieldValue>());
    expect(ApprovalService.decisionData(false, 'admin1')['stato'], 'rifiutato');
  });

  test('le richieste vanno dalla più vecchia, senza data in fondo', () {
    final sorted = ApprovalService.sortRequests([
      request('senza', null),
      request('nuova', DateTime(2026, 12, 2)),
      request('vecchia', DateTime(2026, 12, 1)),
    ]);
    expect(sorted.map((r) => r.uid), ['vecchia', 'nuova', 'senza']);
  });

  group('coerenza con firestore.rules', () {
    final rules = File('firestore.rules').readAsStringSync();

    test('i tre stati compaiono nelle regole', () {
      for (final stato in ['in_attesa', 'approvato', 'rifiutato']) {
        expect(rules, contains("'$stato'"));
      }
    });

    test('ogni create e update fuori da utenti richiede approved()', () {
      final users = rules.indexOf('match /utenti/{uid}');
      final usersEnd = rules.indexOf('\n    }\n', users);
      final outside = rules.substring(0, users) + rules.substring(usersEnd);
      // Ogni istruzione «allow ...» arriva fino al punto e virgola.
      final allows = RegExp(
        r'allow (create|update)[^;]*;',
      ).allMatches(outside).map((m) => m.group(0)!).toList();
      expect(allows, isNotEmpty);
      for (final a in allows) {
        expect(a, contains('approved()'), reason: a);
      }
    });
  });
}
