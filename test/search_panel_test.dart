import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/mobility_profile.dart';
import 'package:freeway/models/travel_mode.dart';
import 'package:freeway/widgets/search_panel.dart';

const loggia = {
  'name': 'Piazza della Loggia',
  'lat': 45.5398,
  'lon': 10.2195,
  'address': {'city': 'Brescia', 'state': 'Lombardia'},
};

/// Pannello con valori predefiniti e callback che registrano le azioni.
class Harness {
  final start = TextEditingController();
  final end = TextEditingController();
  final startFocus = FocusNode();
  final endFocus = FocusNode();
  final actions = <String>[];

  Widget build({
    SearchPhase phase = SearchPhase.search,
    List<SearchItem> endItems = const [],
    List<Map<String, dynamic>> recents = const [],
    String? noResultsForEnd,
    bool hasEndPoint = false,
    TravelMode mode = TravelMode.wheelchair,
    MobilitySelection? mobility,
    ValueChanged<List<MobilityProfile>>? onMobilityChanged,
    bool canCalculate = false,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: panel(
          phase: phase,
          endItems: endItems,
          recents: recents,
          noResultsForEnd: noResultsForEnd,
          hasEndPoint: hasEndPoint,
          mode: mode,
          mobility: mobility,
          onMobilityChanged: onMobilityChanged,
          canCalculate: canCalculate,
        ),
      ),
    );
  }

  Widget panel({
    SearchPhase phase = SearchPhase.search,
    List<SearchItem> endItems = const [],
    List<Map<String, dynamic>> recents = const [],
    String? noResultsForEnd,
    bool hasEndPoint = false,
    TravelMode mode = TravelMode.wheelchair,
    MobilitySelection? mobility,
    ValueChanged<List<MobilityProfile>>? onMobilityChanged,
    bool canCalculate = false,
  }) {
    return SearchPanel(
      stage: phase,
      startController: start,
      endController: end,
      startFocus: startFocus,
      endFocus: endFocus,
      startItems: const [],
      endItems: endItems,
      recentPlaces: recents,
      noResultsForStart: null,
      noResultsForEnd: noResultsForEnd,
      userLocation: null,
      isLocatingStart: false,
      isLocatingEnd: false,
      isCalculating: false,
      canCalculate: canCalculate,
      mobility: mobility,
      onMobilityChanged: onMobilityChanged,
      hasStartPoint: false,
      hasEndPoint: hasEndPoint,
      travelMode: mode,
      onStartChanged: (_) {},
      onEndChanged: (_) {},
      onSubmitted: (isStart) => actions.add('submit $isStart'),
      onSelectSuggestion: (place, isStart) =>
          actions.add('select ${place['name']} $isStart'),
      onRemoveRecent: (place) => actions.add('remove ${place['name']}'),
      onUseMyLocation: ({required isStart}) =>
          actions.add('my location $isStart'),
      onChooseOnMap: ({required isStart}) => actions.add('map $isStart'),
      onPaste: ({required isStart}) => actions.add('paste $isStart'),
      onClear: ({required isStart}) => actions.add('clear $isStart'),
      onSwap: () => actions.add('swap'),
      onCalculate: () => actions.add('calculate'),
      onTravelModeChanged: (mode) => actions.add('mode ${mode.name}'),
      onOpenDirections: () => actions.add('directions'),
      onCloseDirections: () => actions.add('close directions'),
      onClosePlace: () => actions.add('close place'),
    );
  }
}

