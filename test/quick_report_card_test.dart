// Avviso di 30 secondi dopo l'invio rapido e le sue piccole schede.
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/obstacle.dart';
import 'package:freeway/services/quick_report.dart';
import 'package:freeway/widgets/quick_report_card.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';

const type = 'Gradino che rende impossibile il passaggio';

QuickReportSession session({bool photoInDraft = false, bool queued = false}) =>
    QuickReportSession(
      id: 'r1',
      type: type,
      point: const LatLng(45.5, 10.2),
      userId: 'utente',
      photoInDraft: photoInDraft,
      queued: queued,
    );

void main() {
  late List<String> calls;

  Future<void> show(WidgetTester tester, QuickReportSession s) async {
    calls = [];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QuickReportCard(
            session: s,
            onAddPhoto: () => calls.add('foto'),
            onAddImpact: () => calls.add('gravità'),
            onAddNote: () => calls.add('nota'),
            onCancel: () => calls.add('annulla'),
          ),
        ),
      ),
    );
  }

  testWidgets('mostra Aggiungi foto, Aggiungi gravità, Aggiungi nota e Annulla', (
    tester,
  ) async {
    await show(tester, session());
    expect(find.text('Segnalazione inviata'), findsOneWidget);
    expect(find.text(type), findsOneWidget);
    expect(find.text('Aggiungi foto'), findsOneWidget);
    expect(find.text('Aggiungi gravità'), findsOneWidget);
    expect(find.text('Aggiungi nota'), findsOneWidget);
    expect(find.text('Annulla'), findsOneWidget);
    expect(
      find.textContaining('Puoi aggiungere dettagli o annullare. Si chiude tra '),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Aggiungi una foto alla segnalazione'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Annulla la segnalazione appena inviata'),
      findsOneWidget,
    );
    await tester.tap(find.text('Aggiungi foto'));
    await tester.tap(find.text('Aggiungi gravità'));
    await tester.tap(find.text('Aggiungi nota'));
    expect(calls, ['foto', 'gravità', 'nota']);
  });

  testWidgets('con foto nella bozza niente «Aggiungi foto»', (tester) async {
    await show(tester, session(photoInDraft: true));
    expect(find.text('Aggiungi foto'), findsNothing);
    expect(find.text('Foto aggiunta'), findsNothing);
    expect(find.text('Aggiungi gravità'), findsOneWidget);
  });

  testWidgets('in coda «Aggiungi foto» spento con la spiegazione', (
    tester,
  ) async {
    await show(tester, session(queued: true));
    expect(find.text('Salvata sul telefono'), findsOneWidget);
    expect(
      find.text(
        'Segnalazione salvata sul telefono: partirà quando torni online.',
      ),
      findsOneWidget,
    );
    expect(
      find.text('La foto si aggiunge quando torna la rete'),
      findsOneWidget,
    );
    final photo = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Aggiungi foto'),
    );
    expect(photo.onPressed, isNull);
    final note = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Aggiungi nota'),
    );
    expect(note.onPressed, isNotNull);
  });

  testWidgets('Annulla chiama onCancel', (tester) async {
    await show(tester, session());
    await tester.tap(find.text('Annulla'));
    expect(calls, ['annulla']);
  });

  testWidgets('i pulsanti usati diventano «… aggiunta»', (tester) async {
    final s = session()
      ..photoAdded = true
      ..impactAdded = true
      ..noteAdded = true;
    await show(tester, s);
    expect(find.text('Foto aggiunta'), findsOneWidget);
    expect(find.text('Gravità aggiunta'), findsOneWidget);
    expect(find.text('Nota aggiunta'), findsOneWidget);
    expect(find.text('Aggiungi foto'), findsNothing);
    expect(find.text('Aggiungi gravità'), findsNothing);
    expect(find.text('Aggiungi nota'), findsNothing);
    await tester.tap(find.text('Nota aggiunta'));
    expect(calls, isEmpty);
  });

  testWidgets('il titolo è liveRegion, il conto dei secondi no', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, session());
    final title = tester.getSemantics(find.text('Segnalazione inviata'));
    expect(title.flagsCollection.isLiveRegion, isTrue);
    final count = tester.getSemantics(find.textContaining('Si chiude tra'));
    expect(count.flagsCollection.isLiveRegion, isFalse);
    handle.dispose();
  });

  group('schede gravità e nota', () {
    Future<void> openSheet(
      WidgetTester tester,
      Future<Object?> Function(BuildContext) open,
      void Function(Object?) result,
    ) async {
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async => result(await open(context)),
                child: const Text('apri'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('apri'));
      await tester.pumpAndSettle();
    }

    testWidgets('foto: fotocamera o galleria', (tester) async {
      Object? result;
      await openSheet(tester, showPhotoSourceSheet, (r) => result = r);
      await tester.tap(find.text('Scegli dalla galleria'));
      await tester.pumpAndSettle();
      expect(result, ImageSource.gallery);
      await tester.tap(find.text('apri'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();
      expect(result, isNull);
    });

    testWidgets('gravità: propone il valore tipico e Salva lo restituisce', (
      tester,
    ) async {
      Object? result;
      await openSheet(
        tester,
        (c) => showQuickImpactSheet(c, type),
        (r) => result = r,
      );
      expect(find.text('Si passa?'), findsOneWidget);
      expect(find.text('Blocca il passaggio'), findsOneWidget);
      expect(find.text('Si passa, ma rallenta'), findsOneWidget);
      await tester.tap(find.text('Si passa, ma rallenta'));
      await tester.pump();
      await tester.tap(find.text('Salva'));
      await tester.pumpAndSettle();
      expect(result, ObstacleImpact.slows);
    });

    testWidgets('gravità: senza scelta Salva è spento', (tester) async {
      await openSheet(
        tester,
        (c) => showQuickImpactSheet(c, 'Mancanza di segnaletica adeguata'),
        (_) {},
      );
      final save = tester.widget<FilledButton>(find.byType(FilledButton));
      expect(save.onPressed, isNull);
    });

    testWidgets('nota: campo con etichetta, aiuto e 200 caratteri', (
      tester,
    ) async {
      Object? result;
      await openSheet(tester, showQuickNoteSheet, (r) => result = r);
      expect(find.text('Nota'), findsWidgets);
      expect(
        find.text('Non scrivere nomi, numeri di telefono o targhe.'),
        findsOneWidget,
      );
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.maxLength, 200);
      final save = tester.widget<FilledButton>(find.byType(FilledButton));
      expect(save.onPressed, isNull, reason: 'nota vuota');
      await tester.enterText(find.byType(TextField), '  Gradino   alto ');
      await tester.pump();
      await tester.tap(find.text('Salva'));
      await tester.pumpAndSettle();
      expect(result, 'Gradino alto');
    });
  });

  group('lettore di schermo: azione di tocco', () {
    bool hasTap(WidgetTester tester, String label) => tester
        .getSemantics(find.bySemanticsLabel(label))
        .getSemanticsData()
        .hasAction(SemanticsAction.tap);

    testWidgets(
      'le tre «Aggiungi…» e «Annulla» si toccano e chiamano le azioni',
      (tester) async {
        final handle = tester.ensureSemantics();
        await show(tester, session());
        for (final label in [
          'Aggiungi una foto alla segnalazione',
          'Aggiungi la gravità alla segnalazione',
          'Aggiungi una nota alla segnalazione',
          'Annulla la segnalazione appena inviata',
        ]) {
          expect(hasTap(tester, label), isTrue, reason: label);
          tester.semantics.tap(find.semantics.byLabel(label));
        }
        expect(calls, ['foto', 'gravità', 'nota', 'annulla']);
        handle.dispose();
      },
    );

    testWidgets('«Annulla» spento: nessuna azione di tocco', (tester) async {
      final handle = tester.ensureSemantics();
      final s = session()..markCancelled();
      await show(tester, s);
      expect(hasTap(tester, 'Annulla la segnalazione appena inviata'), isFalse);
      handle.dispose();
    });

    testWidgets('con un\'operazione in corso tutte le azioni sono spente', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final s = session()..busy = true;
      await show(tester, s);
      expect(hasTap(tester, 'Aggiungi una foto alla segnalazione'), isFalse);
      expect(hasTap(tester, 'Aggiungi la gravità alla segnalazione'), isFalse);
      expect(hasTap(tester, 'Aggiungi una nota alla segnalazione'), isFalse);
      handle.dispose();
    });

    testWidgets('«Annulla» spento si dichiara anche non attivo', (tester) async {
      final handle = tester.ensureSemantics();
      final s = session()..markCancelled();
      await show(tester, s);
      final data = tester
          .getSemantics(
            find.bySemanticsLabel('Annulla la segnalazione appena inviata'),
          )
          .getSemanticsData();
      expect(data.hasFlag(SemanticsFlag.hasEnabledState), isTrue);
      expect(data.hasFlag(SemanticsFlag.isEnabled), isFalse);
      handle.dispose();
    });

    testWidgets('«Annulla» attivo si dichiara attivo', (tester) async {
      final handle = tester.ensureSemantics();
      await show(tester, session());
      final data = tester
          .getSemantics(
            find.bySemanticsLabel('Annulla la segnalazione appena inviata'),
          )
          .getSemanticsData();
      expect(data.hasFlag(SemanticsFlag.isEnabled), isTrue);
      handle.dispose();
    });

    testWidgets('in coda «Aggiungi foto» non ha azione di tocco', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await show(tester, session(queued: true));
      expect(hasTap(tester, 'Aggiungi una foto alla segnalazione'), isFalse);
      expect(hasTap(tester, 'Aggiungi la gravità alla segnalazione'), isTrue);
      handle.dispose();
    });
  });
}
