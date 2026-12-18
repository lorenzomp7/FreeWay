// ignore_for_file: subtype_of_sealed_class
// (I finti di Firestore implementano classi sealed: voluto, solo nei test.)
// Foto delle segnalazioni nei servizi: invio dopo la scrittura, lettura,
// cancellazione. Firestore e PhotoApi sono finti (test/support/fakes.dart):
// nessuna rete, nessuna foto vera.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/obstacle.dart';
import 'package:freeway/services/account_data_service.dart';
import 'package:freeway/services/moderation_service.dart';
import 'package:freeway/services/obstacle_service.dart';
import 'package:freeway/services/photo_privacy.dart';
import 'package:latlong2/latlong.dart';

import 'support/fakes.dart';

const point = LatLng(45.5, 10.2);

/// JPEG di prova senza Exif: solo SOI, un inizio dei dati e EOI.
final photo = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xDA, 0x00, 0x02, 0xFF, 0xD9]);

Obstacle report({String id = 'r1', bool hasPhoto = true, String? file}) =>
    Obstacle.fromMap(id, {
      'lat': 45.5,
      'lng': 10.2,
      'type': 'Gradino',
      'hasPhoto': hasPhoto,
      if (file != null) 'foto': {'file': file},
    });

FirebaseException unavailable() =>
    FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');

class _FakeMetadata extends Fake implements SnapshotMetadata {
  _FakeMetadata(this.hasPendingWrites);

  @override
  final bool hasPendingWrites;
}

class _FakeQueryDoc extends Fake
    implements QueryDocumentSnapshot<Map<String, dynamic>> {
  _FakeQueryDoc({required bool pending}) : metadata = _FakeMetadata(pending);

  @override
  String get id => 'r1';

  @override
  final SnapshotMetadata metadata;

  @override
  Map<String, dynamic> data() => {'lat': 45.5, 'lng': 10.2, 'type': 'Gradino'};
}

