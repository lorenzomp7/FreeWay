import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/obstacle.dart';
import 'package:freeway/models/route_option.dart';
import 'package:freeway/services/geo_utils.dart';
import 'package:freeway/services/route_explain.dart';
import 'package:latlong2/latlong.dart';

/// Punti in fila verso est, a circa 10 m l'uno dall'altro (200 m in tutto).
final points = [
  for (var i = 0; i <= 20; i++) LatLng(45.54, 10.22 + i * 0.000128),
];

RouteOption route({List<RouteWarning> warnings = const []}) => RouteOption(
  points: points,
  distance: 200,
  duration: 150,
  steps: const [],
  index: 0,
)..warnings = warnings;

void main() {
  group('segni degli avvisi sulla mappa', () {
    test('icona della salita nel punto giusto (±20 m)', () {
      final measure = PolylineMeasure(points);
      final marks = warningMapMarks(
        route(
          warnings: [
            RouteWarning(
              RouteWarningKind.steepUp,
              80,
              segments: [
                WarningSegment(
                  fromIndex: 5,
                  toIndex: 13,
                  from: measure.alongAtIndex(5),
                  to: measure.alongAtIndex(13),
                  value: 4,
                ),
              ],
            ),
          ],
        ),
      );
      final mark = marks.single;
      expect(mark.kind, RouteWarningKind.steepUp);
      // Metà del tratto, a circa 90 m dalla partenza.
      expect(haversineDistance(mark.center, measure.pointAt(90)), lessThan(20));
      expect(
        haversineDistance(mark.points.first, measure.pointAt(50)),
        lessThan(20),
      );
      expect(
        haversineDistance(mark.points.last, measure.pointAt(130)),
        lessThan(20),
      );
      expect(mark.points.length, greaterThanOrEqualTo(2));
    });

    test('cordoli: icona alla posizione, senza linea', () {
      final measure = PolylineMeasure(points);
      final marks = warningMapMarks(
        route(
          warnings: const [
            RouteWarning(
              RouteWarningKind.highKerb,
              0,
              detail: 'da salire di 5 cm',
              positions: [120],
            ),
          ],
        ),
      );
      final mark = marks.single;
      expect(mark.points, isEmpty);
      expect(
        haversineDistance(mark.center, measure.pointAt(120)),
        lessThan(20),
      );
      expect(mark.along, 120);
    });

    test('i segni sono in ordine di distanza dalla partenza', () {
      final marks = warningMapMarks(
        route(
          warnings: const [
            RouteWarning(
              RouteWarningKind.steepUp,
              40,
              segments: [
                WarningSegment(
                  fromIndex: 12,
                  toIndex: 16,
                  from: 120,
                  to: 160,
                  value: 4,
                ),
              ],
            ),
            RouteWarning(
              RouteWarningKind.steps,
              10,
              segments: [
                WarningSegment(fromIndex: 2, toIndex: 3, from: 20, to: 30),
              ],
            ),
          ],
        ),
      );
      expect(marks.map((m) => m.kind), [
        RouteWarningKind.steps,
        RouteWarningKind.steepUp,
      ]);
    });

    test('percorso senza punti o senza avvisi: nessun segno', () {
      expect(warningMapMarks(route()), isEmpty);
      final empty = RouteOption(
        points: const [],
        distance: 0,
        duration: 0,
        steps: const [],
        index: 0,
      )..warnings = const [RouteWarning(RouteWarningKind.steps, 5)];
      expect(warningMapMarks(empty), isEmpty);
    });
  });

  group('«Più lungo di … per evitare: …»', () {
    Obstacle obstacle(String id, String type) => Obstacle(
      id: id,
      position: const LatLng(45.54, 10.22),
      type: type,
    );

    const stepType = 'Gradino che rende impossibile il passaggio';
    const carType = 'Auto parcheggiata su scivolo o marciapiede';

    RouteStep step(String street, double distance) => RouteStep(
      instruction: 'turn|right|$street',
      location: const LatLng(45.54, 10.22),
      maneuverType: 'turn',
      modifier: 'right',
      streetName: street,
      distance: distance,
    );

    /// Percorso di prova: vie `Via A` (0–300 m), `Via Roma` (300–600 m) e
    /// `Via B` (600–1000 m).
    RouteOption build(
      double distance, {
      bool recommended = false,
      List<ObstacleOnRoute> hits = const [],
      List<RouteWarning> warnings = const [],
      List<RouteStep>? steps,
    }) => RouteOption(
      points: points,
      distance: distance,
      duration: distance * 1.2,
      steps: steps ?? [step('Via A', 300), step('Via Roma', 300), step('Via B', 400)],
      index: 0,
    )
      ..isRecommended = recommended
      ..obstaclesOnRoute = hits
      ..warnings = warnings;

    test('il riquadro nomina l\'ostacolo solo sul più corto', () {
      final recommended = build(1300, recommended: true);
      final shortest = build(
        1000,
        hits: [ObstacleOnRoute(obstacle('g', stepType), 400, 2, blocks: true)],
      );
      expect(
        detourExplanation(recommended, [recommended, shortest])!.text,
        'Più lungo di 300 m per evitare: gradino in Via Roma',
      );
    });

    test('due auto sul marciapiede, anche in vie diverse', () {
      final recommended = build(1300, recommended: true);
      final shortest = build(
        1000,
        hits: [
          ObstacleOnRoute(obstacle('a', carType), 100, 2),
          ObstacleOnRoute(obstacle('b', carType), 700, 2),
        ],
      );
      expect(
        detourExplanation(recommended, [shortest, recommended])!.text,
        'Più lungo di 300 m per evitare: 2 auto sul marciapiede',
      );
    });

    test('due ostacoli dello stesso tipo nella stessa via nominano la via', () {
      final recommended = build(1300, recommended: true);
      final shortest = build(
        1000,
        hits: [
          ObstacleOnRoute(obstacle('a', carType), 350, 2),
          ObstacleOnRoute(obstacle('b', carType), 500, 2),
        ],
      );
      expect(
        detourExplanation(recommended, [recommended, shortest])!.text,
        'Più lungo di 300 m per evitare: 2 auto sul marciapiede in Via Roma',
      );
    });

    test('un ostacolo e un avviso si elencano insieme, ostacoli prima', () {
      final recommended = build(2500, recommended: true);
      final shortest = build(
        1000,
        hits: [ObstacleOnRoute(obstacle('g', stepType), 400, 2, blocks: true)],
        warnings: const [
          RouteWarning(
            RouteWarningKind.steepUp,
            40,
            segments: [
              WarningSegment(
                fromIndex: 1,
                toIndex: 3,
                from: 700,
                to: 740,
                value: 4,
              ),
            ],
          ),
        ],
      );
      expect(
        detourExplanation(recommended, [recommended, shortest])!.text,
        'Più lungo di 1,5 km per evitare: gradino in Via Roma, '
        'salita ripida in Via B',
      );
    });

    test('ostacolo presente su entrambi i percorsi: non si nomina', () {
      final hit = ObstacleOnRoute(obstacle('g', stepType), 400, 2);
      final recommended = build(1300, recommended: true, hits: [hit]);
      final shortest = build(1000, hits: [hit]);
      expect(detourExplanation(recommended, [recommended, shortest]), isNull);
    });

    test('avviso del più corto assente nel consigliato', () {
      final recommended = build(1300, recommended: true);
      final shortest = build(
        1000,
        warnings: const [
          RouteWarning(
            RouteWarningKind.steps,
            10,
            segments: [
              WarningSegment(fromIndex: 1, toIndex: 2, from: 450, to: 460),
            ],
          ),
        ],
      );
      expect(
        detourExplanation(recommended, [recommended, shortest])!.text,
        'Più lungo di 300 m per evitare: gradini in Via Roma',
      );
      // Se anche il consigliato ha gradini non è «evitato».
      recommended.warnings = const [RouteWarning(RouteWarningKind.steps, 5)];
      expect(detourExplanation(recommended, [recommended, shortest]), isNull);
    });

    test('ostacoli «da sapere» non contano', () {
      final recommended = build(1300, recommended: true);
      final shortest = build(
        1000,
        hits: [
          ObstacleOnRoute(
            obstacle('s', 'Mancanza di segnaletica adeguata'),
            400,
            2,
          ),
        ],
      );
      expect(detourExplanation(recommended, [recommended, shortest]), isNull);
    });

    test('il consigliato è già il più corto', () {
      final recommended = build(1000, recommended: true);
      final other = build(
        1300,
        hits: [ObstacleOnRoute(obstacle('g', stepType), 400, 2, blocks: true)],
      );
      expect(detourExplanation(recommended, [recommended, other]), isNull);
    });

    test('differenza sotto 10 m o percorso non consigliato', () {
      final hit = ObstacleOnRoute(obstacle('g', stepType), 400, 2, blocks: true);
      final recommended = build(1008, recommended: true);
      final shortest = build(1000, hits: [hit]);
      expect(detourExplanation(recommended, [recommended, shortest]), isNull);

      final other = build(1300);
      expect(detourExplanation(other, [other, shortest]), isNull);
    });

    test('un solo percorso: niente riquadro', () {
      final only = build(1300, recommended: true);
      expect(detourExplanation(only, [only]), isNull);
    });

    test('via sconosciuta: senza «in …»', () {
      final recommended = build(1300, recommended: true);
      final shortest = build(
        1000,
        steps: [step('', 1000)],
        hits: [ObstacleOnRoute(obstacle('g', stepType), 400, 2, blocks: true)],
      );
      expect(
        detourExplanation(recommended, [recommended, shortest])!.text,
        'Più lungo di 300 m per evitare: gradino',
      );
    });

    test('streetAt cerca la via nel passo che contiene la distanza', () {
      final route = build(1000);
      expect(streetAt(route, 0), 'Via A');
      expect(streetAt(route, 299), 'Via A');
      expect(streetAt(route, 300), 'Via Roma');
      expect(streetAt(route, 950), 'Via B');
      expect(streetAt(route, 5000), '');
      expect(streetAt(build(1000, steps: const []), 100), '');
    });

    test('shortestAlternative: a parità vince il primo', () {
      final recommended = build(1300, recommended: true);
      final a = build(1000);
      final b = build(1000);
      expect(shortestAlternative(recommended, [recommended, a, b]), same(a));
      expect(shortestAlternative(recommended, [recommended]), isNull);
    });

    test('nome breve dei tipi', () {
      for (final types in obstacleTypesByCategory.values) {
        for (final type in types) {
          expect(
            obstacleShortName(type, plural: false),
            isNot('ostacolo'),
            reason: type,
          );
          expect(
            obstacleShortName(type, plural: true),
            isNot('ostacoli'),
            reason: type,
          );
        }
      }
      expect(obstacleShortName(stepType, plural: false), 'gradino');
      expect(obstacleShortName(stepType, plural: true), 'gradini');
      expect(obstacleShortName('Testo vecchio', plural: false), 'ostacolo');
      expect(obstacleShortName('Testo vecchio', plural: true), 'ostacoli');
    });
  });

  group('profilo altimetrico', () {
    test('salita, discesa, minimo e massimo', () {
      final summary = elevationSummary(
        [100, 105, 103, 110],
        points.take(4).toList(),
      )!;
      expect(summary.ascent, 12);
      expect(summary.descent, 2);
      expect(summary.min, 100);
      expect(summary.max, 110);
      expect(summary.samples, hasLength(4));
      expect(summary.samples.first.$1, 0);
      expect(summary.samples.last.$1, closeTo(30, 1));
      expect(summary.text, 'Sale di 12 m · scende di 2 m');
      expect(
        summary.semanticsLabel,
        'Profilo altimetrico: sale di 12 m, scende di 2 m',
      );
    });

    test('quote assenti o di lunghezza diversa: nessun profilo', () {
      expect(elevationSummary(const [], points), isNull);
      expect(elevationSummary([1, 2, 3], points), isNull);
      expect(elevationSummary([5], [points.first]), isNull);
    });

    test('al massimo 60 campioni, con primo e ultimo punto', () {
      final many = [
        for (var i = 0; i < 500; i++) LatLng(45.54, 10.22 + i * 0.000128),
      ];
      final summary = elevationSummary([
        for (var i = 0; i < 500; i++) i.toDouble(),
      ], many)!;
      expect(summary.samples.length, lessThanOrEqualTo(60));
      expect(summary.samples.first.$2, 0);
      expect(summary.samples.last.$2, 499);
    });
  });
}
