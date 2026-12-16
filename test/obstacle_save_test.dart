import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/obstacle.dart';
import 'package:freeway/services/obstacle_cells.dart';
import 'package:freeway/services/obstacle_service.dart';
import 'package:latlong2/latlong.dart';

FirebaseException denied() =>
    FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied');

/// Esegue la catena di ripiego con regole che rifiutano i tentativi in
/// [rejected]; restituisce il risultato, i tentativi provati e se si è
/// arrivati al formato originale.
Future<(bool, List<SaveAttempt>, bool)> run({
  required bool photo,
  required bool impact,
  bool remote = false,
  Set<SaveAttempt> rejected = const {},
}) async {
  final tried = <SaveAttempt>[];
  var legacy = false;
  final saved = await ObstacleService.saveWithFallback(
    photo: photo,
    impact: impact,
    remote: remote,
    commit: (attempt) async {
      tried.add(attempt);
      if (rejected.contains(attempt)) throw denied();
    },
    legacy: () async {
      legacy = true;
    },
  );
  return (saved, tried, legacy);
}

const both = (photo: true, impact: true, remote: false);
const photoOnly = (photo: true, impact: false, remote: false);
const impactOnly = (photo: false, impact: true, remote: false);
const neither = (photo: false, impact: false, remote: false);
const everything = (photo: true, impact: true, remote: true);
const remoteOnly = (photo: false, impact: false, remote: true);

