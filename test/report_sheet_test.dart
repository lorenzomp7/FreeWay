import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/obstacle.dart';
import 'package:freeway/widgets/obstacle_sheets.dart';
import 'package:latlong2/latlong.dart';

const step = 'Gradino che rende impossibile il passaggio';
const potholes = 'Buche o pavimentazione accidentata';
const signage = 'Mancanza di segnaletica adeguata';
const blocksLabel = 'Blocca il passaggio';
const slowsLabel = 'Si passa, ma rallenta';
const typical = 'Valore tipico per questo ostacolo';

void main() {
  /// Apre la scheda di segnalazione; [result] riceve la bozza inviata.
  Future<void> open(
    WidgetTester tester,
    void Function(ReportDraft?) result,
  ) async {
    tester.view.physicalSize = const Size(800, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async =>
                    result(await showReportObstacleSheet(context)),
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

  bool selected(WidgetTester tester, String label) =>
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, label)).selected;

  Future<void> send(WidgetTester tester) async {
    await tester.tap(find.text('Invia segnalazione'));
    await tester.pumpAndSettle();
  }

  testWidgets('senza un tipo la domanda non c\'è', (tester) async {
    await open(tester, (_) {});
    expect(find.text('Si passa? (facoltativo)'), findsNothing);
    expect(find.byType(ChoiceChip), findsNothing);
  });

  testWidgets('le buche propongono «rallenta», ma senza toccare non si salva',
      (tester) async {
    ReportDraft? draft;
    await open(tester, (d) => draft = d);
    await tester.tap(find.text(potholes));
    await tester.pump();
    expect(find.text('Si passa? (facoltativo)'), findsOneWidget);
    expect(selected(tester, slowsLabel), isTrue);
    expect(selected(tester, blocksLabel), isFalse);
    expect(find.text(typical), findsOneWidget);
    await send(tester);
    expect(draft?.type, potholes);
    expect(draft?.impact, isNull);
  });

  testWidgets('chi tocca «Blocca» lo manda con la segnalazione', (
    tester,
  ) async {
    ReportDraft? draft;
    await open(tester, (d) => draft = d);
    await tester.tap(find.text(potholes));
    await tester.pump();
    await tester.tap(find.text(blocksLabel));
    await tester.pump();
    expect(selected(tester, blocksLabel), isTrue);
    expect(selected(tester, slowsLabel), isFalse);
    expect(find.text(typical), findsNothing);
    await send(tester);
    expect(draft?.impact, ObstacleImpact.blocks);
  });

  testWidgets('un tocco sul valore proposto lo conferma', (tester) async {
    ReportDraft? draft;
    await open(tester, (d) => draft = d);
    await tester.tap(find.text(step));
    await tester.pump();
    expect(selected(tester, blocksLabel), isTrue);
    expect(find.text(typical), findsOneWidget);
    await tester.tap(find.text(blocksLabel));
    await tester.pump();
    expect(selected(tester, blocksLabel), isTrue);
    expect(selected(tester, slowsLabel), isFalse);
    expect(find.text(typical), findsNothing);
    await send(tester);
    expect(draft?.type, step);
    expect(draft?.impact, ObstacleImpact.blocks);
  });

  testWidgets('toccare di nuovo la risposta scelta la toglie', (tester) async {
    ReportDraft? draft;
    await open(tester, (d) => draft = d);
    await tester.tap(find.text(step));
    await tester.pump();
    await tester.tap(find.text(blocksLabel));
    await tester.pump();
    expect(selected(tester, blocksLabel), isTrue);
    await tester.tap(find.text(blocksLabel));
    await tester.pump();
    expect(selected(tester, blocksLabel), isFalse);
    expect(selected(tester, slowsLabel), isFalse);
    await send(tester);
    expect(draft?.type, step);
    expect(draft?.impact, isNull);
  });

  testWidgets('la segnaletica non propone nessuna risposta', (tester) async {
    await open(tester, (_) {});
    await tester.tap(find.text(signage));
    await tester.pump();
    expect(find.byType(ChoiceChip), findsNWidgets(2));
    expect(selected(tester, blocksLabel), isFalse);
    expect(selected(tester, slowsLabel), isFalse);
    expect(find.text(typical), findsNothing);
  });

  testWidgets('cambiare tipo azzera la risposta', (tester) async {
    ReportDraft? draft;
    await open(tester, (d) => draft = d);
    await tester.tap(find.text(potholes));
    await tester.pump();
    await tester.tap(find.text(blocksLabel));
    await tester.pump();
    await tester.tap(find.text(signage));
    await tester.pump();
    expect(selected(tester, blocksLabel), isFalse);
    expect(selected(tester, slowsLabel), isFalse);
    await tester.tap(find.text(potholes));
    await tester.pump();
    expect(selected(tester, slowsLabel), isTrue);
    expect(find.text(typical), findsOneWidget);
    await send(tester);
    expect(draft?.impact, isNull);
  });

  group('invio con onSubmit', () {
    /// Apre la scheda con un invio che si completa a mano.
    Future<void> openWithSubmit(
      WidgetTester tester,
      ReportSubmit onSubmit,
      void Function(ReportDraft?) result,
    ) async {
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () async => result(
                    await showReportObstacleSheet(
                      context,
                      onSubmit: onSubmit,
                    ),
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

    FilledButton sendButton(WidgetTester tester) => tester.widget<FilledButton>(
      find.byWidgetPredicate((w) => w is FilledButton),
    );

    OutlinedButton cancelButton(WidgetTester tester) =>
        tester.widget<OutlinedButton>(
          find.widgetWithText(OutlinedButton, 'Annulla'),
        );

    testWidgets('durante l\'invio i pulsanti sono disattivati e c\'è «Invio…»', (
      tester,
    ) async {
      final pending = Completer<bool>();
      final sent = <ReportDraft>[];
      await openWithSubmit(tester, (draft) {
        sent.add(draft);
        return pending.future;
      }, (_) {});
      await tester.tap(find.text(step));
      await tester.pump();
      expect(sendButton(tester).onPressed, isNotNull);
      await tester.tap(find.text('Invia segnalazione'));
      await tester.pump();

      expect(find.text('Invio…'), findsOneWidget);
      expect(find.text('Invia segnalazione'), findsNothing);
      expect(sendButton(tester).onPressed, isNull);
      expect(cancelButton(tester).onPressed, isNull);
      // Un secondo tocco non manda niente.
      await tester.tap(find.text('Invio…'), warnIfMissed: false);
      await tester.pump();
      expect(sent.map((d) => d.type), [step]);
      pending.complete(true);
      await tester.pumpAndSettle();
    });

    testWidgets('onSubmit true chiude la scheda con la bozza', (tester) async {
      ReportDraft? draft;
      await openWithSubmit(tester, (_) async => true, (d) => draft = d);
      await tester.tap(find.text(potholes));
      await tester.pump();
      await tester.tap(find.text('Invia segnalazione'));
      await tester.pumpAndSettle();
      expect(find.text('Segnala un ostacolo'), findsNothing);
      expect(draft?.type, potholes);
    });

    testWidgets('onSubmit false lascia la scheda aperta e si può riprovare', (
      tester,
    ) async {
      var calls = 0;
      ReportDraft? draft;
      await openWithSubmit(tester, (_) async => ++calls > 1, (d) => draft = d);
      await tester.tap(find.text(step));
      await tester.pump();
      await tester.tap(find.text('Invia segnalazione'));
      await tester.pumpAndSettle();

      expect(find.text('Segnala un ostacolo'), findsOneWidget);
      expect(
        find.textContaining('La segnalazione non è stata inviata'),
        findsOneWidget,
      );
      expect(find.text('Invia segnalazione'), findsOneWidget);
      expect(sendButton(tester).onPressed, isNotNull);
      expect(cancelButton(tester).onPressed, isNotNull);
      expect(selected(tester, blocksLabel), isTrue, reason: 'scelte conservate');

      await tester.tap(find.text('Invia segnalazione'));
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(find.text('Segnala un ostacolo'), findsNothing);
      expect(draft?.type, step);
    });

    testWidgets('un errore in onSubmit conta come invio non riuscito', (
      tester,
    ) async {
      await openWithSubmit(tester, (_) async => throw StateError('x'), (_) {});
      await tester.tap(find.text(step));
      await tester.pump();
      await tester.tap(find.text('Invia segnalazione'));
      await tester.pumpAndSettle();
      expect(find.text('Segnala un ostacolo'), findsOneWidget);
      expect(find.textContaining('non è stata inviata'), findsOneWidget);
    });
  });

  test('initialImpactFor: blocca, rallenta o niente', () {
    expect(initialImpactFor(step), ObstacleImpact.blocks);
    expect(initialImpactFor(potholes), ObstacleImpact.slows);
    expect(initialImpactFor(signage), isNull);
  });

  testWidgets('la scheda dell\'ostacolo mostra la risposta di chi segnala', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final (impact, text) in [
      (ObstacleImpact.blocks, "Secondo chi l'ha segnalato: blocca il passaggio"),
      (
        ObstacleImpact.slows,
        "Secondo chi l'ha segnalato: si passa, ma rallenta",
      ),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ObstacleDetailsSheet(
                obstacle: Obstacle(
                  id: 'o',
                  position: const LatLng(45.54, 10.22),
                  type: potholes,
                  reportedImpact: impact,
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text(text), findsOneWidget);
    }
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ObstacleDetailsSheet(
              obstacle: Obstacle(
                id: 'o',
                position: const LatLng(45.54, 10.22),
                type: potholes,
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.textContaining('Secondo chi'), findsNothing);
  });

  group('scheda dell\'ostacolo: licenza e nota', () {
    Future<void> show(WidgetTester tester, Obstacle obstacle) async {
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ObstacleDetailsSheet(
                obstacle: obstacle,
                loadPhoto: (_) async => null,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Obstacle make({String? file, bool hasPhoto = true, String? note}) =>
        Obstacle(
          id: 'o1',
          position: const LatLng(45.5, 10.2),
          type: step,
          hasPhoto: hasPhoto,
          photoFile: file,
          note: note,
        );

    const licence = 'Licenza CC0: chiunque può riusare questa foto';

    testWidgets(
      'mostra la licenza CC0 per una foto sulla VM e non per una vecchia',
      (tester) async {
        await show(tester, make(file: 'o1.jpg'));
        expect(find.text(licence), findsOneWidget);
        await show(tester, make());
        expect(find.text(licence), findsNothing);
        await show(tester, make(hasPhoto: false));
        expect(find.text(licence), findsNothing);
      },
    );

    testWidgets('mostra la nota di chi ha segnalato', (tester) async {
      await show(tester, make(hasPhoto: false, note: 'Gradino alto 15 cm'));
      expect(
        find.text("Nota di chi l'ha segnalato: Gradino alto 15 cm"),
        findsOneWidget,
      );
      await show(tester, make(hasPhoto: false));
      expect(find.textContaining('Nota di chi'), findsNothing);
    });
  });
}
