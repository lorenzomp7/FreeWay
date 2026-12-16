import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/obstacle.dart';
import 'package:freeway/services/moderation_service.dart';
import 'package:latlong2/latlong.dart';

const step = 'Gradino che rende impossibile il passaggio';

Obstacle photoReport({
  String id = 'r1',
  String by = 'autore',
  List<String> flaggedBy = const [],
  bool hidden = false,
  bool registered = false,
  String? review,
  List<String> unreliable = const [],
  String? status,
}) => Obstacle(
  id: id,
  position: const LatLng(45.54, 10.22),
  type: step,
  userId: by,
  hasPhoto: true,
  photoFlaggedBy: flaggedBy,
  photoHidden: hidden,
  photoFlagRegistered: registered,
  photoReview: review,
  unreliableBy: unreliable,
  status: status,
);

/// Gli elenchi tra apici di [function] in firestore.rules dopo [marker].
Set<String> rulesList(String function, String marker) {
  final rules = File('firestore.rules').readAsStringSync();
  final body = rules.substring(rules.indexOf(function));
  final start = body.indexOf(marker) + marker.length;
  final end = body.indexOf(']', start);
  return RegExp(
    r"'([^']+)'",
  ).allMatches(body.substring(start, end)).map((m) => m.group(1)!).toSet();
}

