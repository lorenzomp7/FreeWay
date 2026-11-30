import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/route_option.dart';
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
    expect(find.text('85%'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(
      find.text('Calcolato con OpenRouteService · dati completi'),
      findsOneWidget,
    );
    expect(find.textContaining('non controllato'), findsNothing);
    expect(find.text('Non verificato'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
