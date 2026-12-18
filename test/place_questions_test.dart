import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/services/place_questions.dart';
import 'package:freeway/widgets/place_questions_sheet.dart';
import 'package:freeway/widgets/place_sheet.dart';
import 'package:freeway/models/place_accessibility.dart';

typedef S = PartStatus;

Map<PlacePart, PartStatus> parts(List<PartStatus> s) => {
  for (var i = 0; i < PlacePart.values.length; i++)
    PlacePart.values[i]: i < s.length ? s[i] : PartStatus.none,
};

void main() {
  group('Domande per tipo di luogo', () {
    test('ogni tipo di luogo ha da 3 a 5 domande', () {
      for (final k in ['transit', 'health', 'food', 'shop', 'poi', 'address']) {
        final n = questionsFor(k).length;
        expect(n, inInclusiveRange(3, 5), reason: k);
      }
      expect(questionsFor('city'), isEmpty);
      expect(questionsFor('street'), isEmpty);
    });

    test('le domande del Piano ci sono', () {
      final ids = questionsFor('poi').map((q) => q.id);
      expect(
        ids,
        containsAll(['ingresso_gradini', 'porta_80', 'bagno', 'parcheggio']),
      );
      expect(questionsFor('address').map((q) => q.id), ids);
    });

    test('ogni domanda ha una delle 5 parti e un id unico', () {
      final ids = placeQuestions.map((q) => q.id).toList();
      expect(ids.toSet().length, ids.length);
      expect(PlacePart.values.map((p) => p.label), [
        'Esterno',
        'Ingresso',
        'Interni',
        'Sensoriale',
        'Bagno',
      ]);
    });
  });

  group('Colore della sintesi', () {
    test('5 parti ok -> verde', () {
      expect(colorFor(parts(List.filled(5, S.ok))), SummaryColor.verde);
    });
    test('3 ok e 2 con problemi -> giallo', () {
      expect(
        colorFor(parts([S.ok, S.ok, S.ok, S.problem, S.problem])),
        SummaryColor.giallo,
      );
    });
    test('1 ok e 3 con problemi -> rosso', () {
      expect(
        colorFor(parts([S.ok, S.problem, S.problem, S.problem])),
        SummaryColor.rosso,
      );
    });
    test('nessuna risposta -> grigio', () {
      expect(colorFor(parts([])), SummaryColor.grigio);
      final s = PlaceAnswersSummary.of(const []);
      expect(s.users, 0);
      expect(s.color, SummaryColor.grigio);
      expect(s.label, 'Nessuna risposta degli utenti su questo luogo');
    });
    test('casi limite', () {
      expect(
        colorFor(parts([S.ok, S.ok, S.problem, S.problem])),
        SummaryColor.giallo,
      );
      expect(colorFor(parts([S.none, S.problem])), SummaryColor.rosso);
      expect(colorFor(parts([S.ok])), SummaryColor.verde);
    });
    test('una sola risposta basta', () {
      final s = PlaceAnswersSummary.of([
        {'bagno': 'si'},
      ]);
      expect(s.color, SummaryColor.verde);
      expect(s.users, 1);
      expect(s.label, 'Proposta: accessibile · secondo 1 utente');
    });
    test('parti senza risposta escluse', () {
      expect(
        PlaceAnswersSummary.of([
          {'bagno': 'si'},
        ]).parts[PlacePart.esterno],
        PartStatus.none,
      );
    });
    test('più utenti: maggioranza per domanda, parità = problema', () {
      final tie = PlaceAnswersSummary.of([
        {'bagno': 'si'},
        {'bagno': 'no'},
      ]);
      expect(tie.users, 2);
      expect(tie.parts[PlacePart.bagno], PartStatus.problem);
      expect(tie.color, SummaryColor.rosso);
      final win = PlaceAnswersSummary.of([
        {'bagno': 'si'},
        {'bagno': 'si'},
        {'bagno': 'no'},
      ]);
      expect(win.color, SummaryColor.verde);
    });
    test('una parte con un sì e un no su domande diverse è un problema', () {
      final s = PlaceAnswersSummary.of([
        {'ingresso_gradini': 'si', 'porta_80': 'no'},
      ]);
      expect(s.parts[PlacePart.ingresso], PartStatus.problem);
      expect(s.color, SummaryColor.rosso);
      expect(s.problems, [PlacePart.ingresso]);
    });
    test('la sintesi dice secondo N utenti e i problemi in ordine', () {
      final s = PlaceAnswersSummary.of([
        {'bagno': 'no', 'parcheggio': 'si', 'porta_80': 'si'},
        {'ingresso_gradini': 'no', 'rumore': 'si'},
        {'interni_gradini': 'si'},
        {'bagno': 'no'},
      ]);
      expect(s.color, SummaryColor.giallo);
      expect(
        s.label,
        'Proposta: in parte accessibile · secondo 4 utenti · '
        'problemi: ingresso, bagno',
      );
    });
    test('risposte sconosciute ignorate', () {
      final s = PlaceAnswersSummary.of([
        {'wifi': 'si', 'bagno': 'forse'},
      ]);
      expect(s.color, SummaryColor.grigio);
      expect(s.users, 0);
    });
    test('il colore cambia in modo prevedibile', () {
      final all = <Map<String, String>>[];
      SummaryColor now() => PlaceAnswersSummary.of(all).color;
      expect(now(), SummaryColor.grigio);
      all.add({'bagno': 'si'});
      expect(now(), SummaryColor.verde);
      all.add({'ingresso_gradini': 'no'});
      expect(now(), SummaryColor.giallo);
      all.add({'parcheggio': 'no'});
      expect(now(), SummaryColor.rosso);
    });
    test('rosso: etichetta non accessibile', () {
      final s = PlaceAnswersSummary.of([
        {'parcheggio': 'no', 'ingresso_gradini': 'no', 'bagno': 'no'},
      ]);
      expect(
        s.label,
        'Proposta: non accessibile · secondo 1 utente · '
        'problemi: esterno, ingresso, bagno',
      );
    });
  });

  test('gli id delle domande coincidono con firestore.rules', () {
    final rules = File('firestore.rules').readAsStringSync();
    final match = RegExp(
      r'function questionIds\(\) \{\s*return \[([^\]]*)\]',
    ).firstMatch(rules);
    expect(match, isNotNull);
    final ids = RegExp(
      r"'([a-z_0-9]+)'",
    ).allMatches(match!.group(1)!).map((m) => m.group(1)).toSet();
    expect(ids, placeQuestions.map((q) => q.id).toSet());
    expect(rules, contains("'gradino_basso'"));
  });

  group('Scheda e modulo', () {
    Widget sheet({PlaceAnswersSummary? summary}) => MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: PlaceSheet(
            title: 'Biblioteca',
            subtitle: 'Brescia',
            distanceText: null,
            nearbyObstacles: 0,
            accessibility: const PlaceAccessibility(wheelchair: 'limited'),
            userSummary: summary,
            onDirections: () {},
            onStart: () {},
            onShare: () {},
            onClose: () {},
          ),
        ),
      ),
    );

    testWidgets('la proposta degli utenti è separata dai dati OSM', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        sheet(
          summary: PlaceAnswersSummary.of([
            for (var i = 0; i < 4; i++) {'bagno': 'si'},
          ]),
        ),
      );
      expect(
        find.text('Parzialmente accessibile in sedia a rotelle'),
        findsOneWidget,
      );
      expect(
        find.text('Proposta: accessibile · secondo 4 utenti'),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(RegExp('Accessibilità, dati OpenStreetMap')),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(RegExp('Proposta degli utenti')),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('il pulsante del modulo compare solo se richiesto', (
      tester,
    ) async {
      await tester.pumpWidget(sheet());
      expect(find.text('Rispondi a qualche domanda'), findsNothing);
    });

    Widget form({
      Map<String, String> initial = const {},
      void Function(Map<String, String>)? onSave,
    }) => MaterialApp(
      home: Scaffold(
        body: PlaceQuestionsForm(
          kind: 'food',
          initial: initial,
          onSave: onSave ?? (_) {},
          onCancel: () {},
        ),
      ),
    );

    testWidgets('il modulo salva anche una sola risposta', (tester) async {
      Map<String, String>? saved;
      await tester.pumpWidget(form(onSave: (a) => saved = a));
      expect(find.text("Com'è questo luogo?"), findsOneWidget);
      for (final q in questionsFor('food')) {
        expect(find.text(q.text), findsOneWidget);
      }
      FilledButton button() => tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Salva le risposte'),
      );
      expect(button().onPressed, isNull);
      final bagno = find.descendant(
        of: find.byKey(const ValueKey('domanda_bagno')),
        matching: find.text('Sì'),
      );
      await tester.ensureVisible(bagno);
      await tester.tap(bagno);
      await tester.pump();
      expect(button().onPressed, isNotNull);
      button().onPressed!();
      expect(saved, {'bagno': 'si'});
    });

    testWidgets('il modulo precompila le risposte salvate', (tester) async {
      Map<String, String>? saved;
      await tester.pumpWidget(
        form(
          initial: {'bagno': 'no', 'rumore': 'si'},
          onSave: (a) => saved = a,
        ),
      );
      final btn = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Salva le risposte'),
      );
      expect(btn.onPressed, isNotNull);
      btn.onPressed!();
      expect(saved, {'bagno': 'no', 'rumore': 'si'});
    });
  });
}