void main() {
  test('i motivi sono quelli ammessi dalle regole', () {
    final allowed = rulesList(
      'function validFlag(',
      'data.reason in [',
    );
    expect(FlagReason.values.map((r) => r.id).toSet(), allowed);
    expect(
      rulesList('function photoReasons(', 'return ['),
      FlagReason.values.where((r) => r.photo).map((r) => r.id).toSet(),
    );
    expect(
      FlagReason.values.where((r) => r.immediate).map((r) => r.id).toSet(),
      {'persona', 'offensiva'},
    );
  });

  test('il documento di moderazione ha solo i campi ammessi', () {
    final allowed = rulesList(
      'function validFlag(',
      'data.keys().hasOnly([',
    );
    final data = ModerationService.flagData(
      'r1',
      'u1',
      FlagReason.person,
      guest: true,
      timestamp: 0,
    );
    expect(allowed.containsAll(data.keys), isTrue, reason: '${data.keys}');
    expect(data['reason'], 'persona');
    expect(data['guest'], true);
    expect(ModerationService.flagId('r1', 'u1'), 'r1_u1');
  });

  group('hidesPhotoNow', () {
    bool hides(Obstacle doc, FlagReason reason, {bool guest = false}) =>
        ModerationService.hidesPhotoNow(doc, reason, guest: guest);

    test('«persona» nasconde subito solo da un account registrato', () {
      expect(hides(photoReport(), FlagReason.person), isTrue);
      expect(hides(photoReport(), FlagReason.offensive), isTrue);
      // Da un ospite conta come una delle due segnalazioni normali (D1).
      expect(hides(photoReport(), FlagReason.person, guest: true), isFalse);
      expect(
        hides(photoReport(), FlagReason.offensive, guest: true),
        isFalse,
      );
      expect(
        hides(
          photoReport(flaggedBy: ['a'], registered: true),
          FlagReason.person,
          guest: true,
        ),
        isTrue,
      );
      expect(
        hides(photoReport(flaggedBy: ['g1']), FlagReason.person, guest: true),
        isFalse,
      );
    });

    test('«non aggiornata» la prima volta no, la seconda sì', () {
      expect(hides(photoReport(), FlagReason.outdated), isFalse);
      expect(
        hides(
          photoReport(flaggedBy: ['a'], registered: true),
          FlagReason.unrelated,
        ),
        isTrue,
      );
    });

    test('due ospiti non bastano (D1)', () {
      expect(
        hides(photoReport(flaggedBy: ['g1']), FlagReason.outdated, guest: true),
        isFalse,
      );
      expect(
        hides(
          photoReport(flaggedBy: ['a'], registered: true),
          FlagReason.outdated,
          guest: true,
        ),
        isTrue,
      );
      expect(
        hides(photoReport(flaggedBy: ['g1']), FlagReason.outdated),
        isTrue,
      );
    });

    test('dopo il controllo «persona» da sola non basta (D2)', () {
      expect(hides(photoReport(review: 'ok'), FlagReason.person), isFalse);
      expect(
        hides(
          photoReport(review: 'ok', flaggedBy: ['a'], registered: true),
          FlagReason.person,
        ),
        isTrue,
      );
    });

    test('«falsa» non nasconde la foto', () {
      expect(hides(photoReport(), FlagReason.unreliable), isFalse);
    });
  });

  group('chi può segnalare', () {
    test('foto: non la propria, non nascosta, una volta', () {
      expect(photoReport().canFlagPhotoBy('u'), isTrue);
      expect(photoReport().canFlagPhotoBy('autore'), isFalse);
      expect(photoReport(hidden: true).canFlagPhotoBy('u'), isFalse);
      expect(photoReport(flaggedBy: ['u']).canFlagPhotoBy('u'), isFalse);
      expect(photoReport(unreliable: ['u']).canFlagPhotoBy('u'), isFalse);
      expect(photoReport().canFlagPhotoBy(null), isFalse);
    });

    test('segnalazione falsa: una volta, non la propria', () {
      expect(photoReport().canFlagReportBy('u'), isTrue);
      expect(photoReport(unreliable: ['u']).canFlagReportBy('u'), isFalse);
      expect(photoReport(flaggedBy: ['u']).canFlagReportBy('u'), isFalse);
      expect(photoReport().canFlagReportBy('autore'), isFalse);
    });

    test('fromMap legge i campi della moderazione', () {
      final o = Obstacle.fromMap('r', {
        'lat': 45.54,
        'lng': 10.22,
        'type': step,
        'hasPhoto': true,
        'photoFlaggedBy': ['a', 'b'],
        'photoHidden': true,
        'photoFlagRegistered': true,
        'photoReview': 'ok',
        'unreliableBy': ['c'],
      });
      expect(o.photoFlaggedBy, ['a', 'b']);
      expect(o.photoHidden, isTrue);
      expect(o.photoFlagRegistered, isTrue);
      expect(o.photoReview, 'ok');
      expect(o.unreliableBy, ['c']);
      expect(
        Obstacle.fromMap('r', {
          'lat': 45.54,
          'lng': 10.22,
          'type': step,
          'photoReview': 'forse',
        }).photoReview,
        isNull,
      );
    });

    test('nel gruppo la foto è quella del tipo principale', () {
      final group = Obstacle.merged([
        Obstacle(
          id: 'a',
          position: const LatLng(45.54, 10.22),
          type: 'Buche o pavimentazione accidentata',
          userId: 'x',
          reportedAt: DateTime(2026, 11, 1),
          hasPhoto: true,
        ),
        Obstacle(
          id: 'b',
          position: const LatLng(45.54, 10.22),
          type: step,
          userId: 'y',
          reportedAt: DateTime(2026, 11, 2),
          hasPhoto: true,
          photoHidden: true,
        ),
      ]);
      expect(group.type, step);
      expect(group.photoDocument?.id, 'b');
      expect(group.photoHidden, isTrue);
    });
  });

  test('limite di 30 secondi tra due segnalazioni di contenuti', () {
    final now = DateTime(2026, 12, 1, 12);
    expect(ModerationService.isTooSoon(null, now), isFalse);
    expect(
      ModerationService.isTooSoon(
        now.subtract(const Duration(seconds: 10)),
        now,
      ),
      isTrue,
    );
    expect(
      ModerationService.isTooSoon(
        now.subtract(const Duration(seconds: 45)),
        now,
      ),
      isFalse,
    );
  });

  test('«Togli dalla mappa» si riprova anche se è già risolta', () {
    expect(
      ModerationService.needsDismissUpdate({'type': step, 'userId': 'a'}),
      isTrue,
    );
    // Secondo tentativo: già risolta, si cancellano solo i documenti di
    // moderazione rimasti.
    expect(
      ModerationService.needsDismissUpdate({
        'type': step,
        'resolvedAt': DateTime(2026, 12, 1),
        'resolvedBy': 'admin1',
      }),
      isFalse,
    );
    expect(
      ModerationService.needsDismissUpdate({'resolvedBy': 'admin1'}),
      isFalse,
    );
    expect(ModerationService.needsDismissUpdate(null), isFalse);
  });

  test('«Archivia» scrive solo i campi da azzerare', () {
    expect(ModerationService.clearedFields(photoReport()), isEmpty);
    expect(
      ModerationService.clearedFields(
        photoReport(flaggedBy: ['a'], registered: true, unreliable: ['b']),
      ).keys,
      unorderedEquals([
        'photoFlaggedBy',
        'photoFlagRegistered',
        'unreliableBy',
      ]),
    );
    expect(
      ModerationService.clearedFields(photoReport(unreliable: ['b'])).keys,
      ['unreliableBy'],
    );
  });

  test('da controllare: foto nascoste o segnalate, «falsa» da due persone', () {
    final list = ModerationService.toReview([
      photoReport(id: 'ok'),
      photoReport(id: 'una-falsa', unreliable: ['a']),
      photoReport(id: 'due-false', unreliable: ['a', 'b']),
      photoReport(id: 'segnalata', flaggedBy: ['a']),
      photoReport(id: 'nascosta', hidden: true, flaggedBy: ['a']),
    ]);
    expect(list.map((r) => r.id), ['nascosta', 'due-false', 'segnalata']);
  });
  test('«Da controllare» salta le segnalazioni rimosse', () {
    final list = ModerationService.toReview([
      photoReport(id: 'rimossa', hidden: true, flaggedBy: ['a'], status: 'rimossa'),
      photoReport(id: 'attiva', flaggedBy: ['a']),
    ]);
    expect(list.map((r) => r.id), ['attiva']);
  });

  test('la lista parte dai documenti di moderazione, un id una volta sola', () {
    expect(
      ModerationService.reportIdsOf([
        {'reportId': 'r2', 'userId': 'a'},
        {'reportId': 'r1', 'userId': 'b'},
        {'reportId': 'r2', 'userId': 'c'},
        {'userId': 'senza-id'},
        {'reportId': '', 'userId': 'vuoto'},
        {'reportId': 7},
      ]),
      ['r2', 'r1'],
    );
    expect(ModerationService.reportIdsOf(const []), isEmpty);
  });

  test('le regole fanno leggere tutta la moderazione solo all\'amministratore', () {
    final rules = File('firestore.rules').readAsStringSync();
    final block = rules.substring(rules.indexOf('match /moderazione/'));
    final read = block.substring(
      block.indexOf('allow read'),
      block.indexOf('allow delete'),
    );
    expect(read, contains('isAdmin()'));
  });
}
