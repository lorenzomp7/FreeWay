import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/place_accessibility.dart';
import 'package:freeway/services/place_answer_service.dart';
import 'package:freeway/services/place_questions.dart';
import 'package:freeway/widgets/place_questions_sheet.dart';
import 'package:freeway/widgets/place_sheet.dart';
import 'package:latlong2/latlong.dart';

/// Prove di QA indipendenti: schermi stretti, testo grande, dati sporchi.
void main() {
  Widget narrow(Widget child, {double scale = 1}) => MaterialApp(
    builder: (context, c) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(scale)),
      child: c!,
    ),
    home: Scaffold(body: child),
  );

  for (final (w, h, scale) in [
    (320.0, 480.0, 1.0),
    (320.0, 480.0, 2.0),
    (360.0, 360.0, 1.3),
  ]) {
    testWidgets('scheda luogo con proposta senza overflow a ${w}x$h x$scale', (
      tester,
    ) async {
      tester.view.physicalSize = Size(w, h);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final summary = PlaceAnswersSummary.of([
        {
          'parcheggio': 'no',
          'ingresso_gradini': 'no',
          'bagno': 'no',
          'rumore': 'si',
        },
        {'tavoli': 'si'},
      ]);
      await tester.pumpWidget(
        narrow(
          SingleChildScrollView(
            child: PlaceSheet(
              title: 'Ristorante con un nome molto lungo per vedere a capo',
              subtitle: 'Via lunghissima 123, Brescia',
              distanceText: '1,2 km',
              nearbyObstacles: 2,
              accessibility: const PlaceAccessibility(wheelchair: 'limited'),
              userSummary: summary,
              onAnswerQuestions: () {},
              onDirections: () {},
              onStart: () {},
              onShare: () {},
              onClose: () {},
            ),
          ),
          scale: scale,
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Rispondi a qualche domanda'), findsOneWidget);
    });
  }

  // Il font dei test (Ahem) è molto più largo di quello vero: qui si prova
  // solo l'altezza, con una larghezza abbondante.
  for (final (h, scale) in [(360.0, 1.0), (300.0, 2.0)]) {
    testWidgets('modulo domande: scorre e il pulsante resta visibile a h=$h', (
      tester,
    ) async {
      tester.view.physicalSize = Size(1200, h);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final kind in ['transit', 'health', 'food', 'shop', 'poi']) {
        await tester.pumpWidget(
          narrow(
            PlaceQuestionsForm(kind: kind, onSave: (_) {}, onCancel: () {}),
            scale: scale,
          ),
        );
        expect(tester.takeException(), isNull, reason: kind);
        expect(
          tester.getRect(find.text('Salva le risposte')).bottom,
          lessThanOrEqualTo(h),
          reason: kind,
        );
      }
    });
  }

  test('una risposta per utente: più documenti = più utenti, mai doppi', () {
    // Lo stesso utente non può comparire due volte (id = luogo_utente): la
    // sintesi conta un utente per documento.
    final s = PlaceAnswersSummary.of([
      {'bagno': 'si'},
      {'bagno': 'si'},
      {'bagno': 'no', 'porta_80': 'si'},
    ]);
    expect(s.users, 3);
  });

  test('documenti senza risposte valide non contano come utenti', () {
    final s = PlaceAnswersSummary.of([
      {'wifi': 'si'},
      {'bagno': 'forse'},
      {},
    ]);
    expect(s.users, 0);
    expect(s.color, SummaryColor.grigio);
  });

  test('risposte salvate di un altro tipo di luogo non rompono la sintesi', () {
    // Un utente ha risposto «binari» (transit) su un luogo food: si conta.
    final s = PlaceAnswersSummary.of([
      {'binari': 'no', 'bagno': 'si'},
    ]);
    expect(s.color, SummaryColor.giallo);
  });

  test('parseAnswers: dati di una versione precedente o sporchi', () {
    expect(PlaceAnswerService.parseAnswers(null), isNull);
    expect(PlaceAnswerService.parseAnswers('si'), isNull);
    expect(PlaceAnswerService.parseAnswers(['bagno']), isNull);
    expect(PlaceAnswerService.parseAnswers({}), isEmpty);
    expect(PlaceAnswerService.parseAnswers({'bagno': 1, 'porta_80': 'si'}), {
      'porta_80': 'si',
    });
  });

  test('placeIdOf: tipi OSM non ammessi e id non numerico', () {
    expect(
      PlaceAnswerService.placeIdOf({'osm_type': 'node', 'osm_id': 1}),
      isNull,
    );
    expect(
      PlaceAnswerService.placeIdOf({'osm_type': 'N', 'osm_id': '12'}),
      isNull,
    );
    expect(
      PlaceAnswerService.placeIdOf({'osm_type': 'W', 'osm_id': 12.0}),
      'W12',
    );
  });

  test('payload: con tutte le risposte «Non so» non si salva nulla', () {
    expect(
      PlaceAnswerService.payload(
        placeId: 'N1',
        kind: 'food',
        position: const LatLng(45, 10),
        userId: 'u',
        answers: const {},
      ),
      isNull,
    );
  });

  testWidgets('il modulo ignora risposte di domande di un altro tipo', (
    tester,
  ) async {
    Map<String, String>? saved;
    await tester.pumpWidget(
      narrow(
        PlaceQuestionsForm(
          kind: 'food',
          initial: const {'binari': 'si'}, // domanda di «transit»
          onSave: (a) => saved = a,
          onCancel: () {},
        ),
      ),
    );
    // Solo risposte di un altro tipo: non si può salvare.
    final button = tester.widget<FilledButton>(find.byType(FilledButton));
    expect(button.onPressed, isNull);
    expect(saved, isNull);
  });
}
