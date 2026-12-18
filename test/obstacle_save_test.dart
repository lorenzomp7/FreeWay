import 'dart:async';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/widgets.dart' show StringCharacters;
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
    const longWait = Duration(seconds: 5);
    const settle = Duration(milliseconds: 60);

    test('skipUpload vero alla conferma: la foto non parte, nessun problema',
        () async {
      var uploads = 0;
      final result = await ObstacleService.waitForSave(
        Future<void>.value(),
        upload: () async {
          uploads++;
          return 'problema';
        },
        skipUpload: () => true,
        timeout: longWait,
      );
      expect(uploads, 0);
      expect(result.queued, isFalse);
      expect(result.photoProblem, isNull);
    });

    test('skipUpload null: comportamento di sempre', () async {
      var uploads = 0;
      await ObstacleService.waitForSave(
        Future<void>.value(),
        upload: () async {
          uploads++;
          return null;
        },
        timeout: longWait,
      );
      expect(uploads, 1);
    });

    test('in coda e annullata prima della conferma: la foto non parte',
        () async {
      final commit = Completer<void>();
      var cancelled = false;
      var uploads = 0;
      final result = await ObstacleService.waitForSave(
        commit.future,
        upload: () async {
          uploads++;
          return null;
        },
        skipUpload: () => cancelled,
        timeout: shortWait,
      );
      expect(result.queued, isTrue);
      cancelled = true;
      commit.complete();
      await Future<void>.delayed(settle);
      expect(uploads, 0);
    });

    test('conferma prima del tempo: non è in coda', () async {
      var queuedCalls = 0;
      final result = await ObstacleService.waitForSave(
        Future<void>.value(),
        timeout: longWait,
        onQueued: () => queuedCalls++,
      );
      expect(result.queued, isFalse);
      expect(result.photoProblem, isNull);
      expect(queuedCalls, 0);
    });

    test('conferma prima del tempo con il motivo della foto', () async {
      final result = await ObstacleService.waitForSave(
        Future<void>.value(),
        upload: () async => 'foto non disponibili ora',
        timeout: longWait,
      );
      expect(result.queued, isFalse);
      expect(result.photoProblem, 'foto non disponibili ora');
    });

    test('la foto parte solo dopo la conferma', () async {
      final commit = Completer<void>();
      var uploads = 0;
      final result = ObstacleService.waitForSave(
        commit.future,
        upload: () async {
          uploads++;
          return null;
        },
        timeout: longWait,
      );
      await Future<void>.delayed(settle);
      expect(uploads, 0);
      commit.complete();
      expect((await result).queued, isFalse);
      expect(uploads, 1);
    });

    test('invio lento: i 5 secondi valgono solo per la conferma', () async {
      // Il commit è confermato subito, la foto impiega più del tempo massimo.
      final upload = Completer<String?>();
      var queuedCalls = 0;
      var done = false;
      final result = ObstacleService.waitForSave(
        Future<void>.value(),
        upload: () => upload.future,
        timeout: shortWait,
        onQueued: () => queuedCalls++,
      ).whenComplete(() => done = true);
      await Future<void>.delayed(settle);
      expect(done, isFalse);
      expect(queuedCalls, 0);
      upload.complete('Spazio per le foto esaurito');
      final saved = await result;
      expect(saved.queued, isFalse);
      expect(saved.photoProblem, 'Spazio per le foto esaurito');
      expect(queuedCalls, 0);
    });

    test('senza conferma entro il tempo: in coda', () async {
      final commit = Completer<void>();
      var queuedCalls = 0;
      final result = await ObstacleService.waitForSave(
        commit.future,
        timeout: shortWait,
        onQueued: () => queuedCalls++,
      );
      expect(result.queued, isTrue);
      expect(result.photoProblem, isNull);
      expect(queuedCalls, 1);
      // La conferma in ritardo non cambia niente e non dà errori.
      commit.complete();
      await Future<void>.delayed(Duration.zero);
      expect(queuedCalls, 1);
    });

    test('in coda: la foto parte alla conferma e un problema avvisa', () async {
      final commit = Completer<void>();
      final upload = Completer<String?>();
      var uploads = 0;
      final problems = <String>[];
      final result = await ObstacleService.waitForSave(
        commit.future,
        upload: () {
          uploads++;
          return upload.future;
        },
        timeout: shortWait,
        onLatePhotoProblem: problems.add,
      );
      expect(result.queued, isTrue);
      expect(uploads, 0);
      commit.complete();
      await Future<void>.delayed(Duration.zero);
      expect(uploads, 1);
      expect(problems, isEmpty);
      upload.complete('foto non disponibili ora');
      await Future<void>.delayed(Duration.zero);
      expect(problems, ['foto non disponibili ora']);
    });

    test('in coda: se la foto va bene non avvisa nessuno', () async {
      final commit = Completer<void>();
      final problems = <String>[];
      await ObstacleService.waitForSave(
        commit.future,
        upload: () async => null,
        timeout: shortWait,
        onLatePhotoProblem: problems.add,
      );
      commit.complete();
      await Future<void>.delayed(settle);
      expect(problems, isEmpty);
    });

    test('errore in ritardo: va a onLateError e la foto non parte', () async {
      final commit = Completer<void>();
      final lateErrors = <Object>[];
      var uploads = 0;
      final result = await ObstacleService.waitForSave(
        commit.future,
        upload: () async {
          uploads++;
          return null;
        },
        timeout: shortWait,
        onLateError: lateErrors.add,
      );
      expect(result.queued, isTrue);
      final error = denied();
      commit.completeError(error);
      await Future<void>.delayed(Duration.zero);
      expect(lateErrors, [error]);
      expect(uploads, 0);
    });

    test('errore prima del tempo: si rilancia e la foto non parte', () async {
      final lateErrors = <Object>[];
      var uploads = 0;
      await expectLater(
        ObstacleService.waitForSave(
          Future<void>.error(denied()),
          upload: () async {
            uploads++;
            return null;
          },
          timeout: longWait,
          onLateError: lateErrors.add,
        ),
        throwsA(isA<FirebaseException>()),
      );
      expect(lateErrors, isEmpty);
      expect(uploads, 0);
    });
  });

  group('cleanNote', () {
    test('spazi ai lati tolti, spazi multipli e a capo diventano uno', () {
      expect(ObstacleService.cleanNote('  Gradino\n\n alto   circa  '),
          'Gradino alto circa');
    });

    test('al massimo 200 caratteri', () {
      final long = 'a' * 250;
      expect(ObstacleService.cleanNote(long), hasLength(200));
      expect(ObstacleService.kNoteMaxLength, 200);
    });

    test('con emoji conta i caratteri visibili e non spezza le emoji', () {
      // 150 emoji da 2 unità UTF-16 (300 unità) + 100 lettere: 250 caratteri.
      final text = '\u{1F6A7}' * 150 + 'a' * 100;
      final clean = ObstacleService.cleanNote(text)!;
      expect(clean.characters.length, 200);
      expect(clean, '\u{1F6A7}' * 150 + 'a' * 50);
      // Emoji composta (famiglia, 11 unità UTF-16): resta intera.
      final family = '\u{1F468}\u200D\u{1F469}\u200D\u{1F467}\u200D\u{1F466}';
      final composed = ObstacleService.cleanNote('${'a' * 199}$family' 'bbb')!;
      expect(composed, 'a' * 199 + family);
    });

    test('vuota o solo spazi: null', () {
      expect(ObstacleService.cleanNote(''), isNull);
      expect(ObstacleService.cleanNote(' \n\t '), isNull);
    });
  });

  group('rejectedReason', () {
    test('permission-denied: parole semplici, con il limite di 30 secondi', () {
      final reason = ObstacleService.rejectedReason(denied());
      expect(reason, contains('30 secondi'));
      expect(reason, startsWith("il database l'ha rifiutata"));
    });

    test('mai il testo inglese dell\'errore', () {
      final other = FirebaseException(
        plugin: 'cloud_firestore',
        code: 'unavailable',
        message: 'The service is currently unavailable.',
      );
      expect(ObstacleService.rejectedReason(other), isNot(contains('service')));
      expect(
        ObstacleService.rejectedReason(StateError('Bad state: x')),
        isNot(contains('Bad state')),
      );
      expect(ObstacleService.rejectedReason(other), isNotEmpty);
      expect(ObstacleService.rejectedReason(Exception('x')), isNotEmpty);
    });
  });
}
