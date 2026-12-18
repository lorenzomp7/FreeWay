// Lista di controllo della foto: conferme, memoria sul dispositivo, licenza.
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/obstacle.dart';
import 'package:freeway/services/photo_checklist.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _BrokenPrefs implements SharedPreferences {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('memoria non disponibile');
}

Obstacle doc({String? file}) => Obstacle.fromMap('r1', {
  'lat': 45.5,
  'lng': 10.2,
  'type': 'Gradino',
  'hasPhoto': true,
  if (file != null) 'foto': {'file': file},
});

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PhotoChecklistPrefs.resetSession();
  });

  test('senza scelta salvata accepted è falso', () async {
    expect(await PhotoChecklistPrefs().accepted(), isFalse);
  });

  test('setAccepted(true) si ricorda', () async {
    await PhotoChecklistPrefs().setAccepted(true);
    expect(await PhotoChecklistPrefs().accepted(), isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(PhotoChecklistPrefs.acceptedKey), isTrue);
  });

  test('setAccepted(false) la richiede', () async {
    final prefs = PhotoChecklistPrefs();
    await prefs.setAccepted(true);
    await prefs.setAccepted(false);
    expect(await prefs.accepted(), isFalse);
  });

  test('memoria che fallisce: nessun errore, vale per la sessione', () async {
    final prefs = PhotoChecklistPrefs(
      preferences: () async => throw StateError('no'),
    );
    expect(await prefs.accepted(), isFalse);
    await prefs.setAccepted(true);
    expect(await prefs.accepted(), isTrue);
    final broken = PhotoChecklistPrefs(preferences: () async => _BrokenPrefs());
    await broken.setAccepted(false);
    expect(await broken.accepted(), isFalse);
  });

  test('checklistComplete solo con le tre', () {
    expect(checklistComplete({}), isFalse);
    expect(checklistComplete({PhotoCheck.showsObstacle}), isFalse);
    expect(
      checklistComplete({PhotoCheck.showsObstacle, PhotoCheck.ownCc0}),
      isFalse,
    );
    expect(checklistComplete(PhotoCheck.values.toSet()), isTrue);
  });

  test('photoLicenseText solo per foto sulla VM', () {
    expect(photoLicenseText(doc()), isNull);
    expect(
      photoLicenseText(doc(file: 'r1.jpg')),
      'Licenza CC0: chiunque può riusare questa foto',
    );
  });

  test('le tre etichette sono esattamente quelle della voce 55', () {
    expect([for (final c in PhotoCheck.values) c.label], [
      "Mostra l'ostacolo o l'ingresso",
      "L'ho scattata io e la pubblico con licenza CC0",
      'Non si vedono persone né targhe leggibili',
    ]);
  });
}
