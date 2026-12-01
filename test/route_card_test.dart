import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/route_option.dart';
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
    // Un ostacolo che blocca senza posizione: media 96%.
    expect(find.text('96%'), findsOneWidget);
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
}
