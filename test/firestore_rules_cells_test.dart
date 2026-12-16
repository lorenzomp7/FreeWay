import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// firestore.rules (voci 109 e 110): i casi veri li provano
// firestore_tests/rules.test.mjs e celle.test.mjs con l'emulatore; qui si
// controlla solo che il testo delle regole resti coerente con ciò che
// scrive l'app.
Set<String> quoted(String list) => RegExp(
  r"'([^']+)'",
).allMatches(list).map((m) => m.group(1)!).toSet();

void main() {
  final rules = File('firestore.rules').readAsStringSync();

  test('una segnalazione nuova ha cella, stato e aggiornatoIl', () {
    final body = rules.substring(rules.indexOf('function validReport('));
    final only = RegExp(r'data\.keys\(\)\.hasOnly\(\[([^\]]*)\]\)')
        .firstMatch(body)!
        .group(1)!;
    final all = RegExp(r'data\.keys\(\)\.hasAll\(\[([^\]]*)\]\)')
        .firstMatch(body)!
        .group(1)!;
    for (final field in ['cella', 'stato', 'aggiornatoIl']) {
      expect(quoted(only), contains(field), reason: 'hasOnly $field');
      expect(quoted(all), contains(field), reason: 'hasAll $field');
    }
    expect(body, contains("data.cella.matches('^[0-9b-hjkmnp-z]{5}\$')"));
    expect(body, contains("data.stato == 'attiva'"));
    expect(body, contains('data.aggiornatoIl == request.time'));
  });

  test('ogni modifica di una segnalazione mette aggiornatoIl', () {
    final lists = RegExp(
      r'(?:affectedKeys\(\)|keys|changed)\s*\.hasOnly\(\[([^\]]*)\]\)',
    ).allMatches(rules).map((m) => quoted(m.group(1)!)).toList();
    // Conferme, voti, «grazie», risposte, risoluzione, ritiri, segnalazioni
    // di contenuti, controllo dell'amministratore e rimozione.
    expect(lists.length, greaterThanOrEqualTo(15));
    for (final list in lists) {
      expect(list, contains('aggiornatoIl'), reason: '$list');
    }
    expect(
      rules,
      contains("request.resource.data.get('aggiornatoIl', null) == request.time"),
    );
  });

  test('la cella non si cambia dopo la creazione', () {
    final lists = RegExp(
      r'(?:affectedKeys\(\)|keys|changed)\s*\.hasOnly\(\[([^\]]*)\]\)',
    ).allMatches(rules).map((m) => quoted(m.group(1)!));
    for (final list in lists) {
      expect(list, isNot(contains('cella')), reason: '$list');
    }
  });

  test('la rimozione è uno stato e la traccia anonima è ammessa', () {
    expect(rules, contains('function validRemoval()'));
    expect(rules, contains('function validTombstone()'));
    expect(rules, contains("request.resource.data.stato == 'rimossa'"));
    expect(
      rules,
      contains("keys.hasAny(['stato', 'userId', 'lat']) ? (validRemoval() || validTombstone())"),
    );
  });

  test('la foto si cancella con la segnalazione rimossa', () {
    final photo = rules.substring(rules.indexOf('match /foto/'));
    expect(photo, contains("getAfter(reportPath(reportId)).data.get('stato', '') == 'rimossa'"));
  });

  test('le segnalazioni non si cancellano e la rimozione propria non chiede limiti', () {
    final block = rules.substring(rules.indexOf('match /segnalazioni/'));
    expect(block, contains('allow delete: if false;'));
    final removal = rules.substring(rules.indexOf('function validRemoval()'));
    expect(
      removal.substring(0, removal.indexOf('}')),
      contains("resource.data.get('userId', '') == request.auth.uid"),
    );
  });
}
