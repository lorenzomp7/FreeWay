import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/obstacle.dart';
import 'package:freeway/services/obstacle_cell_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

const cell = 'u0p70';
final now = DateTime(2026, 12, 16, 12);

Timestamp at(int seconds, [int nanos = 0]) => Timestamp(1700000000 + seconds, nanos);

Map<String, dynamic> data(
  String type, {
  required Timestamp? updated,
  String stato = 'attiva',
  List<String> confirmedBy = const [],
}) => {
  'lat': 45.54,
  'lng': 10.22,
  'type': type,
  'category': 'Dislivello e pavimentazione',
  'userId': 'autore',
  'cella': cell,
  'stato': stato,
  'timestamp': at(0),
  'aggiornatoIl': ?updated,
  if (confirmedBy.isNotEmpty) 'confirmedBy': confirmedBy,
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('applyChanges', () {
    test('inserisce le segnalazioni nuove e ricorda l\'ultima ora vista', () {
      final copy = CellCopy.applyChanges(
        null,
        [('a', data('Gradino', updated: at(5))), ('b', data('Buca', updated: at(9)))],
        now,
      );
      expect(copy.docs.keys, unorderedEquals(['a', 'b']));
      expect(copy.lastSeen, at(9));
      expect(copy.lastOpened, now);
    });

    test('una segnalazione rimossa esce dalla copia', () {
      final first = CellCopy.applyChanges(
        null,
        [('a', data('Gradino', updated: at(5))), ('b', data('Buca', updated: at(6)))],
        now,
      );
      final second = CellCopy.applyChanges(
        first,
        [('a', data('Gradino', updated: at(10), stato: 'rimossa'))],
        now,
      );
      expect(second.docs.keys, ['b']);
      // Anche la rimozione fa avanzare l'ora vista.
      expect(second.lastSeen, at(10));
    });

    test('un voto sostituisce la segnalazione', () {
      final first = CellCopy.applyChanges(
        null,
        [('a', data('Gradino', updated: at(5)))],
        now,
      );
      final second = CellCopy.applyChanges(
        first,
        [('a', data('Gradino', updated: at(8), confirmedBy: ['x']))],
        now,
      );
      expect(second.docs, hasLength(1));
      final obstacle = Obstacle.fromMap('a', decodeDoc(second.docs['a']!));
      expect(obstacle.confirmedBy, ['x']);
      expect(second.lastSeen, at(8));
    });

    test('l\'ora vista è la più alta, non l\'ultima arrivata', () {
      final copy = CellCopy.applyChanges(
        null,
        [('a', data('Gradino', updated: at(9))), ('b', data('Buca', updated: at(2)))],
        now,
      );
      expect(copy.lastSeen, at(9));
      final later = CellCopy.applyChanges(
        copy,
        [('b', data('Buca', updated: at(3)))],
        now,
      );
      expect(later.lastSeen, at(9));
    });

    test('ignora le scritture in attesa del server (senza aggiornatoIl)', () {
      final copy = CellCopy.applyChanges(
        null,
        [('a', data('Gradino', updated: null))],
        now,
      );
      expect(copy.docs, isEmpty);
      expect(copy.lastSeen, isNull);
    });

    test('la precisione dei nanosecondi si conserva', () {
      final copy = CellCopy.applyChanges(
        null,
        [('a', data('Gradino', updated: at(5, 123456000)))],
        now,
      );
      expect(copy.lastSeen!.nanoseconds, 123456000);
    });
  });

  group('codifica', () {
    test('encode e decode: andata e ritorno', () {
      final original = data('Gradino', updated: at(5, 500), confirmedBy: ['x']);
      final encoded = encodeDoc(original);
      // Si può salvare come JSON.
      final viaJson = jsonDecode(jsonEncode(encoded)) as Map<String, dynamic>;
      expect(decodeDoc(Map<String, Object?>.from(viaJson)), original);
    });

    test('le date di Firestore diventano numeri', () {
      final encoded = encodeDoc(data('Gradino', updated: at(5)));
      expect(encoded['aggiornatoIl'], isA<Map>());
      expect(encoded['timestamp'], isNot(isA<Timestamp>()));
    });

    test('la copia si salva e si rilegge come JSON', () {
      final copy = CellCopy.applyChanges(
        null,
        [('a', data('Gradino', updated: at(5, 7)))],
        now,
      );
      final back = CellCopy.fromJson(jsonDecode(jsonEncode(copy.toJson())));
      expect(back, isNotNull);
      expect(back!.lastSeen, copy.lastSeen);
      expect(back.lastOpened, copy.lastOpened);
      expect(back.docs.keys, ['a']);
      expect(decodeDoc(back.docs['a']!)['type'], 'Gradino');
    });

    test('dati rovinati non sono una copia', () {
      expect(CellCopy.fromJson('boh'), isNull);
      expect(CellCopy.fromJson({'o': 'x', 'd': {}}), isNull);
    });
  });

  group('isStale', () {
    test('dopo 30 giorni senza aprirla', () {
      final copy = CellCopy(lastOpened: now);
      expect(isStale(copy, now.add(const Duration(days: 30))), isFalse);
      expect(
        isStale(copy, now.add(const Duration(days: 30, minutes: 1))),
        isTrue,
      );
      expect(isStale(copy, now.add(const Duration(days: 1))), isFalse);
    });
  });

  group('planQuery', () {
    test('senza copia: solo le segnalazioni attive', () {
      final plan = planQuery(cell, null);
      expect(plan, isA<ActiveQuery>());
      expect(plan.cell, cell);
    });

    test('copia senza ora vista: di nuovo le attive', () {
      expect(planQuery(cell, CellCopy(lastOpened: now)), isA<ActiveQuery>());
    });

    test('con l\'ora vista: solo le novità', () {
      final copy = CellCopy.applyChanges(
        null,
        [('a', data('Gradino', updated: at(5)))],
        now,
      );
      final plan = planQuery(cell, copy);
      expect(plan, isA<ChangedSince>());
      expect((plan as ChangedSince).lastSeen, at(5));
    });
  });

  group('MemoryObstacleCellStore', () {
    test('scrive, legge e cancella le celle non aperte da 30 giorni', () async {
      final store = MemoryObstacleCellStore();
      await store.write('old00', CellCopy(lastOpened: now));
      await store.write(
        'new00',
        CellCopy(lastOpened: now.add(const Duration(days: 20))),
      );
      expect(await store.read('old00'), isNotNull);
      await store.purge(now.add(const Duration(days: 31)));
      expect(await store.read('old00'), isNull);
      expect(await store.read('new00'), isNotNull);
      await store.clear();
      expect(await store.read('new00'), isNull);
    });
  });

  group('PrefsObstacleCellStore', () {
    test('salva e rilegge una cella', () async {
      final store = PrefsObstacleCellStore();
      expect(await store.read(cell), isNull);
      final copy = CellCopy.applyChanges(
        null,
        [('a', data('Gradino', updated: at(5, 9)))],
        now,
      );
      await store.write(cell, copy);
      final back = await PrefsObstacleCellStore().read(cell);
      expect(back, isNotNull);
      expect(back!.lastSeen, at(5, 9));
      expect(back.docs.keys, ['a']);
    });

    test('purge cancella solo le celle vecchie', () async {
      final store = PrefsObstacleCellStore();
      await store.write('old00', CellCopy(lastOpened: now));
      await store.write(
        'new00',
        CellCopy(lastOpened: now.add(const Duration(days: 25))),
      );
      await store.purge(now.add(const Duration(days: 31)));
      expect(await store.read('old00'), isNull);
      expect(await store.read('new00'), isNotNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList(PrefsObstacleCellStore.indexKey), ['new00']);
      expect(prefs.containsKey(PrefsObstacleCellStore.keyOf('old00')), isFalse);
    });

    test('clear cancella tutte le celle e l\'indice', () async {
      final store = PrefsObstacleCellStore();
      await store.write('aaaaa', CellCopy(lastOpened: now));
      await store.write('bbbbb', CellCopy(lastOpened: now));
      await store.clear();
      expect(await store.read('aaaaa'), isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getKeys().where((k) => k.startsWith(PrefsObstacleCellStore.indexKey)),
        isEmpty,
      );
    });

    test('una copia illeggibile è come se non ci fosse', () async {
      SharedPreferences.setMockInitialValues({
        PrefsObstacleCellStore.keyOf(cell): '{non è json',
      });
      expect(await PrefsObstacleCellStore().read(cell), isNull);
    });

    test('la memoria piena fa cancellare le celle aperte meno di recente', () {
      final victims = PrefsObstacleCellStore.cellsToEvict({
        'a': DateTime(2026, 1, 4),
        'b': DateTime(2026, 1, 1),
        'c': DateTime(2026, 1, 3),
        'd': DateTime(2026, 1, 2),
        'e': DateTime(2025, 1, 1),
      }, keep: 'e');
      // Un quarto delle altre (almeno una), la più vecchia per prima, e mai
      // la cella che si sta scrivendo.
      expect(victims, ['b']);
      expect(
        PrefsObstacleCellStore.cellsToEvict({
          'a': DateTime(2026, 1, 1),
        }, keep: 'a'),
        isEmpty,
      );
      expect(
        PrefsObstacleCellStore.cellsToEvict({
          'a': DateTime(2026, 1, 1),
          'b': DateTime(2026, 1, 2),
        }, keep: 'b'),
        ['a'],
      );
    });
  });
}
