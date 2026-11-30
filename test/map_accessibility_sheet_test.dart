import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/services/map_a11y_prefs.dart';
import 'package:freeway/widgets/map_accessibility_sheet.dart';
import 'package:freeway/widgets/top_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('MapA11yPrefs', () {
    test('senza scelte salvate è tutto spento', () async {
      final prefs = await MapA11yPrefs().load();
      expect(prefs.arrows, isFalse);
      expect(prefs.screenReader, isFalse);
    });

    test('salva e rilegge le due scelte', () async {
      final store = MapA11yPrefs();
      await store.setArrows(true);
      await store.setScreenReader(true);
      final again = await MapA11yPrefs().load();
      expect(again.arrows, isTrue);
      expect(again.screenReader, isTrue);
      final raw = await SharedPreferences.getInstance();
      expect(raw.getBool(MapA11yPrefs.arrowsKey), isTrue);
      expect(raw.getBool(MapA11yPrefs.screenReaderKey), isTrue);
      expect(MapA11yPrefs.arrowsKey, 'freeway.map_arrows');
      expect(MapA11yPrefs.screenReaderKey, 'freeway.screen_reader');

      await store.setArrows(false);
      expect((await MapA11yPrefs().load()).arrows, isFalse);
    });

    test('se la memoria non si legge restano spente', () async {
      final store = MapA11yPrefs(
        preferences: () => Future.error(StateError('niente memoria')),
      );
      final prefs = await store.load();
      expect(prefs.arrows, isFalse);
      expect(prefs.screenReader, isFalse);
      await store.setArrows(true); // Non lancia.
    });
  });

  group('MapA11yPolicy', () {
    MapA11yPolicy policy({
      bool isWeb = false,
      bool accessibleNavigation = false,
      bool screenReaderPref = false,
      bool arrowsPref = false,
      bool navigating = false,
    }) => MapA11yPolicy(
      isWeb: isWeb,
      accessibleNavigation: accessibleNavigation,
      screenReaderPref: screenReaderPref,
      arrowsPref: arrowsPref,
      navigating: navigating,
    );

    test('Android con TalkBack: frecce, annunci e nomi delle vie', () {
      final p = policy(accessibleNavigation: true);
      expect(p.showPanArrows, isTrue);
      expect(p.announceMapChanges, isTrue);
      expect(p.lookUpStreetNames, isTrue);
    });

    test('Android senza lettore: niente, salvo le frecce chieste', () {
      final p = policy();
      expect(p.showPanArrows, isFalse);
      expect(p.announceMapChanges, isFalse);
      expect(p.lookUpStreetNames, isFalse);
      expect(policy(arrowsPref: true).showPanArrows, isTrue);
      expect(policy(arrowsPref: true).lookUpStreetNames, isFalse);
    });

    test('web: senza la preferenza niente frecce né richieste a Nominatim', () {
      final p = policy(isWeb: true, accessibleNavigation: true);
      expect(p.showPanArrows, isFalse);
      expect(p.lookUpStreetNames, isFalse);
      // Gli annunci partono comunque: senza lettore non si sentono.
      expect(p.announceMapChanges, isTrue);
    });

    test('web con «Uso un lettore di schermo»: frecce e nomi delle vie', () {
      final p = policy(
        isWeb: true,
        accessibleNavigation: true,
        screenReaderPref: true,
      );
      expect(p.showPanArrows, isTrue);
      expect(p.lookUpStreetNames, isTrue);
    });

    test('in navigazione niente frecce né annunci della mappa', () {
      final p = policy(
        accessibleNavigation: true,
        arrowsPref: true,
        screenReaderPref: true,
        navigating: true,
      );
      expect(p.showPanArrows, isFalse);
      expect(p.announceMapChanges, isFalse);
      expect(p.lookUpStreetNames, isFalse);
    });
  });

  testWidgets('gli interruttori dello sheet si aggiornano e lo dicono', (
    tester,
  ) async {
    final arrows = <bool>[];
    final reader = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showMapAccessibilitySheet(
                context,
                arrows: false,
                screenReader: true,
                onArrowsChanged: arrows.add,
                onScreenReaderChanged: reader.add,
              ),
              child: const Text('Apri'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Apri'));
    await tester.pumpAndSettle();

    expect(find.text('Accessibilità della mappa'), findsOneWidget);
    expect(find.text('Frecce sulla mappa'), findsOneWidget);
    expect(find.text('Uso un lettore di schermo'), findsOneWidget);
    expect(
      find.textContaining('Sposta la mappa a nord, sud, est e ovest'),
      findsOneWidget,
    );

    SwitchListTile tile(String title) => tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, title),
    );
    expect(tile('Frecce sulla mappa').value, isFalse);
    expect(tile('Uso un lettore di schermo').value, isTrue);

    await tester.tap(find.text('Frecce sulla mappa'));
    await tester.pump();
    expect(arrows, [true]);
    expect(tile('Frecce sulla mappa').value, isTrue);

    await tester.tap(find.text('Uso un lettore di schermo'));
    await tester.pump();
    expect(reader, [false]);
    expect(tile('Uso un lettore di schermo').value, isFalse);
  });

  testWidgets('il menu in alto apre «Accessibilità della mappa»', (
    tester,
  ) async {
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(child: TopBar(onOpenMapAccessibility: () => opened++)),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Informazioni'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Accessibilità della mappa'));
    await tester.pumpAndSettle();
    expect(opened, 1);
  });

  testWidgets('senza callback la voce del menu non c\'è', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: Center(child: TopBar()))),
    );
    await tester.tap(find.byTooltip('Informazioni'));
    await tester.pumpAndSettle();
    expect(find.text('Accessibilità della mappa'), findsNothing);
  });
}
