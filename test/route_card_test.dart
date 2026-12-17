import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/obstacle.dart';
import 'package:freeway/models/route_option.dart';
import 'package:freeway/services/route_explain.dart';
import 'package:freeway/theme/app_theme.dart';
import 'package:freeway/widgets/route_options_sheet.dart';
import 'package:latlong2/latlong.dart';

// Percorsi di prova: nessun dato reale.
RouteOption route({
  required String provider,
  required RouteDataLevel level,
  int obstacles = 1,
  bool terrain = false,
}) {
  return RouteOption(
      points: const [LatLng(45.54, 10.22), LatLng(45.54, 10.226)],
      distance: 470,
      duration: 400,
      steps: const [],
      index: 0,
    )
    ..provider = provider
    ..dataLevel = level
    ..hasTerrainData = terrain
    ..obstacleCount = obstacles
    ..blockingCount = obstacles
    ..label = level == RouteDataLevel.unverified
        ? 'Da verificare'
        : 'Consigliato'
    ..isRecommended = level != RouteDataLevel.unverified;
}

/// Percorso verificato con un gradino che blocca a metà (posizionato):
/// media 96%, tratto peggiore 0% a circa 235 m.
RouteOption blockedAtMiddle() {
  final step = Obstacle(
    id: 'g',
    position: const LatLng(45.54, 10.223),
    type: 'Gradino che rende impossibile il passaggio',
  );
  return route(
      provider: 'openrouteservice',
      level: RouteDataLevel.complete,
      terrain: true,
    )
    ..obstaclesOnRoute = [ObstacleOnRoute(step, 235, 1, blocks: true)];
}