void main() {
  group('saveAttempts', () {
    test('foto e risposta: quattro tentativi dal più completo', () {
      expect(ObstacleService.saveAttempts(photo: true, impact: true), [
        both,
        photoOnly,
        impactOnly,
        neither,
      ]);
    });

    test('solo foto', () {
      expect(ObstacleService.saveAttempts(photo: true, impact: false), [
        photoOnly,
        neither,
      ]);
    });

    test('solo risposta', () {
      expect(ObstacleService.saveAttempts(photo: false, impact: true), [
        impactOnly,
        neither,
      ]);
    });

    test('né foto né risposta', () {
      expect(ObstacleService.saveAttempts(photo: false, impact: false), [
        neither,
      ]);
    });

    test('da remoto: cinque tentativi, «da remoto» si toglie per primo', () {
      expect(
        ObstacleService.saveAttempts(photo: true, impact: true, remote: true),
        [everything, both, photoOnly, impactOnly, neither],
      );
      expect(
        ObstacleService.saveAttempts(photo: false, impact: false, remote: true),
        [remoteOnly, neither],
      );
    });
  });

  group('saveWithFallback', () {
    test('con le regole nuove basta il primo tentativo', () async {
      final (saved, tried, legacy) = await run(photo: true, impact: true);
      expect(saved, isTrue);
      expect(tried, [both]);
      expect(legacy, isFalse);
    });

    test('regole senza impact: si salva la foto senza risposta', () async {
      final (saved, tried, legacy) = await run(
        photo: true,
        impact: true,
        rejected: {both, impactOnly},
      );
      expect(saved, isTrue);
      expect(tried, [both, photoOnly]);
      expect(legacy, isFalse);
    });

    test('regole senza foto: la risposta resta, la foto no', () async {
      final (saved, tried, legacy) = await run(
        photo: true,
        impact: true,
        rejected: {both, photoOnly},
      );
      expect(saved, isFalse);
      expect(tried, [both, photoOnly, impactOnly]);
      expect(legacy, isFalse);
    });

    test('regole vecchie: formato originale', () async {
      final (withPhoto, _, legacyWithPhoto) = await run(
        photo: true,
        impact: true,
        rejected: {both, photoOnly, impactOnly, neither},
      );
      expect(withPhoto, isFalse);
      expect(legacyWithPhoto, isTrue);

      final (withoutPhoto, tried, legacy) = await run(
        photo: false,
        impact: true,
        rejected: {impactOnly, neither},
      );
      expect(withoutPhoto, isTrue);
      expect(tried, [impactOnly, neither]);
      expect(legacy, isTrue);
    });

    test('senza foto il risultato è sempre vero', () async {
      final (saved, tried, _) = await run(
        photo: false,
        impact: true,
        rejected: {impactOnly},
      );
      expect(saved, isTrue);
      expect(tried, [impactOnly, neither]);
    });

    test('regole senza remote: si salvano foto e risposta', () async {
      final (saved, tried, legacy) = await run(
        photo: true,
        impact: true,
        remote: true,
        rejected: {everything},
      );
      expect(saved, isTrue);
      expect(tried, [everything, both]);
      expect(legacy, isFalse);
    });

    test('un errore diverso da permission-denied non si nasconde', () async {
      await expectLater(
        ObstacleService.saveWithFallback(
          photo: false,
          impact: false,
          commit: (_) async => throw FirebaseException(
            plugin: 'cloud_firestore',
            code: 'unavailable',
          ),
          legacy: () async => fail('Non doveva ripiegare'),
        ),
        throwsA(isA<FirebaseException>()),
      );
    });
  });
  group('cella, stato e aggiornatoIl nelle scritture (voci 109 e 110)', () {
    const position = LatLng(45.54, 10.22);

    test('la segnalazione scrive cella, stato attiva e aggiornatoIl', () {
      final data = ObstacleService.reportData(
        position,
        'Gradino',
        'alice',
        timestamp: 0,
        updatedAt: 7,
      );
      expect(data['cella'], 'u0p70');
      expect(data['stato'], 'attiva');
      expect(data['aggiornatoIl'], 7);
      // Di norma è l'ora del server, come `timestamp`.
      final live = ObstacleService.reportData(position, 'Gradino', 'alice');
      expect(live['aggiornatoIl'], isA<FieldValue>());
    });

    test('anche nel formato originale', () {
      final data = ObstacleService.reportData(
        position,
        'Gradino',
        'alice',
        withCategory: false,
        timestamp: 0,
      );
      expect(data['cella'], 'u0p70');
      expect(data['stato'], 'attiva');
      expect(data.containsKey('aggiornatoIl'), isTrue);
    });

    test('la cella è quella del punto', () {
      final data = ObstacleService.reportData(
        const LatLng(41.9028, 12.4964),
        'Gradino',
        'alice',
      );
      expect(data['cella'], geohash(41.9028, 12.4964));
    });

    test('la rimozione è solo stato rimossa e aggiornatoIl, mai limiti', () {
      expect(ObstacleService.removalFields(updatedAt: 5), {
        'stato': 'rimossa',
        'aggiornatoIl': 5,
      });
      // Due rimozioni di fila scrivono gli stessi campi: nessuna attesa.
      expect(
        ObstacleService.removalFields(updatedAt: 1).keys,
        ObstacleService.removalFields(updatedAt: 2).keys,
      );
    });

    test('ogni aggiornamento aggiunge aggiornatoIl', () {
      expect(withUpdatedAt({'stato': 'rimossa'}, updatedAt: 3), {
        'stato': 'rimossa',
        'aggiornatoIl': 3,
      });
      expect(
        withUpdatedAt({'a': 1})['aggiornatoIl'],
        isA<FieldValue>(),
      );
    });

    test('le segnalazioni delle celle si uniscono senza doppioni, dalla più recente', () {
      Obstacle at(String id, DateTime? when) => Obstacle(
        id: id,
        position: position,
        type: 'Gradino',
        reportedAt: when,
      );
      final merged = ObstacleService.unite([
        [at('a', DateTime(2026, 1, 1)), at('b', DateTime(2026, 3, 1))],
        [at('b', DateTime(2026, 3, 1)), at('c', DateTime(2026, 2, 1))],
        [at('d', null)],
      ]);
      expect(merged.map((o) => o.id), ['b', 'c', 'a', 'd']);
    });
  });
}
