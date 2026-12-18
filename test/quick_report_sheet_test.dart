// Scheda rapida di segnalazione: tipo, poi mappa piccola con Conferma.
// Nessun dato reale: solo punti e foto di prova.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/services/quick_report_types.dart';
import 'package:freeway/widgets/obstacle_sheets.dart';
import 'package:freeway/widgets/quick_report_sheet.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';

const start = LatLng(45.5, 10.2);

/// PNG 1x1 valido (dati di prova).
final pixel = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0xF0,
  0x1F, 0x00, 0x05, 0x00, 0x01, 0xFF, 0x89, 0x99, 0x3D, 0x1D, 0x00, 0x00,
  0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

final types = quickReportTypes(const [], start);
final first = types.first;

class Sent {
  Sent(this.draft, this.point);
  final ReportDraft draft;
  final LatLng point;
}

void main() {
  late List<Sent> sent;
  late List<ImageSource> picked;
  late int fullDetails;

  /// Apre la scheda; [onSubmit] di norma risponde subito `true`.
  Future<void> open(
    WidgetTester tester, {
    Future<bool> Function(ReportDraft, LatLng)? onSubmit,
    bool showPanArrows = false,
    Future<bool> Function(BuildContext)? checklist,
    bool reduceMotion = false,
  }) async {
    sent = [];
    picked = [];
    fullDetails = 0;
    tester.view.physicalSize = const Size(800, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: reduceMotion),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showQuickReportSheet(
                  context,
                  types: types,
                  point: start,
                  showPanArrows: showPanArrows,
                  checklist: checklist ?? (_) async => true,
                  pickPhoto: (source) async {
                    picked.add(source);
                    return pixel;
                  },
                  onSubmit: (draft, point) async {
                    sent.add(Sent(draft, point));
                    return onSubmit == null ? true : onSubmit(draft, point);
                  },
                  onFullDetails: () => fullDetails++,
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

  Finder tile(String type) =>
      find.bySemanticsLabel('$type. Tocca per segnalare qui.');

  testWidgets('6 riquadri con etichetta per lettore di schermo e «Altro»', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('Segnala un ostacolo'), findsOneWidget);
    for (final type in types) {
      expect(tile(type), findsOneWidget, reason: type);
      expect(find.text(type), findsOneWidget);
    }
    expect(types, hasLength(6));
    expect(find.bySemanticsLabel('Altri tipi di ostacolo'), findsOneWidget);
    expect(find.text('Altro'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Tipi più segnalati in questa zona'),
      findsOneWidget,
    );
    expect(find.text('Inizia con una foto'), findsOneWidget);
    expect(find.text('Tutti i dettagli'), findsOneWidget);
    // Riquadri alti almeno 96 dp.
    final height = tester.getSize(find.byKey(const ValueKey('tipo-0'))).height;
    expect(height, greaterThanOrEqualTo(96));
  });

  testWidgets('tocco su un tipo → mappa con «Conferma»', (tester) async {
    await open(tester);
    await tester.tap(find.text(first));
    await tester.pumpAndSettle();
    expect(find.text('Controlla il punto'), findsOneWidget);
    expect(find.text('Conferma'), findsOneWidget);
    expect(
      find.text('Trascina la mappa per spostare il punto.'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Conferma il punto e invia la segnalazione'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(
        'Mappa del punto da segnalare. Trascina la mappa o usa le frecce per '
        'correggerlo, poi tocca Conferma.',
      ),
      findsOneWidget,
    );
    expect(sent, isEmpty, reason: 'si invia solo con Conferma');
  });

  testWidgets('Conferma subito: onSubmit riceve tipo e punto iniziale', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text(first));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Conferma'));
    await tester.pumpAndSettle();
    expect(sent, hasLength(1));
    expect(sent.single.draft.type, first);
    expect(sent.single.draft.photo, isNull);
    expect(sent.single.point.latitude, closeTo(start.latitude, 1e-6));
    expect(sent.single.point.longitude, closeTo(start.longitude, 1e-6));
    // Fatto: la scheda si chiude.
    expect(find.text('Controlla il punto'), findsNothing);
  });

  testWidgets('trascinare la mappa cambia il punto inviato', (tester) async {
    await open(tester);
    await tester.tap(find.text(first));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const ValueKey('mappa-punto')),
      const Offset(0, 60),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Conferma'));
    await tester.pumpAndSettle();
    // Trascinando verso il basso la mappa scende: il centro va a nord.
    expect(sent.single.point.latitude, greaterThan(start.latitude));
  });

  testWidgets('con showPanArrows le frecce spostano il punto', (tester) async {
    await open(tester, showPanArrows: true);
    await tester.tap(find.text(first));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Sposta a nord'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Conferma'));
    await tester.pumpAndSettle();
    expect(sent.single.point.latitude, greaterThan(start.latitude));
  });

  testWidgets('senza showPanArrows le frecce non ci sono', (tester) async {
    await open(tester);
    await tester.tap(find.text(first));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Sposta a nord'), findsNothing);
  });

  testWidgets('«Altro» mostra gli altri tipi e si arriva alla stessa mappa', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('Altro'));
    await tester.pumpAndSettle();
    final others = otherReportTypes(types);
    expect(others, hasLength(8));
    expect(find.text('Altri tipi'), findsOneWidget);
    await tester.tap(find.text(others.first));
    await tester.pumpAndSettle();
    expect(find.text('Controlla il punto'), findsOneWidget);
    await tester.tap(find.text('Conferma'));
    await tester.pumpAndSettle();
    expect(sent.single.draft.type, others.first);
  });

  testWidgets('«Indietro» dalla mappa torna ai tipi', (tester) async {
    await open(tester);
    await tester.tap(find.text(first));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Indietro'));
    await tester.pumpAndSettle();
    expect(find.text('Segnala un ostacolo'), findsOneWidget);
    expect(sent, isEmpty);
  });

  testWidgets('«Tutti i dettagli» chiama onFullDetails', (tester) async {
    await open(tester);
    await tester.tap(find.text('Tutti i dettagli'));
    await tester.pumpAndSettle();
    expect(fullDetails, 1);
    expect(find.text('Segnala un ostacolo'), findsNothing);
    expect(sent, isEmpty);
  });

  testWidgets('«Inizia con una foto»: gate false → selettore non chiamato', (
    tester,
  ) async {
    await open(tester, checklist: (_) async => false);
    await tester.tap(find.text('Inizia con una foto'));
    await tester.pumpAndSettle();
    expect(picked, isEmpty);
    expect(find.text('Segnala un ostacolo'), findsOneWidget);
  });

  testWidgets('«Inizia con una foto»: gate true → foto nella bozza', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('Inizia con una foto'));
    await tester.pumpAndSettle();
    expect(picked, [ImageSource.camera]);
    expect(find.text('Che ostacolo è?'), findsOneWidget);
    expect(find.bySemanticsLabel("Foto dell'ostacolo"), findsOneWidget);
    expect(find.text('Inizia con una foto'), findsNothing);
    await tester.tap(find.text(first));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Conferma'));
    await tester.pumpAndSettle();
    expect(sent.single.draft.photo, pixel);
  });

  testWidgets('«Togli la foto» la toglie dalla bozza', (tester) async {
    await open(tester);
    await tester.tap(find.text('Inizia con una foto'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Togli la foto'));
    await tester.pumpAndSettle();
    expect(find.text('Inizia con una foto'), findsOneWidget);
    await tester.tap(find.text(first));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Conferma'));
    await tester.pumpAndSettle();
    expect(sent.single.draft.photo, isNull);
  });

  testWidgets('onSubmit false: resta aperta con il messaggio di riprovare', (
    tester,
  ) async {
    await open(tester, onSubmit: (_, _) async => false);
    await tester.tap(find.text(first));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Conferma'));
    await tester.pumpAndSettle();
    expect(find.text('Controlla il punto'), findsOneWidget);
    expect(
      find.text('La segnalazione non è stata inviata. Riprova oppure annulla.'),
      findsOneWidget,
    );
    expect(find.text('Conferma'), findsOneWidget);
  });

  testWidgets('durante l\'invio «Invio…» e pulsanti spenti', (tester) async {
    final pending = Completer<bool>();
    await open(tester, onSubmit: (_, _) => pending.future);
    await tester.tap(find.text(first));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Conferma'));
    await tester.pump();
    expect(find.text('Invio…'), findsOneWidget);
    final confirm = tester.widget<FilledButton>(find.byType(FilledButton));
    expect(confirm.onPressed, isNull);
    final back = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Indietro'),
    );
    expect(back.onPressed, isNull);
    pending.complete(true);
    await tester.pumpAndSettle();
    expect(find.text('Invio…'), findsNothing);
  });

  testWidgets('con «Riduci movimento» nessuna animazione', (tester) async {
    await open(tester, reduceMotion: true);
    await tester.tap(find.text(first));
    await tester.pump();
    expect(find.text('Controlla il punto'), findsOneWidget);
    expect(find.text('Inizia con una foto'), findsNothing);
  });

  group('lettore di schermo: ogni riquadro ha l\'azione di tocco', () {
    bool hasTap(WidgetTester tester, Finder finder) => tester
        .getSemantics(finder)
        .getSemanticsData()
        .hasAction(SemanticsAction.tap);

    testWidgets('riquadri dei tipi e «Altro»', (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      expect(hasTap(tester, tile(first)), isTrue);
      expect(
        hasTap(tester, find.bySemanticsLabel('Altri tipi di ostacolo')),
        isTrue,
      );
      handle.dispose();
    });

    testWidgets('l\'azione di tocco sui tipi porta alla mappa', (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      tester.semantics.tap(
        find.semantics.byLabel('$first. Tocca per segnalare qui.'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Conferma'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('«Conferma»: tocco attivo, poi spento durante l\'invio', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final gate = Completer<bool>();
      await open(tester, onSubmit: (_, _) => gate.future);
      await tester.tap(tile(first));
      await tester.pumpAndSettle();
      const ready = 'Conferma il punto e invia la segnalazione';
      expect(
        tester.getSemantics(find.bySemanticsLabel(ready)),
        matchesSemantics(
          label: ready,
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
          hasTapAction: true,
          isLiveRegion: true,
        ),
      );
      await tester.tap(find.text('Conferma'));
      await tester.pump();
      expect(
        tester.getSemantics(find.bySemanticsLabel('Invio in corso')),
        matchesSemantics(
          label: 'Invio in corso',
          isButton: true,
          hasEnabledState: true,
          isEnabled: false,
          hasTapAction: false,
          isLiveRegion: true,
        ),
      );
      gate.complete(true);
      await tester.pumpAndSettle();
      handle.dispose();
    });
  });
}