void main() {
  testWidgets('toccando la casella vuota compaiono le ricerche recenti', (
    tester,
  ) async {
    final h = Harness();
    await tester.pumpWidget(h.build(recents: [loggia]));
    expect(find.text('Recenti'), findsNothing);

    h.endFocus.requestFocus();
    await tester.pumpWidget(h.build(recents: [loggia]));

    expect(find.text('Recenti'), findsOneWidget);
    expect(find.byIcon(Icons.history_rounded), findsOneWidget);
    await tester.tap(find.text('Piazza della Loggia'));
    expect(h.actions, contains('select Piazza della Loggia false'));

    await tester.tap(find.byTooltip('Elimina dalla cronologia'));
    expect(h.actions, contains('remove Piazza della Loggia'));

    await tester.tap(find.text("Incolla l'indirizzo copiato"));
    expect(h.actions, contains('paste false'));
  });

  testWidgets('senza risultati lo dice invece di restare vuoto', (
    tester,
  ) async {
    final h = Harness()..end.text = 'xyzw';
    await tester.pumpWidget(h.build(noResultsForEnd: 'xyzw'));
    h.endFocus.requestFocus();
    await tester.pumpWidget(h.build(noResultsForEnd: 'xyzw'));

    expect(find.textContaining('Nessun risultato per «xyzw»'), findsOneWidget);
    expect(find.text('Recenti'), findsNothing);
  });

  testWidgets('i suggerimenti mostrano nome, città e icona del tipo', (
    tester,
  ) async {
    final h = Harness()..end.text = 'farm';
    await tester.pumpWidget(h.build());
    h.endFocus.requestFocus();
    await tester.pumpWidget(
      h.build(
        endItems: [
          const SearchItem({
            'name': 'Farmacia Centrale',
            'lat': 45.54,
            'lon': 10.22,
            'kind': 'health',
            'address': {'city': 'Brescia'},
          }),
        ],
      ),
    );
    await tester.pump();

    expect(find.text('Farmacia Centrale'), findsOneWidget);
    expect(find.text('Brescia'), findsOneWidget);
    expect(find.byIcon(Icons.local_hospital_outlined), findsOneWidget);
  });

  testWidgets('nelle indicazioni ci sono posizione, mappa e mezzi', (
    tester,
  ) async {
    final h = Harness();
    await tester.pumpWidget(h.build(phase: SearchPhase.directions));

    // Nessun campo attivo: si sceglie il mezzo.
    expect(find.text('Sedia a rotelle'), findsOneWidget);
    await tester.tap(find.text('A piedi'));
    expect(h.actions, contains('mode walking'));

    h.startFocus.requestFocus();
    await tester.pumpWidget(h.build(phase: SearchPhase.directions));
    await tester.tap(find.text('La tua posizione'));
    await tester.tap(find.text('Scegli sulla mappa'));
    expect(h.actions, containsAll(['my location true', 'map true']));
  });

  testWidgets('con un luogo scelto si torna indietro con la freccia', (
    tester,
  ) async {
    final h = Harness()..end.text = 'Piazza della Loggia, Brescia';
    await tester.pumpWidget(
      h.build(phase: SearchPhase.place, hasEndPoint: true),
    );

    await tester.tap(find.byTooltip('Torna alla ricerca'));
    await tester.tap(find.byTooltip('Indicazioni'));
    expect(h.actions, ['close place', 'directions']);
  });

  testWidgets('i profili di mobilità cambiano la riga dei vincoli', (
    tester,
  ) async {
    final h = Harness();
    var selection = const MobilitySelection([MobilityProfile.manualWheelchair]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => h.panel(
              phase: SearchPhase.directions,
              canCalculate: true,
              mobility: selection,
              onMobilityChanged: (profiles) =>
                  setState(() => selection = MobilitySelection(profiles)),
            ),
          ),
        ),
      ),
    );

    final line = find.byKey(const Key('mobility-constraints'));
    expect(line, findsOneWidget);
    expect(
      find.descendant(of: line, matching: find.textContaining('Carrozzina manuale · salita ≤ 7%')),
      findsOneWidget,
    );
    // La riga sta sopra «Calcola percorso».
    expect(
      tester.getBottomLeft(line).dy,
      lessThan(tester.getTopLeft(find.text('Calcola percorso')).dy),
    );
    expect(
      tester
          .widget<Semantics>(
            find.descendant(of: line, matching: find.byType(Semantics)).first,
          )
          .properties
          .liveRegion,
      isTrue,
    );

    // Etichette per i lettori di schermo, senza aprire «Opzioni».
    final handle = tester.ensureSemantics();
    expect(
      find.bySemanticsLabel('Carrozzina manuale, priorità 1'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Passeggino'), findsOneWidget);

    await tester.tap(find.text('Passeggino'));
    await tester.pump();
    expect(find.bySemanticsLabel('Passeggino, priorità 2'), findsOneWidget);
    expect(
      find.descendant(
        of: line,
        matching: find.textContaining(
          'Carrozzina manuale + Passeggino · salita ≤ 7%',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: line, matching: find.textContaining('evita scale')),
      findsOneWidget,
    );

    // Si toglie il primo: resta il passeggino, con i suoi limiti.
    await tester.tap(find.text('Carrozzina manuale'));
    await tester.pump();
    expect(
      find.descendant(
        of: line,
        matching: find.textContaining('Passeggino · salita ≤ 10%'),
      ),
      findsOneWidget,
    );
    // L'ultimo profilo non si può togliere e lo si dice a voce.
    await tester.tap(find.text('Passeggino'));
    await tester.pump();
    expect(
      tester.takeAnnouncements(),
      contains(isAccessibilityAnnouncement('Serve almeno un profilo')),
    );
    expect(find.bySemanticsLabel('Passeggino, priorità 1'), findsOneWidget);
    handle.dispose();
  });
}
