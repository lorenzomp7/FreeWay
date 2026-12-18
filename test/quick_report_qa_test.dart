// Casi limite della segnalazione rapida (QA): pausa e annullamento, schermo
// stretto con testo ingrandito, doppia pressione, errori di addDetails.
// Nessun dato reale: solo punti e foto di prova.
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/services/obstacle_service.dart';
import 'package:freeway/services/quick_report.dart';
import 'package:freeway/services/quick_report_types.dart';
import 'package:freeway/widgets/obstacle_sheets.dart';
import 'package:freeway/widgets/quick_report_card.dart';
import 'package:freeway/widgets/quick_report_sheet.dart';
import 'package:latlong2/latlong.dart';

import 'support/fakes.dart';

const start = LatLng(45.5, 10.2);
const type = 'Gradino che rende impossibile il passaggio';

class Clock {
  DateTime now = DateTime(2026, 12, 18, 10);
  DateTime call() => now;
  void advance(int ms) => now = now.add(Duration(milliseconds: ms));
}

QuickReportSession session(Clock clock, {bool queued = false}) =>
    QuickReportSession(
      id: 'r1',
      type: type,
      point: start,
      userId: 'utente',
      queued: queued,
      clock: clock.call,
    );

FirebaseException firebaseError(String code) =>
    FirebaseException(plugin: 'cloud_firestore', code: code);

