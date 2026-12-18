// Avviso di 30 secondi dopo l'invio: tempo, pausa, cosa si può aggiungere.
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/services/quick_report.dart';
import 'package:latlong2/latlong.dart';

class _Clock {
  DateTime now = DateTime(2026, 12, 18, 10);
  DateTime call() => now;
  void advance(int ms) => now = now.add(Duration(milliseconds: ms));
}

QuickReportSession session(_Clock clock, {bool photoInDraft = false}) =>
    QuickReportSession(
      id: 'r1',
      type: 'Gradino che rende impossibile il passaggio',
      point: const LatLng(45.5, 10.2),
      userId: 'utente',
      photoInDraft: photoInDraft,
      clock: clock.call,
    );

void main() {
  test('resta aperta 30 s, poi expired', () {
    final clock = _Clock();
    final s = session(clock);
    expect(s.expired, isFalse);
    clock.advance(29999);
    expect(s.expired, isFalse);
    clock.advance(1);
    expect(s.expired, isTrue);
    expect(s.remaining, Duration.zero);
    expect(s.canAddPhoto, isFalse);
    expect(s.canAddImpact, isFalse);
    expect(s.canAddNote, isFalse);
    expect(s.canCancel, isFalse);
  });

  test('secondsLeft arrotonda per eccesso', () {
    final clock = _Clock();
    final s = session(clock);
    expect(s.secondsLeft, 30);
    clock.advance(1);
    expect(s.secondsLeft, 30);
    clock.advance(999);
    expect(s.secondsLeft, 29);
    clock.advance(28500);
    expect(s.secondsLeft, 1);
  });

  test('in pausa il tempo non scorre; resume riparte da dove era', () {
    final clock = _Clock();
    final s = session(clock);
    clock.advance(10000);
    s.pause();
    expect(s.paused, isTrue);
    clock.advance(60000);
    expect(s.expired, isFalse);
    expect(s.remaining, const Duration(seconds: 20));
    s.resume();
    expect(s.paused, isFalse);
    clock.advance(19000);
    expect(s.expired, isFalse);
    clock.advance(1000);
    expect(s.expired, isTrue);
  });

  test('pause e resume ripetuti non sbagliano il conto', () {
    final clock = _Clock();
    final s = session(clock);
    s.pause();
    s.pause();
    clock.advance(5000);
    s.resume();
    s.resume();
    clock.advance(5000);
    expect(s.remaining, const Duration(seconds: 25));
  });

  test('dopo markCancelled niente dettagli e niente secondo Annulla', () {
    final clock = _Clock();
    final s = session(clock);
    expect(s.canCancel, isTrue);
    s.markCancelled();
    expect(s.cancelled, isTrue);
    expect(s.canCancel, isFalse);
    expect(s.canAddPhoto, isFalse);
    expect(s.canAddImpact, isFalse);
    expect(s.canAddNote, isFalse);
  });

  test('foto, gravità e nota una volta sola', () {
    final clock = _Clock();
    final s = session(clock);
    expect(s.canAddPhoto && s.canAddImpact && s.canAddNote, isTrue);
    s.photoAdded = true;
    s.impactAdded = true;
    s.noteAdded = true;
    expect(s.canAddPhoto, isFalse);
    expect(s.canAddImpact, isFalse);
    expect(s.canAddNote, isFalse);
    expect(s.canCancel, isTrue);
  });

  test('con photoInDraft canAddPhoto è falso e photoMayBeOnServer vero', () {
    final clock = _Clock();
    final s = session(clock, photoInDraft: true);
    expect(s.canAddPhoto, isFalse);
    expect(s.photoMayBeOnServer, isTrue);
    expect(session(clock).photoMayBeOnServer, isFalse);
  });

  test('photoAdded fa photoMayBeOnServer', () {
    final s = session(_Clock())..photoAdded = true;
    expect(s.photoMayBeOnServer, isTrue);
  });
}