void main() {
  Widget sheet(RouteOption r) => MaterialApp(
    home: Scaffold(
      body: RouteOptionsSheet(
        routes: [r],
        selectedIndex: 0,
        onSelect: (_) {},
        onStart: () {},
        onClose: () {},
      ),
    ),
  );

  testWidgets('un percorso OSRM non mostra un punteggio', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            // Le schede stanno in una fila alta 150 px con 8 px sopra e
            // sotto.
            child: SizedBox(
              height: 134,
              child: RouteCard(
                route: route(
                  provider: 'osrm',
                  level: RouteDataLevel.unverified,
                ),
                isSelected: true,
                onTap: () {},
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Non verificato'), findsOneWidget);
    expect(find.textContaining('%'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('Consigliato'), findsNothing);
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is Semantics &&
            w.properties.label == 'Accessibilità non verificata',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('senza ostacoli un percorso OSRM non ha il badge verde', (
    tester,
  ) async {
    Future<void> pumpCard(RouteOption r) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              height: 134,
              child: RouteCard(route: r, isSelected: true, onTap: () {}),
            ),
          ),
        ),
      ),
    );

    await pumpCard(
      route(provider: 'osrm', level: RouteDataLevel.unverified, obstacles: 0),
    );
    final neutral = tester.widget<Text>(find.text('Nessun ostacolo'));
    expect(neutral.style?.color, AppColors.light.textSecondary);
    expect(find.byIcon(Icons.check_circle_outline_rounded), findsNothing);
    expect(find.byIcon(Icons.info_outline_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Con dati verificati resta la spunta verde.
    await pumpCard(
      route(
        provider: 'openrouteservice',
        level: RouteDataLevel.complete,
        obstacles: 0,
        terrain: true,
      ),
    );
    final checked = tester.widget<Text>(find.text('Nessun ostacolo'));
    expect(checked.style?.color, AppColors.light.success);
    expect(find.byIcon(Icons.check_circle_outline_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ostacoli che non bloccano: badge informativo «superabili»', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            // Le schede stanno in una fila alta 150 px con 8 px sopra e
            // sotto.
            child: SizedBox(
              height: 134,
              child: RouteCard(
                route: route(
                  provider: 'openrouteservice',
                  level: RouteDataLevel.complete,
                  obstacles: 2,
                  terrain: true,
                )..blockingCount = 0,
                isSelected: true,
                onTap: () {},
              ),
            ),
          ),
        ),
      ),
    );
    // Il testo può accorciarsi con i puntini, ma resta quello intero.
    final label = tester.widget<Text>(find.text('2 ostacoli superabili'));
    expect(label.style?.color, AppColors.light.info);
    expect(label.maxLines, 1);
    expect(label.overflow, TextOverflow.ellipsis);
    final icon = tester.widget<Icon>(find.byIcon(Icons.info_outline_rounded));
    expect(icon.color, AppColors.light.info);
    expect(find.byIcon(Icons.warning_amber_rounded), findsNothing);
    expect(find.byIcon(Icons.check_circle_outline_rounded), findsNothing);
    // Nessun ostacolo che blocca: punteggio pieno.
    expect(find.text('100%'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('chip «Consigliato» e orario d\'arrivo senza overflow', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              height: 134,
              child: RouteCard(
                route: route(
                  provider: 'openrouteservice',
                  level: RouteDataLevel.complete,
                  terrain: true,
                ),
                isSelected: true,
                onTap: () {},
                departure: DateTime(2026, 11, 30, 12, 30),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Consigliato'), findsOneWidget);
    expect(find.text('Arrivo 12:36'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('la scheda avvisa che il percorso OSRM non è controllato', (
    tester,
  ) async {
    await tester.pumpWidget(
      sheet(route(provider: 'osrm', level: RouteDataLevel.unverified)),
    );
    expect(
      find.text(
        'Percorso a piedi non controllato per la sedia a rotelle: '
        'possibili gradini',
      ),
      findsOneWidget,
    );
    expect(
      find.text('Calcolato con OSRM · dati non verificati'),
      findsOneWidget,
    );
    expect(find.text('Non verificato'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('con dati completi punteggio e servizio', (tester) async {
    await tester.pumpWidget(
      sheet(
        route(
          provider: 'openrouteservice',
          level: RouteDataLevel.complete,
          terrain: true,
        ),
      ),
    );
    // Un ostacolo che blocca senza posizione: media 96%, peggiore 0%.
    expect(find.text('96%'), findsOneWidget);
    expect(find.text('· peggiore 0%'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is Semantics &&
            w.properties.label ==
                'Accessibilità media 96%, tratto peggiore 0%',
      ),
      findsOneWidget,
    );
    // La barra è rossa: il tratto peggiore è sotto il 30%.
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, 0.96);
    expect(
      (bar.valueColor as AlwaysStoppedAnimation<Color?>).value,
      AppColors.light.danger,
    );
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(
      find.text('Calcolato con OpenRouteService · dati completi'),
      findsOneWidget,
    );
    expect(find.textContaining('non controllato'), findsNothing);
    expect(find.text('Non verificato'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a piedi con «Evita scale» l\'avviso parla di scale', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final walk = route(provider: 'openrouteservice', level: RouteDataLevel.complete)
      ..ignoresPreferences = true;
    Widget withText(String text) => MaterialApp(
      home: Scaffold(
        body: RouteOptionsSheet(
          routes: [walk],
          selectedIndex: 0,
          onSelect: (_) {},
          onStart: () {},
          onClose: () {},
          ignoredPreferencesText: text,
        ),
      ),
    );
    await tester.pumpWidget(withText(kStepsNotAvoidedText));
    expect(
      find.text('Non c\'è un percorso senza scale: questo potrebbe averne.'),
      findsOneWidget,
    );
    expect(find.text(kIgnoredPreferencesText), findsNothing);
    await tester.pumpWidget(withText(kIgnoredPreferencesText));
    expect(find.text(kIgnoredPreferencesText), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('accessibilità media e tratto peggiore', () {
    Widget card(RouteOption r, {double height = 134, double scale = 1}) =>
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(scale)),
                  child: SizedBox(
                    height: height,
                    child: RouteCard(
                      route: r,
                      isSelected: true,
                      onTap: () {},
                      departure: DateTime(2026, 11, 30, 12, 30),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

    testWidgets('la scheda da 150 px resta senza eccezioni', (tester) async {
      await tester.pumpWidget(card(blockedAtMiddle()));
      expect(find.text('96%'), findsOneWidget);
      expect(find.text('· peggiore 0%'), findsOneWidget);
      expect(tester.takeException(), isNull);
      // Con il testo più grande la riga si accorcia con i puntini. In
      // altezza la scheda da 150 px non basta già oggi al 130%: qui conta
      // la larghezza.
      await tester.pumpWidget(card(blockedAtMiddle(), height: 180, scale: 1.3));
      expect(find.text('· peggiore 0%'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('senza difficoltà né «peggiore» né chip', (tester) async {
      final clean = route(
        provider: 'openrouteservice',
        level: RouteDataLevel.complete,
        obstacles: 0,
        terrain: true,
      );
      await tester.pumpWidget(card(clean));
      expect(find.text('100%'), findsOneWidget);
      expect(find.textContaining('peggiore'), findsNothing);
      await tester.pumpWidget(sheet(clean));
      expect(find.byType(WorstStretchChip), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('il chip del tratto peggiore centra la mappa', (tester) async {
      var shown = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RouteOptionsSheet(
              routes: [blockedAtMiddle()],
              selectedIndex: 0,
              onSelect: (_) {},
              onStart: () {},
              onClose: () {},
              onShowWorstStretch: () => shown++,
            ),
          ),
        ),
      );
      expect(find.text('Media 96% · Tratto peggiore 0%'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Semantics &&
              w.properties.label ==
                  'Accessibilità media 96%. Tratto peggiore 0%: ostacolo che '
                      'non puoi superare, a 240 m dalla partenza. Mostra sulla '
                      'mappa',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byType(WorstStretchChip));
      expect(shown, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('senza posizione il chip è disattivato', (tester) async {
      // Un ostacolo che blocca contato ma senza posizione.
      await tester.pumpWidget(
        sheet(
          route(
            provider: 'openrouteservice',
            level: RouteDataLevel.complete,
            terrain: true,
          ),
        ),
      );
      final chip = tester.widget<ActionChip>(find.byType(ActionChip));
      expect(chip.onPressed, isNull);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Semantics &&
              w.properties.label ==
                  'Accessibilità media 96%. Tratto peggiore 0%: ostacolo che '
                      'non puoi superare, posizione non nota',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('un percorso non verificato non ha il chip', (tester) async {
      await tester.pumpWidget(
        sheet(route(provider: 'osrm', level: RouteDataLevel.unverified)),
      );
      expect(find.byType(WorstStretchChip), findsNothing);
      expect(find.textContaining('peggiore'), findsNothing);
    });

    testWidgets('la riga spiega i minuti in più', (tester) async {
      final step = Obstacle(
        id: 'g',
        position: const LatLng(45.54, 10.223),
        type: 'Gradino che rende impossibile il passaggio',
      );
      RouteOption option(double meters, double seconds) => RouteOption(
        points: const [LatLng(45.54, 10.22), LatLng(45.54, 10.226)],
        distance: meters,
        duration: seconds,
        steps: const [],
        index: 0,
      )..dataLevel = RouteDataLevel.complete;
      final avoiding = option(690, 621)..label = 'Evita ostacoli';
      final shortest = option(470, 423)
        ..obstaclesOnRoute = [ObstacleOnRoute(step, 235, 1, blocks: true)]
        ..obstacleCount = 1
        ..blockingCount = 1;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RouteOptionsSheet(
              routes: [avoiding, shortest],
              selectedIndex: 0,
              onSelect: (_) {},
              onStart: () {},
              onClose: () {},
            ),
          ),
        ),
      );
      expect(find.text('+4 min per evitare 1 ostacolo'), findsOneWidget);
      expect(find.byIcon(Icons.alt_route_rounded), findsOneWidget);
      // Il percorso più veloce non ha niente da spiegare.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RouteOptionsSheet(
              routes: [avoiding, shortest],
              selectedIndex: 1,
              onSelect: (_) {},
              onStart: () {},
              onClose: () {},
            ),
          ),
        ),
      );
      expect(find.textContaining('min per evitare'), findsNothing);
      expect(tester.takeException(), isNull);

      // A piedi (dati non classificati) l'ordine è per tempo: niente riga.
      avoiding.dataLevel = null;
      shortest.dataLevel = null;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RouteOptionsSheet(
              routes: [avoiding, shortest],
              selectedIndex: 0,
              onSelect: (_) {},
              onStart: () {},
              onClose: () {},
            ),
          ),
        ),
      );
      expect(find.textContaining('min per evitare'), findsNothing);
      expect(find.byIcon(Icons.alt_route_rounded), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('avvisi con la posizione nella scheda (voce 7)', () {
    const up = RouteWarning(
      RouteWarningKind.steepUp,
      40,
      segments: [
        WarningSegment(fromIndex: 5, toIndex: 9, from: 350, to: 390, value: 3),
      ],
    );
    const steps = RouteWarning(
      RouteWarningKind.steps,
      10,
      segments: [
        WarningSegment(fromIndex: 1, toIndex: 2, from: 100, to: 110),
      ],
    );

    Widget list(List<RouteWarning> warnings) => MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: RouteWarningsList(warnings: warnings),
        ),
      ),
    );

    testWidgets('l\'elenco è leggibile dal lettore di schermo', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(list(const [up, steps]));

      expect(find.text('a 350 m: 40 m di salita al 7–10%'), findsOneWidget);
      expect(find.text('a 100 m: 10 m di gradini o scale'), findsOneWidget);
      expect(
        find.bySemanticsLabel(
          'Salita ripida a 350 m dalla partenza, per 40 m, dal 7 al 10%',
        ),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(
          'Gradini o scale a 100 m dalla partenza, per 10 m',
        ),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel('Avvisi lungo il percorso, 2'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      handle.dispose();
    });

    testWidgets('le righe sono in ordine di distanza dalla partenza', (
      tester,
    ) async {
      await tester.pumpWidget(list(const [up, steps]));
      final first = tester.getTopLeft(
        find.text('a 100 m: 10 m di gradini o scale'),
      );
      final second = tester.getTopLeft(
        find.text('a 350 m: 40 m di salita al 7–10%'),
      );
      expect(first.dy, lessThan(second.dy));
    });

    testWidgets('senza tratti né posizioni non c\'è l\'elenco', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        list(const [RouteWarning(RouteWarningKind.steps, 10)]),
      );
      expect(find.text('Gradini o scale per 10 m'), findsOneWidget);
      expect(find.textContaining('a 100 m'), findsNothing);
      expect(
        find.bySemanticsLabel(RegExp('^Avvisi lungo il percorso')),
        findsNothing,
      );
      handle.dispose();
    });
  });

  group('riquadro «Più lungo di … per evitare» (voce 7)', () {
    testWidgets('DetourBox mostra e legge il testo', (tester) async {
      final handle = tester.ensureSemantics();
      const detour = DetourExplanation(
        extraMeters: 300,
        avoided: ['gradino in Via Roma', '2 auto sul marciapiede'],
      );
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: DetourBox(detour: detour)),
        ),
      );
      const text =
          'Più lungo di 300 m per evitare: gradino in Via Roma, '
          '2 auto sul marciapiede';
      expect(find.text(text), findsOneWidget);
      expect(find.bySemanticsLabel(text), findsOneWidget);
      expect(tester.takeException(), isNull);
      handle.dispose();
    });

    testWidgets('nella scheda compare insieme a «+4 min per evitare»', (
      tester,
    ) async {
      final step = Obstacle(
        id: 'g',
        position: const LatLng(45.54, 10.223),
        type: 'Gradino che rende impossibile il passaggio',
      );
      RouteOption option(double meters, double seconds) => RouteOption(
        points: const [LatLng(45.54, 10.22), LatLng(45.54, 10.226)],
        distance: meters,
        duration: seconds,
        steps: const [],
        index: 0,
      )..dataLevel = RouteDataLevel.complete;
      final avoiding = option(690, 621)
        ..label = 'Consigliato'
        ..isRecommended = true;
      final shortest = option(470, 423)
        ..obstaclesOnRoute = [ObstacleOnRoute(step, 235, 1, blocks: true)]
        ..obstacleCount = 1
        ..blockingCount = 1;
      Widget sheet(int selected) => MaterialApp(
        home: Scaffold(
          body: RouteOptionsSheet(
            routes: [avoiding, shortest],
            selectedIndex: selected,
            onSelect: (_) {},
            onStart: () {},
            onClose: () {},
          ),
        ),
      );
      await tester.pumpWidget(sheet(0));
      expect(find.text('+4 min per evitare 1 ostacolo'), findsOneWidget);
      expect(
        find.text('Più lungo di 220 m per evitare: gradino'),
        findsOneWidget,
      );
      // Sul percorso più corto non c'è niente da spiegare.
      await tester.pumpWidget(sheet(1));
      expect(find.textContaining('Più lungo di'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('profilo altimetrico nella scheda (voce 7)', () {
    testWidgets('ElevationProfile ha un\'etichetta testuale', (tester) async {
      final handle = tester.ensureSemantics();
      const summary = ElevationSummary(
        ascent: 12,
        descent: 2,
        min: 100,
        max: 110,
        samples: [(0, 100), (10, 105), (20, 103), (30, 110)],
      );
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: ElevationProfile(summary: summary)),
        ),
      );
      expect(find.text('Sale di 12 m · scende di 2 m'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Profilo altimetrico: sale di 12 m, scende di 2 m'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      handle.dispose();
    });

    testWidgets('la scheda mostra il profilo solo con le quote', (
      tester,
    ) async {
      final withElevation = route(
        provider: 'openrouteservice',
        level: RouteDataLevel.complete,
        terrain: true,
      )..elevations = const [100, 110];
      Widget sheet(RouteOption r) => MaterialApp(
        home: Scaffold(
          body: RouteOptionsSheet(
            routes: [r],
            selectedIndex: 0,
            onSelect: (_) {},
            onStart: () {},
            onClose: () {},
          ),
        ),
      );
      await tester.pumpWidget(sheet(withElevation));
      expect(find.text('Sale di 10 m · scende di 0 m'), findsOneWidget);
      await tester.pumpWidget(
        sheet(
          route(
            provider: 'openrouteservice',
            level: RouteDataLevel.complete,
            terrain: true,
          ),
        ),
      );
      expect(find.textContaining('Sale di'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('copertura dei dati nella scheda (voce 8)', () {
    testWidgets('CoverageNote mostra il testo esatto', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CoverageNote(
              text: 'Dati sul fondo per il 45% del tragitto · '
                  '3 controlli recenti',
            ),
          ),
        ),
      );
      expect(
        find.text(
          'Dati sul fondo per il 45% del tragitto · 3 controlli recenti',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('la scheda la mostra solo per un percorso con la copertura', (
      tester,
    ) async {
      final covered = route(
        provider: 'openrouteservice',
        level: RouteDataLevel.complete,
        terrain: true,
      )..dataCoverage = const RouteDataCoverage(surface: 0.45);
      Widget sheet(RouteOption r, {int? checks}) => MaterialApp(
        home: Scaffold(
          body: RouteOptionsSheet(
            routes: [r],
            selectedIndex: 0,
            onSelect: (_) {},
            onStart: () {},
            onClose: () {},
            recentChecks: checks,
          ),
        ),
      );
      await tester.pumpWidget(sheet(covered, checks: 3));
      expect(
        find.text(
          'Dati sul fondo per il 45% del tragitto · 3 controlli recenti',
        ),
        findsOneWidget,
      );
      // Senza il conteggio (ancora non calcolato): nessun controllo.
      await tester.pumpWidget(sheet(covered));
      expect(
        find.text(
          'Dati sul fondo per il 45% del tragitto · nessun controllo recente',
        ),
        findsOneWidget,
      );
      // Valhalla, OSRM, HERE: nessuna copertura, nessuna riga.
      await tester.pumpWidget(
        sheet(
          route(provider: 'osrm', level: RouteDataLevel.unverified),
          checks: 3,
        ),
      );
      expect(find.textContaining('Dati sul fondo'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