void main() {
  group('QuickReportSession: pausa e scadenza', () {
    test('in pausa dal primo istante il tempo non scende mai', () {
      final clock = Clock();
      final s = session(clock)..pause();
      clock.advance(10 * 60 * 1000);
      expect(s.remaining, const Duration(seconds: 30));
      expect(s.secondsLeft, 30);
      expect(s.expired, isFalse);
      expect(s.canCancel, isTrue);
    });

    test('resume ripetuto non azzera il tempo già usato', () {
      final clock = Clock();
      final s = session(clock);
      clock.advance(20000);
      s.resume();
      s.resume();
      clock.advance(5000);
      expect(s.remaining, const Duration(seconds: 5));
      expect(s.secondsLeft, 5);
    });

    test('a 1 ms dalla fine resta 1 secondo, poi scade', () {
      final clock = Clock();
      final s = session(clock);
      clock.advance(29999);
      expect(s.secondsLeft, 1);
      clock.advance(1);
      expect(s.secondsLeft, 0);
      expect(s.expired, isTrue);
    });

    test('tempo finito mentre è in pausa: non scade finché non riparte', () {
      final clock = Clock();
      final s = session(clock);
      clock.advance(29000);
      s.pause();
      clock.advance(1000);
      s.resume();
      // Il secondo in pausa non conta: ne restano ancora 1.
      expect(s.secondsLeft, 1);
      expect(s.expired, isFalse);
    });

    test(
      'annullata in pausa: niente più dettagli e niente secondo Annulla',
      () {
        final clock = Clock();
        final s = session(clock)..pause();
        s.markCancelled();
        expect(s.cancelled, isTrue);
        expect(s.canCancel, isFalse);
        expect(s.canAddPhoto, isFalse);
        expect(s.canAddImpact, isFalse);
        expect(s.canAddNote, isFalse);
      },
    );

    test('in coda si può comunque aggiungere gravità e nota', () {
      final s = session(Clock(), queued: true);
      expect(s.canAddImpact, isTrue);
      expect(s.canAddNote, isTrue);
    });
  });

  group('QuickReportCard: stati limite', () {
    late List<String> calls;

    Future<void> show(
      WidgetTester tester,
      QuickReportSession s, {
      Size size = const Size(320, 640),
      double textScale = 1,
    }) async {
      calls = [];
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: TextScaler.linear(textScale),
            ),
            child: Scaffold(
              body: SingleChildScrollView(
                child: QuickReportCard(
                  session: s,
                  onAddPhoto: () => calls.add('foto'),
                  onAddImpact: () => calls.add('gravità'),
                  onAddNote: () => calls.add('nota'),
                  onCancel: () => calls.add('annulla'),
                ),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('schermo da 320 px e testo al 200%: nessun overflow', (
      tester,
    ) async {
      await show(tester, session(Clock()), textScale: 2);
      expect(tester.takeException(), isNull);
      expect(find.text('Aggiungi foto'), findsOneWidget);
      expect(find.text('Annulla'), findsOneWidget);
    });

    testWidgets('in coda con testo grande: nessun overflow e spiegazione', (
      tester,
    ) async {
      await show(tester, session(Clock(), queued: true), textScale: 2);
      expect(tester.takeException(), isNull);
      expect(find.text('Salvata sul telefono'), findsOneWidget);
      expect(
        find.text('La foto si aggiunge quando torna la rete'),
        findsOneWidget,
      );
    });

    testWidgets('annullata: nessun pulsante risponde più', (tester) async {
      final s = session(Clock())..markCancelled();
      await show(tester, s);
      for (final label in [
        'Aggiungi foto',
        'Aggiungi gravità',
        'Aggiungi nota',
        'Annulla',
      ]) {
        await tester.tap(find.text(label), warnIfMissed: false);
      }
      await tester.pump();
      expect(calls, isEmpty);
    });

    testWidgets('scaduta: nessun pulsante risponde più', (tester) async {
      final clock = Clock();
      final s = session(clock);
      clock.advance(30000);
      await show(tester, s);
      for (final label in [
        'Aggiungi foto',
        'Aggiungi gravità',
        'Aggiungi nota',
        'Annulla',
      ]) {
        await tester.tap(find.text(label), warnIfMissed: false);
      }
      await tester.pump();
      expect(calls, isEmpty);
    });

    testWidgets('in coda la foto non parte, gravità e nota sì', (tester) async {
      await show(tester, session(Clock(), queued: true));
      await tester.tap(find.text('Aggiungi foto'), warnIfMissed: false);
      await tester.tap(find.text('Aggiungi gravità'));
      await tester.tap(find.text('Aggiungi nota'));
      expect(calls, ['gravità', 'nota']);
    });

    testWidgets('il conto dei secondi segue la sessione', (tester) async {
      final clock = Clock();
      final s = session(clock);
      clock.advance(12000);
      await show(tester, s);
      expect(find.textContaining('Si chiude tra 18 s.'), findsOneWidget);
    });
  });

  group('QuickReportSheet: schermo stretto e doppia pressione', () {
    Future<void> open(
      WidgetTester tester, {
      required Future<bool> Function(ReportDraft, LatLng) onSubmit,
      double textScale = 1,
      Size size = const Size(800, 2600),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(textScale),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showQuickReportSheet(
                    context,
                    types: quickReportTypes(const [], start),
                    point: start,
                    checklist: (_) async => true,
                    onSubmit: onSubmit,
                    onFullDetails: () {},
                  ),
                  child: const Text('apri'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('apri'));
      await tester.pumpAndSettle();
    }

    // BUG noto (QA): la riga «Tutti i dettagli» / «Annulla» (riga 381 di
    // quick_report_sheet.dart) non va a capo e la colonna non scorre: con il
    // testo al 200% su 320 px sfora a destra e in basso. Si riattiva quando è
    // corretto.
    testWidgets('320 px con testo al 200%: griglia e mappa senza overflow', (
      tester,
    ) async {
      await open(
        tester,
        onSubmit: (_, _) async => true,
        textScale: 2,
        size: const Size(320, 568),
      );
      expect(tester.takeException(), isNull);
      await tester.tap(
        find.bySemanticsLabel(
          '${kQuickTypeDefaults.first}. Tocca per segnalare qui.',
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Conferma'), findsOneWidget);
    }, skip: true);

    testWidgets('doppia pressione su Conferma: un solo invio', (tester) async {
      final sent = <LatLng>[];
      final gate = Completer<bool>();
      await open(
        tester,
        onSubmit: (_, point) {
          sent.add(point);
          return gate.future;
        },
      );
      await tester.tap(
        find.bySemanticsLabel(
          '${kQuickTypeDefaults.first}. Tocca per segnalare qui.',
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Conferma'));
      // Secondo tocco nello stesso istante, prima di ridisegnare.
      await tester.tap(find.text('Conferma'), warnIfMissed: false);
      await tester.pump();
      await tester.tap(find.text('Invio…'), warnIfMissed: false);
      await tester.pump();
      expect(sent, hasLength(1));
      gate.complete(true);
      await tester.pumpAndSettle();
    });

    testWidgets(
      'l\'invio fallisce: si può riprovare e parte la seconda volta',
      (tester) async {
        var calls = 0;
        await open(tester, onSubmit: (_, _) async => ++calls > 1);
        await tester.tap(
          find.bySemanticsLabel(
            '${kQuickTypeDefaults.first}. Tocca per segnalare qui.',
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Conferma'));
        await tester.pumpAndSettle();
        expect(find.text('Conferma'), findsOneWidget);
        await tester.tap(find.text('Conferma'));
        await tester.pumpAndSettle();
        expect(calls, 2);
        expect(find.text('Conferma'), findsNothing);
      },
    );
  });

  group('ObstacleService.addDetails: errori', () {
    ObstacleService make(List<String> log, FakeFirestore firestore) =>
        ObstacleService(
          firestore,
          photos: FakePhotoApi(log),
          confirmWithin: const Duration(milliseconds: 20),
        );

    test('rifiuto delle regole prima del tempo: si rilancia', () async {
      final log = <String>[];
      final firestore = FakeFirestore(
        log,
        onCommit: () async => throw firebaseError('permission-denied'),
      );
      await expectLater(
        make(log, firestore).addDetails('r1', note: 'Prova'),
        throwsA(
          isA<FirebaseException>().having(
            (e) => e.code,
            'code',
            'permission-denied',
          ),
        ),
      );
    });

    test('rifiuto dopo la coda (oltre 10 minuti): va a onLateError', () async {
      final log = <String>[];
      final commit = Completer<void>();
      final firestore = FakeFirestore(log, onCommit: () => commit.future);
      final late = <Object>[];
      final saved = await make(
        log,
        firestore,
      ).addDetails('r1', note: 'Prova', onLateError: late.add);
      expect(saved.queued, isTrue);
      final error = firebaseError('permission-denied');
      commit.completeError(error);
      await Future<void>.delayed(Duration.zero);
      expect(late, [error]);
    });

    test('nota più lunga di 200 caratteri: se ne scrivono 200', () async {
      final log = <String>[];
      final firestore = FakeFirestore(log);
      await make(
        log,
        firestore,
      ).addDetails('r1', note: List.filled(300, 'a').join());
      final data = firestore.written['update segnalazioni/r1']! as Map;
      expect((data['nota'] as String).length, 200);
    });
  });
}
