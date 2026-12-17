import 'dart:async';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/services/obstacle_service.dart';
import 'package:freeway/services/photo_privacy.dart';
import 'package:image/image.dart' as img;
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
  bool Function()? stopFallback,
}) async {
  final tried = <SaveAttempt>[];
  var legacy = false;
  final saved = await ObstacleService.saveWithFallback(
    photo: photo,
    impact: impact,
    remote: remote,
    stopFallback: stopFallback,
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

/// Un Firestore che non si deve toccare: ogni chiamata lancia.
class _UntouchableFirestore extends Fake implements FirebaseFirestore {}

const both = (photo: true, impact: true, remote: false);
const photoOnly = (photo: true, impact: false, remote: false);
const impactOnly = (photo: false, impact: true, remote: false);
const neither = (photo: false, impact: false, remote: false);
const everything = (photo: true, impact: true, remote: true);
const remoteOnly = (photo: false, impact: false, remote: true);

void main() {
  group('add e l\'Exif', () {
    test('una foto con l\'Exif viene rifiutata prima di ogni scrittura', () async {
      final image = img.Image(width: 8, height: 8);
      image.exif.imageIfd.orientation = 6;
      final withExif = Uint8List.fromList(img.encodeJpg(image));
      expect(hasExifSegment(withExif), isTrue);

      final service = ObstacleService(_UntouchableFirestore());
      await expectLater(
        service.add(
          const LatLng(45.5, 10.2),
          'Gradino',
          'utente',
          photo: withExif,
        ),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            ObstacleService.exifPhotoError,
          ),
        ),
      );
    });
  });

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

    test('con stopFallback vero il rifiuto delle regole non ripiega', () async {
      final tried = <SaveAttempt>[];
      await expectLater(
        ObstacleService.saveWithFallback(
          photo: false,
          impact: true,
          stopFallback: () => true,
          commit: (attempt) async {
            tried.add(attempt);
            throw denied();
          },
          legacy: () async => fail('Non doveva ripiegare'),
        ),
        throwsA(
          isA<FirebaseException>().having(
            (e) => e.code,
            'code',
            'permission-denied',
          ),
        ),
      );
      expect(tried, [impactOnly]);
    });

    test('con stopFallback falso si ripiega come prima', () async {
      final (saved, tried, legacy) = await run(
        photo: false,
        impact: true,
        rejected: {impactOnly, neither},
        stopFallback: () => false,
      );
      expect(saved, isTrue);
      expect(tried, [impactOnly, neither]);
      expect(legacy, isTrue);
    });
  });

  group('waitForSave', () {
    const shortWait = Duration(milliseconds: 10);

    test('conferma prima del tempo: non è in coda', () async {
      var queuedCalls = 0;
      final result = await ObstacleService.waitForSave(
        Future.value(null),
        timeout: const Duration(seconds: 5),
        onQueued: () => queuedCalls++,
      );
      expect(result.queued, isFalse);
      expect(result.photoProblem, isNull);
      expect(queuedCalls, 0);
    });

    test('conferma prima del tempo con il motivo della foto', () async {
      final result = await ObstacleService.waitForSave(
        Future.value('foto non disponibili ora'),
        timeout: const Duration(seconds: 5),
      );
      expect(result.queued, isFalse);
      expect(result.photoProblem, 'foto non disponibili ora');
    });

    test('senza conferma entro il tempo: in coda', () async {
      final save = Completer<String?>();
      var queuedCalls = 0;
      final result = await ObstacleService.waitForSave(
        save.future,
        timeout: shortWait,
        onQueued: () => queuedCalls++,
      );
      expect(result.queued, isTrue);
      expect(result.photoProblem, isNull);
      expect(queuedCalls, 1);
      // La conferma in ritardo non cambia niente e non dà errori.
      save.complete(null);
      await Future<void>.delayed(Duration.zero);
      expect(queuedCalls, 1);
    });

    test('errore in ritardo: va a onLateError', () async {
      final save = Completer<String?>();
      final lateErrors = <Object>[];
      final result = await ObstacleService.waitForSave(
        save.future,
        timeout: shortWait,
        onLateError: lateErrors.add,
      );
      expect(result.queued, isTrue);
      final error = denied();
      save.completeError(error);
      await Future<void>.delayed(Duration.zero);
      expect(lateErrors, [error]);
    });

    test('errore prima del tempo: si rilancia e onLateError non parte', () async {
      final lateErrors = <Object>[];
      await expectLater(
        ObstacleService.waitForSave(
          Future<String?>.error(denied()),
          timeout: const Duration(seconds: 5),
          onLateError: lateErrors.add,
        ),
        throwsA(isA<FirebaseException>()),
      );
      expect(lateErrors, isEmpty);
    });
  });
}
