import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/info_page.dart';
import 'package:freeway/services/account_data_service.dart';

void main() {
  test('la copia dei dati è JSON leggibile con date ISO', () {
    final json = AccountDataService.buildExport(
      account: {'uid': 'u1', 'email': 'a@b.it', 'ospite': false},
      ownReports: [
        {
          'id': 'r1',
          'lat': 45.5,
          'lng': 10.2,
          'type': 'Gradino',
          'timestamp': Timestamp.fromMillisecondsSinceEpoch(0),
        },
      ],
      votes: {
        'confirmedBy': ['r2'],
        'thankedBy': ['r3'],
      },
      entrances: [
        {'id': 'i1', 'answer': 'gradini'},
      ],
      flags: [
        {
          'id': 'r9_u1',
          'reportId': 'r9',
          'reason': 'non_aggiornata',
          'timestamp': Timestamp.fromMillisecondsSinceEpoch(0),
        },
      ],
      limits: {'lastReportAt': Timestamp.fromMillisecondsSinceEpoch(0)},
      access: {
        'stato': 'in_attesa',
        'email': 'a@b.it',
        'creatoIl': Timestamp.fromMillisecondsSinceEpoch(0),
      },
      device: {
        'freeway.saved_places': '[{"name":"Casa"}]',
        'freeway.voice_speed': 'normal',
      },
    );
    final data = jsonDecode(json) as Map<String, dynamic>;
    expect(data['account']['uid'], 'u1');
    expect(data['segnalazioni'][0]['timestamp'], '1970-01-01T00:00:00.000Z');
    expect(data['votiSulleSegnalazioniAltrui']['confirmedBy'], ['r2']);
    expect(data['votiSulleSegnalazioniAltrui']['thankedBy'], ['r3']);
    expect(data['risposteSugliIngressi'][0]['answer'], 'gradini');
    expect(data['segnalazioniDiContenuti'][0]['reason'], 'non_aggiornata');
    expect(
      data['segnalazioniDiContenuti'][0]['timestamp'],
      '1970-01-01T00:00:00.000Z',
    );
    expect(data['limiti']['lastReportAt'], '1970-01-01T00:00:00.000Z');
    expect(data['richiestaDiAccesso']['stato'], 'in_attesa');
    expect(data['richiestaDiAccesso']['creatoIl'], '1970-01-01T00:00:00.000Z');
    // I valori salvati come JSON tornano strutturati.
    expect(
      data['suQuestoDispositivo']['freeway.saved_places'][0]['name'],
      'Casa',
    );
    expect(data['suQuestoDispositivo']['freeway.voice_speed'], 'normal');
  });

  test('si ritirano tutti i campi con il proprio uid', () {
    expect(AccountDataService.voteFields, [
      'confirmedBy',
      'notThereBy',
      'thankedBy',
      'passYesBy',
      'passHardBy',
      'passNoBy',
      'confirmedRemoteBy',
      'notThereRemoteBy',
      'passYesRemoteBy',
      'passHardRemoteBy',
      'passNoRemoteBy',
      'photoFlaggedBy',
      'unreliableBy',
    ]);
  });

  test('chi ha un account, ritirandosi da una foto, azzera il segno', () {
    expect(
      AccountDataService.resetsPhotoFlagRegistered(
        'photoFlaggedBy',
        guest: false,
      ),
      isTrue,
    );
    expect(
      AccountDataService.resetsPhotoFlagRegistered(
        'photoFlaggedBy',
        guest: true,
      ),
      isFalse,
    );
    expect(
      AccountDataService.resetsPhotoFlagRegistered(
        'confirmedBy',
        guest: false,
      ),
      isFalse,
    );
  });

  test('le regole permettono di ritirare ogni campo', () {
    final rules = File('firestore.rules').readAsStringSync();
    for (final field in AccountDataService.voteFields) {
      final function = field == 'photoFlaggedBy'
          ? 'withdrawsPhotoFlag()'
          : "withdrawsOwnVote('$field')";
      expect(rules, contains(function), reason: field);
    }
  });

  test("l'informativa è tra le schede e spiega diritti e servizi", () {
    expect(infoPages, contains(privacyPage));
    final text = [...privacyPage.paragraphs, ...privacyPage.bullets].join(' ');
    expect(text, contains('Titolare'));
    expect(text, contains('Lorenzo Mainetti'));
    expect(text, contains('lorenzomainettipm@gmail.com'));
    expect(text, contains('Garante'));
    expect(text, contains('Valhalla'));
    expect(text, contains('non vengono salvati'));
  });

  test('sessione vecchia: si chiede il nuovo accesso prima di cancellare', () {
    final now = DateTime.utc(2026, 12, 18, 12);
    expect(
      AccountDataService.isSessionFresh(
        now.subtract(const Duration(minutes: 2)),
        now,
      ),
      isTrue,
    );
    expect(
      AccountDataService.isSessionFresh(
        now.subtract(const Duration(minutes: 4)),
        now,
      ),
      isTrue,
    );
    expect(
      AccountDataService.isSessionFresh(
        now.subtract(const Duration(minutes: 5)),
        now,
      ),
      isFalse,
    );
    expect(AccountDataService.isSessionFresh(null, now), isTrue);
  });

  test("l'ordine: controllo sessione, dati, richiesta di accesso, account", () {
    final source = File('lib/services/account_data_service.dart')
        .readAsStringSync();
    final start = source.indexOf('Future<DeletionResult> deleteEverything');
    final body = source.substring(start);
    final fresh = body.indexOf('isSessionFresh(');
    final firstDelete = body.indexOf('batch.delete');
    final users = body.indexOf("collection('utenti').doc(uid).delete()");
    final account = body.indexOf('await user.delete()');
    expect(fresh, greaterThan(0));
    expect(fresh, lessThan(firstDelete));
    expect(users, greaterThan(firstDelete));
    expect(users, lessThan(account));
    expect(body.indexOf('OfflineRouteService().clear()'), lessThan(users));
  });
}
