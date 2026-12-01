import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/services/obstacle_service.dart';

FirebaseException denied() =>
    FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied');

/// Esegue la catena di ripiego con regole che rifiutano i tentativi in
/// [rejected]; restituisce il risultato, i tentativi provati e se si è
/// arrivati al formato originale.
Future<(bool, List<SaveAttempt>, bool)> run({
  required bool photo,
  required bool impact,
  Set<SaveAttempt> rejected = const {},
}) async {
  final tried = <SaveAttempt>[];
  var legacy = false;
  final saved = await ObstacleService.saveWithFallback(
    photo: photo,
    impact: impact,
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

const both = (photo: true, impact: true);
const photoOnly = (photo: true, impact: false);
const impactOnly = (photo: false, impact: true);
const neither = (photo: false, impact: false);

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
}