void main() {
  test('la foto di prova non ha l\'Exif', () {
    expect(hasExifSegment(photo), isFalse);
  });

  group('Obstacle.fromDoc', () {
    test('pending viene da hasPendingWrites', () {
      expect(Obstacle.fromDoc(_FakeQueryDoc(pending: true)).pending, isTrue);
      expect(Obstacle.fromDoc(_FakeQueryDoc(pending: false)).pending, isFalse);
    });
  });

  group('ObstacleService.add con la foto', () {
    test('la foto parte solo dopo la scrittura confermata', () async {
      final log = <String>[];
      final service = ObstacleService(
        FakeFirestore(log),
        photos: FakePhotoApi(log),
      );
      final saved = await service.add(point, 'Gradino', 'utente', photo: photo);
      expect(saved.queued, isFalse);
      expect(saved.photoProblem, isNull);
      expect(log, [
        'set segnalazioni/nuova1',
        'set limiti/utente',
        'commit',
        'upload nuova1',
      ]);
    });

    test('se la scrittura fallisce la foto non parte', () async {
      final log = <String>[];
      final service = ObstacleService(
        FakeFirestore(log, onCommit: () async => throw unavailable()),
        photos: FakePhotoApi(log),
      );
      await expectLater(
        service.add(point, 'Gradino', 'utente', photo: photo),
        throwsA(isA<FirebaseException>()),
      );
      expect(log.where((e) => e.startsWith('upload')), isEmpty);
    });

    test('senza foto non parte nessun invio', () async {
      final log = <String>[];
      final service = ObstacleService(
        FakeFirestore(log),
        photos: FakePhotoApi(log),
      );
      final saved = await service.add(point, 'Gradino', 'utente');
      expect(saved.queued, isFalse);
      expect(log.where((e) => e.startsWith('upload')), isEmpty);
    });

    test('invio lento oltre il tempo di conferma: non è in coda, c\'è il motivo',
        () async {
      final log = <String>[];
      final upload = Completer<String?>();
      final service = ObstacleService(
        FakeFirestore(log),
        photos: FakePhotoApi(log, onUpload: (_, _) => upload.future),
        confirmWithin: const Duration(milliseconds: 10),
      );
      var done = false;
      final result = service
          .add(point, 'Gradino', 'utente', photo: photo)
          .whenComplete(() => done = true);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(done, isFalse, reason: 'aspetta la foto, non la dà per in coda');
      upload.complete('foto non disponibili ora');
      final saved = await result;
      expect(saved.queued, isFalse);
      expect(saved.photoProblem, 'foto non disponibili ora');
    });

    test('in coda: la foto parte alla conferma e un problema avvisa', () async {
      final log = <String>[];
      final commit = Completer<void>();
      final problems = <String>[];
      var queuedCalls = 0;
      final service = ObstacleService(
        FakeFirestore(log, onCommit: () => commit.future),
        photos: FakePhotoApi(log, onUpload: (_, _) async => 'rete assente'),
        confirmWithin: const Duration(milliseconds: 10),
      );
      final saved = await service.add(
        point,
        'Gradino',
        'utente',
        photo: photo,
        onQueued: () => queuedCalls++,
        onLatePhotoProblem: problems.add,
      );
      expect(saved.queued, isTrue);
      expect(queuedCalls, 1);
      expect(log.where((e) => e.startsWith('upload')), isEmpty);
      commit.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(log.last, 'upload nuova1');
      expect(problems, ['rete assente']);
    });
  });

  group('ObstacleService.remove', () {
    test('foto sul server: dopo la rimozione si chiede di cancellare il file',
        () async {
      final log = <String>[];
      final service = ObstacleService(
        FakeFirestore(log),
        photos: FakePhotoApi(log),
      );
      await service.remove('r1', 'utente', photoOnServer: true);
      expect(log, [
        'delete segnalazioni/r1',
        'set limiti/utente',
        'commit',
        'delete r1',
      ]);
    });

    test('un errore nella cancellazione del file non blocca la rimozione',
        () async {
      final log = <String>[];
      final service = ObstacleService(
        FakeFirestore(log),
        photos: FakePhotoApi(log, deleteError: StateError('rete')),
      );
      await service.remove('r1', 'utente', photoOnServer: true);
      expect(log, contains('commit'));
      expect(log.last, 'delete r1');
    });

    test('server delle foto che dice di no: la rimozione resta valida', () async {
      final log = <String>[];
      final service = ObstacleService(
        FakeFirestore(log),
        photos: FakePhotoApi(log, deleteResult: false),
      );
      await service.remove('r1', 'utente', photoOnServer: true);
      expect(log, contains('commit'));
    });

    test('foto vecchia (foto/{id}) o nessuna foto: il server non si chiama',
        () async {
      final log = <String>[];
      final service = ObstacleService(
        FakeFirestore(log),
        photos: FakePhotoApi(log),
      );
      await service.remove('r1', 'utente', hasPhoto: true);
      expect(log, contains('delete foto/r1'));
      await service.remove('r2', 'utente');
      expect(log.where((e) => e == 'delete r1' || e == 'delete r2'), isEmpty);
    });
  });

  group('ObstacleService: segnalazione rapida', () {
    ObstacleService make(List<String> log, {FakeFirestore? firestore}) =>
        ObstacleService(
          firestore ?? FakeFirestore(log),
          photos: FakePhotoApi(log),
          confirmWithin: const Duration(milliseconds: 10),
        );

    test('newReportId dà un id che add poi usa', () async {
      final log = <String>[];
      final service = make(log);
      final id = service.newReportId();
      await service.add(point, 'Gradino', 'utente', id: id);
      expect(log.first, 'set segnalazioni/$id');
    });

    test('add con id scrive segnalazioni/<id>', () async {
      final log = <String>[];
      await make(log).add(point, 'Gradino', 'utente', id: 'mio');
      expect(log, ['set segnalazioni/mio', 'set limiti/utente', 'commit']);
    });

    test('add senza id come prima', () async {
      final log = <String>[];
      await make(log).add(point, 'Gradino', 'utente');
      expect(log.first, 'set segnalazioni/nuova1');
    });

    test('skipPhoto vero alla conferma: la foto non parte', () async {
      final log = <String>[];
      final saved = await make(log).add(
        point,
        'Gradino',
        'utente',
        photo: photo,
        skipPhoto: () => true,
      );
      expect(saved.queued, isFalse);
      expect(saved.photoProblem, isNull);
      expect(log.where((e) => e.startsWith('upload')), isEmpty);
    });

    test('attachPhoto: Exif, ArgumentError e nessun upload', () async {
      final log = <String>[];
      final withExif = Uint8List.fromList([
        0xFF, 0xD8, 0xFF, 0xE1, 0x00, 0x08, 0x45, 0x78, 0x69, 0x66, 0x00, 0x00, //
        0xFF, 0xD9,
      ]);
      await expectLater(
        make(log).attachPhoto('r1', withExif),
        throwsA(isA<ArgumentError>()),
      );
      expect(log, isEmpty);
    });

    test('attachPhoto: troppo grande, motivo e nessun upload', () async {
      final log = <String>[];
      final big = Uint8List(ObstacleService.maxPhotoBytes + 1)
        ..[0] = 0xFF
        ..[1] = 0xD8;
      final problem = await make(log).attachPhoto('r1', big);
      expect(problem, isNotNull);
      expect(log, isEmpty);
    });

    test('attachPhoto: ok, upload <id>', () async {
      final log = <String>[];
      expect(await make(log).attachPhoto('r1', photo), isNull);
      expect(log, ['upload r1']);
    });

    test('attachPhoto: motivo della VM', () async {
      final log = <String>[];
      final service = ObstacleService(
        FakeFirestore(log),
        photos: FakePhotoApi(log, onUpload: (_, _) async => 'spazio esaurito'),
      );
      expect(await service.attachPhoto('r1', photo), 'spazio esaurito');
    });

    test('attachPhoto: errore di rete, motivo semplice', () async {
      final log = <String>[];
      final service = ObstacleService(
        FakeFirestore(log),
        photos: FakePhotoApi(log, onUpload: (_, _) async => throw StateError('x')),
      );
      expect(await service.attachPhoto('r1', photo), isNotNull);
    });

    test('addDetails scrive solo impact e nota in update segnalazioni/<id>',
        () async {
      final log = <String>[];
      final firestore = FakeFirestore(log);
      final saved = await make(
        log,
        firestore: firestore,
      ).addDetails('r1', impact: ObstacleImpact.blocks, note: '  Gradino alto ');
      expect(saved.queued, isFalse);
      expect(log, ['update segnalazioni/r1', 'commit']);
      expect(firestore.written['update segnalazioni/r1'], {
        'impact': 'blocca',
        'nota': 'Gradino alto',
      });
    });

    test('addDetails: «da sapere» e nota vuota non si scrivono', () async {
      final log = <String>[];
      final firestore = FakeFirestore(log);
      final service = make(log, firestore: firestore);
      await service.addDetails('r1', impact: ObstacleImpact.slows);
      expect(firestore.written['update segnalazioni/r1'], {'impact': 'rallenta'});
      final other = FakeFirestore(<String>[]);
      await make(<String>[], firestore: other).addDetails(
        'r2',
        impact: ObstacleImpact.informs,
        note: '   ',
      );
      expect(other.written, isEmpty);
    });

    test('addDetails senza conferma entro confirmWithin: queued', () async {
      final log = <String>[];
      final commit = Completer<void>();
      final saved = await make(
        log,
        firestore: FakeFirestore(log, onCommit: () => commit.future),
      ).addDetails('r1', note: 'Prova');
      expect(saved.queued, isTrue);
      commit.complete();
    });

    test('remove con photoOnServer dopo Annulla cancella anche il file',
        () async {
      final log = <String>[];
      await make(log).remove('r1', 'utente', photoOnServer: true);
      expect(log.last, 'delete r1');
    });
  });

  group('ObstacleService.loadPhoto', () {
    final bytes = Uint8List.fromList([1, 2, 3]);

    test('foto nuova: dalla VM', () async {
      final log = <String>[];
      final service = ObstacleService(
        FakeFirestore(log),
        photos: FakePhotoApi(log, downloadResult: bytes),
      );
      expect(await service.loadPhoto(report(file: 'r1.jpg')), bytes);
      expect(log, ['download r1']);
    });

    test('foto vecchia: da foto/{id}, senza chiamare la VM', () async {
      final log = <String>[];
      final service = ObstacleService(
        FakeFirestore(
          log,
          docs: {
            'foto/r1': {'data': base64Encode(bytes)},
          },
        ),
        photos: FakePhotoApi(log),
      );
      expect(await service.loadPhoto(report()), bytes);
      expect(log, isEmpty);
    });

    test('foto vecchia che non c\'è: null', () async {
      final log = <String>[];
      final service = ObstacleService(FakeFirestore(log), photos: FakePhotoApi(log));
      expect(await service.loadPhoto(report()), isNull);
    });
  });

  group('ModerationService.deletePhoto', () {
    test('scrive, poi chiede alla VM di cancellare il file', () async {
      final log = <String>[];
      final firestore = FakeFirestore(log);
      final service = ModerationService(firestore, photos: FakePhotoApi(log));
      expect(await service.deletePhoto('r1'), isTrue);
      expect(log, [
        'delete foto/r1',
        'update segnalazioni/r1',
        'commit',
        'delete r1',
      ]);
      final update = firestore.written['update segnalazioni/r1'] as Map;
      expect(update['hasPhoto'], isFalse);
      expect(update['photoReview'], 'rimossa');
    });

    test('se il file resta sul server restituisce false', () async {
      final log = <String>[];
      final service = ModerationService(
        FakeFirestore(log),
        photos: FakePhotoApi(log, deleteResult: false),
      );
      expect(await service.deletePhoto('r1'), isFalse);
    });

    test('foto vecchia (onServer falso): la VM non si chiama', () async {
      final log = <String>[];
      final service = ModerationService(
        FakeFirestore(log),
        photos: FakePhotoApi(log),
      );
      expect(await service.deletePhoto('r1', onServer: false), isTrue);
      expect(log, isNot(contains('delete r1')));
      expect(log, contains('commit'));
    });
  });

  group('AccountDataService e le foto sul server', () {
    test('hasServerPhoto: solo se c\'è il file della foto nuova', () {
      expect(
        AccountDataService.hasServerPhoto({
          'foto': {'file': 'r1.jpg'},
        }),
        isTrue,
      );
      expect(AccountDataService.hasServerPhoto({'hasPhoto': true}), isFalse);
      expect(
        AccountDataService.hasServerPhoto({
          'foto': {'file': ''},
        }),
        isFalse,
      );
      expect(AccountDataService.hasServerPhoto({'foto': 'strano'}), isFalse);
    });

    test('deleteServerPhotos chiede la cancellazione di ogni foto', () async {
      final log = <String>[];
      await AccountDataService.deleteServerPhotos(FakePhotoApi(log), ['a', 'b']);
      expect(log, ['delete a', 'delete b']);
    });

    test('un errore su una foto non ferma le altre', () async {
      final log = <String>[];
      final api = FakePhotoApi(
        log,
        deleteError: StateError('rete'),
        deleteErrorIds: {'a'},
      );
      await AccountDataService.deleteServerPhotos(api, ['a', 'b']);
      expect(log, ['delete a', 'delete b']);
    });
  });
}
