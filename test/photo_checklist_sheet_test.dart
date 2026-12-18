// Scheda «Prima di caricare una foto»: le tre caselle, Continua, il ricordo
// sul dispositivo e il richiamo dalla scheda di segnalazione.
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/services/photo_checklist.dart';
import 'package:freeway/widgets/obstacle_sheets.dart';
import 'package:freeway/widgets/photo_checklist_sheet.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// PNG 1x1 valido (solo dati di prova).
final pixel = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0xF0,
  0x1F, 0x00, 0x05, 0x00, 0x01, 0xFF, 0x89, 0x99, 0x3D, 0x1D, 0x00, 0x00,
  0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

const type = 'Gradino che rende impossibile il passaggio';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PhotoChecklistPrefs.resetSession();
  });

  void bigScreen(WidgetTester tester) {
    tester.view.physicalSize = const Size(800, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  /// Apre la lista di controllo come «gate»; [result] riceve l'esito.
  Future<void> openGate(
    WidgetTester tester,
    void Function(bool) result,
  ) async {
    bigScreen(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => result(await photoChecklistGate(context)),
              child: const Text('apri'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();
  }

  FilledButton continueButton(WidgetTester tester) =>
      tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Continua'));

  testWidgets('Continua spento finché mancano spunte', (tester) async {
    await openGate(tester, (_) {});
    expect(find.text('Prima di caricare una foto'), findsOneWidget);
    expect(continueButton(tester).onPressed, isNull);
    final boxes = find.byType(CheckboxListTile);
    await tester.tap(boxes.at(0));
    await tester.tap(boxes.at(1));
    await tester.pump();
    expect(continueButton(tester).onPressed, isNull);
    await tester.tap(boxes.at(2));
    await tester.pump();
    expect(continueButton(tester).onPressed, isNotNull);
  });

  testWidgets('le caselle hanno le etichette', (tester) async {
    await openGate(tester, (_) {});
    for (final check in PhotoCheck.values) {
      expect(find.text(check.label), findsOneWidget);
      expect(find.bySemanticsLabel(check.label), findsWidgets);
    }
    expect(find.bySemanticsLabel('Tre conferme per la foto'), findsOneWidget);
    expect(
      find.text('La scelta si ricorda su questo dispositivo.'),
      findsOneWidget,
    );
  });

  testWidgets('Continua salva la scelta e il gate dà true', (tester) async {
    bool? result;
    await openGate(tester, (value) => result = value);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byType(CheckboxListTile).at(i));
    }
    await tester.pump();
    await tester.tap(find.text('Continua'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
    expect(await PhotoChecklistPrefs().accepted(), isTrue);
  });

  testWidgets('Annulla: il gate dà false e niente si salva', (tester) async {
    bool? result;
    await openGate(tester, (value) => result = value);
    await tester.tap(find.text('Annulla'));
    await tester.pumpAndSettle();
    expect(result, isFalse);
    expect(await PhotoChecklistPrefs().accepted(), isFalse);
  });

  testWidgets('già accettata: il gate dà true senza mostrare la scheda', (
    tester,
  ) async {
    await PhotoChecklistPrefs().setAccepted(true);
    bool? result;
    await openGate(tester, (value) => result = value);
    expect(result, isTrue);
    expect(find.text('Prima di caricare una foto'), findsNothing);
  });

  group('nella scheda di segnalazione completa', () {
    Future<List<ImageSource>> openReport(WidgetTester tester) async {
      bigScreen(tester);
      final sources = <ImageSource>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showReportObstacleSheet(
                  context,
                  pickPhoto: (source) async {
                    sources.add(source);
                    return pixel;
                  },
                ),
                child: const Text('apri'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('apri'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(type));
      await tester.pump();
      return sources;
    }

    Future<void> acceptAll(WidgetTester tester) async {
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.byType(CheckboxListTile).at(i));
      }
      await tester.pump();
      await tester.tap(find.text('Continua'));
      await tester.pumpAndSettle();
    }

    testWidgets('la prima foto passa dalla lista, la seconda no', (
      tester,
    ) async {
      final sources = await openReport(tester);
      await tester.tap(find.text('Scatta una foto'));
      await tester.pumpAndSettle();
      expect(find.text('Prima di caricare una foto'), findsOneWidget);
      expect(sources, isEmpty, reason: 'prima le conferme');
      await acceptAll(tester);
      expect(sources, [ImageSource.camera]);

      await tester.tap(find.byTooltip('Togli la foto'));
      await tester.pump();
      await tester.tap(find.text('Scegli dalla galleria'));
      await tester.pumpAndSettle();
      expect(find.text('Prima di caricare una foto'), findsNothing);
      expect(sources, [ImageSource.camera, ImageSource.gallery]);
    });

    testWidgets('senza le conferme la foto non entra', (tester) async {
      final sources = await openReport(tester);
      await tester.tap(find.text('Scatta una foto'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Annulla').last);
      await tester.pumpAndSettle();
      expect(sources, isEmpty);
      expect(find.bySemanticsLabel("Foto dell'ostacolo"), findsNothing);
    });

    testWidgets('richiamata e tolta una spunta: la volta dopo si richiede', (
      tester,
    ) async {
      await PhotoChecklistPrefs().setAccepted(true);
      final sources = await openReport(tester);
      await tester.tap(find.text('Lista di controllo della foto'));
      await tester.pumpAndSettle();
      // Accettata: le tre spunte sono già messe.
      expect(
        tester
            .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
            .every((c) => c.value == true),
        isTrue,
      );
      await tester.tap(find.byType(CheckboxListTile).at(2));
      await tester.pump();
      await tester.tap(find.text('Salva'));
      await tester.pumpAndSettle();
      expect(await PhotoChecklistPrefs().accepted(), isFalse);

      await tester.tap(find.text('Scatta una foto'));
      await tester.pumpAndSettle();
      expect(find.text('Prima di caricare una foto'), findsOneWidget);
      expect(sources, isEmpty);
    });

    testWidgets('richiamata con tutte le spunte: resta accettata', (
      tester,
    ) async {
      await PhotoChecklistPrefs().setAccepted(true);
      await openReport(tester);
      await tester.tap(find.text('Lista di controllo della foto'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Salva'));
      await tester.pumpAndSettle();
      expect(await PhotoChecklistPrefs().accepted(), isTrue);
    });
  });
}
