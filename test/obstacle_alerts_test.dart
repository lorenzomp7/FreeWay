import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/obstacle.dart';
import 'package:freeway/services/obstacle_alerts.dart';
import 'package:freeway/widgets/navigation_prompts.dart';
import 'package:latlong2/latlong.dart';

Obstacle obstacle(String id, double lng, {String? by, List<String>? ok}) =>
    Obstacle(
      id: id,
      position: LatLng(45.54, lng),
      type: 'Cantiere sul marciapiede',
      userId: by,
      confirmedBy: ok ?? const [],
    );

/// Percorso dritto verso est, un punto ogni 10 m circa.
final route = [
  for (var i = 0; i <= 40; i++) LatLng(45.54, 10.22 + i * 0.000128),
];

void main() {
  group("C'è ancora?", () {
    const here = LatLng(45.54, 10.2200);

    test("chiede dell'ostacolo più vicino entro 25 m", () {
      final near = obstacle('near', 10.2201); // ~8 m
      final close = obstacle('close', 10.2202); // ~16 m
      final far = obstacle('far', 10.2210); // ~80 m
      final asked = obstacleToVerify(here, [far, close, near], {}, 'me');
      expect(asked?.id, 'near');
      expect(obstacleToVerify(here, [far], {}, 'me'), isNull);
    });

    test('non chiede due volte, né delle proprie o già confermate', () {
      final o = obstacle('o', 10.2201);
      expect(obstacleToVerify(here, [o], {'o'}, 'me'), isNull);
      expect(
        obstacleToVerify(here, [obstacle('o', 10.2201, by: 'me')], {}, 'me'),
        isNull,
      );
      expect(
        obstacleToVerify(
          here,
          [
            obstacle('o', 10.2201, ok: ['me']),
          ],
          {},
          'me',
        ),
        isNull,
      );
    });
  });

  group('ostacoli sul percorso', () {
    test('conta solo il tratto ancora da fare', () {
      final behind = obstacle('behind', 10.2205); // ~40 m dalla partenza
      final ahead = obstacle('ahead', 10.2245); // più avanti
      final offRoute = Obstacle(
        id: 'off',
        position: const LatLng(45.5410, 10.2245), // ~110 m a nord
        type: 'Gradino',
      );
      final position = route[15]; // ~150 m dalla partenza
      final found = obstaclesAhead(route, position, [behind, ahead, offRoute]);
      expect(found.map((o) => o.id), ['ahead']);
      expect(routePassesNear(route, offRoute), isFalse);
      expect(nearestPointIndex(route, position), 15);
    });

    test('trova un ostacolo a metà di un tratto con due soli vertici', () {
      // Circa 300 m verso est senza punti intermedi; l'ostacolo è a metà,
      // a 5 m dalla linea e a 150 m da entrambi i vertici.
      const straight = [LatLng(45.54, 10.22), LatLng(45.54, 10.22385)];
      final middle = Obstacle(
        id: 'middle',
        position: const LatLng(45.540045, 10.221925),
        type: 'Gradino',
      );
      expect(routePassesNear(straight, middle), isTrue);
      expect(
        obstaclesAhead(straight, straight.first, [middle]).map((o) => o.id),
        ['middle'],
      );
      // A circa 200 m dalla partenza l'ostacolo è già alle spalle.
      const later = LatLng(45.54, 10.222568);
      expect(obstaclesAhead(straight, later, [middle]), isEmpty);
    });
  });

  group('riquadri della navigazione', () {
    Widget wrap(Widget child) => MaterialApp(
      home: Scaffold(body: Center(child: child)),
    );

    testWidgets("C'è ancora? con le tre risposte", (tester) async {
      final answers = <String>[];
      await tester.pumpWidget(
        wrap(
          ObstacleVerifyCard(
            obstacle: obstacle('o', 10.22),
            canRemove: true,
            onStillThere: () => answers.add('si'),
            onGone: () => answers.add('no'),
            onSkip: () => answers.add('boh'),
          ),
        ),
      );
      expect(find.text("C'è ancora?"), findsOneWidget);
      await tester.tap(find.text("C'è ancora"));
      await tester.tap(find.text("Non c'è più"));
      await tester.tap(find.text('Non sono sicuro'));
      expect(answers, ['si', 'no', 'boh']);
    });

    testWidgets('ascensore fuori servizio: domande adatte', (tester) async {
      await tester.pumpWidget(
        wrap(
          ObstacleVerifyCard(
            obstacle: Obstacle(
              id: 'l',
              position: const LatLng(45.54, 10.22),
              type: kOutOfServiceType,
            ),
            canRemove: true,
            onStillThere: () {},
            onGone: () {},
            onSkip: () {},
          ),
        ),
      );
      expect(find.text('È ancora fuori servizio?'), findsOneWidget);
      expect(find.text('Ancora fermo'), findsOneWidget);
      expect(find.text('Funziona di nuovo'), findsOneWidget);
    });

    testWidgets(
      "un ospite non vede \"Non c'è più\" sulle segnalazioni altrui",
      (tester) async {
        await tester.pumpWidget(
          wrap(
            ObstacleVerifyCard(
              obstacle: obstacle('o', 10.22),
              canRemove: false,
              onStillThere: () {},
              onGone: () {},
              onSkip: () {},
            ),
          ),
        );
        expect(find.text("Non c'è più"), findsNothing);
      },
    );

    testWidgets('nuovo ostacolo: alternativa con il tempo in più', (
      tester,
    ) async {
      var used = false;
      await tester.pumpWidget(
        wrap(
          RouteAlertCard(
            obstacle: obstacle('o', 10.22),
            isSearching: false,
            hasAlternative: true,
            extraMinutes: 2,
            onUseAlternative: () => used = true,
            onKeepRoute: () {},
          ),
        ),
      );
      expect(find.textContaining('2 min in più'), findsOneWidget);
      await tester.tap(find.text('Usa il nuovo percorso'));
      expect(used, isTrue);

      await tester.pumpWidget(
        wrap(
          RouteAlertCard(
            obstacle: obstacle('o', 10.22),
            isSearching: false,
            hasAlternative: false,
            extraMinutes: 0,
            onUseAlternative: () {},
            onKeepRoute: () {},
          ),
        ),
      );
      expect(find.textContaining('Nessun altro percorso'), findsOneWidget);
    });
  });
}
