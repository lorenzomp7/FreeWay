import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/route_option.dart';
import 'package:freeway/services/route_cost.dart';
import 'package:freeway/services/route_warnings.dart';
import 'package:freeway/services/routing_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

/// Punti in fila verso est, a circa 10 m l'uno dall'altro.
final points = [
  for (var i = 0; i <= 20; i++) LatLng(45.54, 10.22 + i * 0.000128),
];

Map<String, dynamic> extra(List<List<int>> values) => {'values': values};

void main() {
  test('trova gradini, salite ripide e fondo sconnesso con i metri', () {
    final warnings = parseRouteWarnings({
      'waytype': extra([
        [0, 2, 3],
        [2, 3, 8], // gradini, circa 10 m
        [3, 20, 7],
      ]),
      'steepness': extra([
        [0, 5, 0],
        [5, 13, 4], // salita del 10-15%, circa 80 m
        [13, 15, -2], // 20 m al 4-6%: sotto la soglia
        [15, 20, 0],
      ]),
      'surface': extra([
        [0, 10, 3],
        [10, 12, 10], // ghiaia
        [12, 14, 5], // ciottoli
        [14, 20, 3],
      ]),
    }, points);

    expect(warnings.map((w) => w.kind), [
      RouteWarningKind.steps,
      RouteWarningKind.steepUp,
      RouteWarningKind.roughSurface,
    ]);
    expect(warnings[0].meters, closeTo(10, 0.5));
    expect(warnings[1].meters, closeTo(80, 1));
    expect(warnings[1].label, 'Salita ripida (oltre il 7%) per 80 m');
    expect(warnings[2].label, 'Fondo sconnesso (ghiaia, ciottoli) per 40 m');
    expect(warnings.where((w) => w.isHard), hasLength(2));
  });

  group('pendenze nel verso di marcia', () {
    // Profilo carrozzina manuale: salita fino al 7%, discesa fino al 10%.
    const manual = SlopeLimits(uphill: 7, downhill: 10);

    test('una discesa al 9% è accettata dal profilo manuale', () {
      final warnings = parseRouteWarnings({
        'steepness': extra([
          [0, 10, -3], // 7-10% in discesa, circa 100 m
          [10, 20, 0],
        ]),
      }, points, limits: manual);
      expect(warnings.map((w) => w.kind), [RouteWarningKind.moderateSlope]);
      final warning = warnings.single;
      expect(warning.meters, closeTo(100, 1));
      expect(warning.isHard, isFalse);
      expect(warning.overLimit, isFalse);
      expect(
        warning.label,
        'Pendenza fino al 10% (entro i tuoi limiti) per 100 m',
      );
    });

    test('una salita al 9% no', () {
      final warnings = parseRouteWarnings({
        'steepness': extra([
          [0, 10, 3], // 7-10% in salita, circa 100 m
          [10, 20, 0],
        ]),
      }, points, limits: manual);
      final warning = warnings.single;
      expect(warning.kind, RouteWarningKind.steepUp);
      expect(warning.meters, closeTo(100, 1));
      expect(warning.overLimit, isTrue);
      expect(warning.label, 'Salita oltre il tuo limite (7%) per 100 m');
    });

    test('con i limiti al contrario vale il contrario', () {
      const reversed = SlopeLimits(uphill: 10, downhill: 7);
      final down = parseRouteWarnings({
        'steepness': extra([
          [0, 10, -3],
        ]),
      }, points, limits: reversed).single;
      expect(down.kind, RouteWarningKind.steepDown);
      expect(down.label, 'Discesa oltre il tuo limite (7%) per 100 m');
      final up = parseRouteWarnings({
        'steepness': extra([
          [0, 10, 3],
        ]),
      }, points, limits: reversed).single;
      expect(up.kind, RouteWarningKind.moderateSlope);
      expect(up.overLimit, isFalse);
    });

    test('senza limiti personali i testi restano quelli di sempre', () {
      final warnings = parseRouteWarnings({
        'steepness': extra([
          [0, 10, -3],
          [10, 20, 2],
        ]),
      }, points);
      expect(warnings.map((w) => w.kind), [
        RouteWarningKind.steepDown,
        RouteWarningKind.moderateSlope,
      ]);
      expect(warnings.first.label, 'Discesa ripida (oltre il 7%) per 100 m');
      expect(warnings.first.overLimit, isFalse);
      expect(warnings.last.label, 'Pendenza del 4–6% per 100 m');
    });

    test('exceedsSlope confronta il valore più basso della classe', () {
      expect(exceedsSlope(3, manual), isTrue);
      expect(exceedsSlope(-3, manual), isFalse);
      expect(exceedsSlope(-4, manual), isTrue);
      expect(exceedsSlope(0, manual), isFalse);
      expect(exceedsSlope(4, const SlopeLimits(uphill: 10)), isTrue);
      expect(exceedsSlope(2, const SlopeLimits(uphill: 6)), isFalse);
      expect(exceedsSlope(5, const SlopeLimits(uphill: 15)), isTrue);
      expect(exceedsSlope(4, const SlopeLimits(uphill: 15)), isFalse);
      expect(exceedsSlope(2, const SlopeLimits(uphill: 3)), isTrue);
      expect(exceedsSlope(1, const SlopeLimits(uphill: 3)), isFalse);
    });

    test('steepnessLowerBound per tutte le classi', () {
      expect([for (var c = -5; c <= 5; c++) steepnessLowerBound(c)], [
        16, 10, 7, 4, 1, 0, 1, 4, 7, 10, 16, //
      ]);
    });
  });

  test('dati mancanti o malformati non producono avvisi', () {
    expect(parseRouteWarnings({}, points), isEmpty);
    expect(
      parseRouteWarnings({
        'steepness': {'values': 'boh'},
        'surface': extra([
          [0, 99, 3],
        ]),
      }, points),
      isEmpty,
    );
  });

  test('il punteggio scende con le difficoltà, anche senza posizione', () {
    // Circa 200 m: 10 m di gradini valgono 0, 30 m di fondo sconnesso 60.
    final route = RouteOption(
      points: points,
      distance: 200,
      duration: 160,
      steps: const [],
      index: 0,
    )..warnings = const [RouteWarning(RouteWarningKind.steps, 10)];
    expect(route.accessibilityScore, 95);
    expect(route.accessibility!.worst, 0);
    route.warnings = const [RouteWarning(RouteWarningKind.roughSurface, 30)];
    expect(route.accessibilityScore, 94);
    expect(route.accessibility!.worst, 60);
  });

  group('parseTerrainSpans', () {
    final extras = {
      'waytype': extra([
        [0, 2, 3],
        [2, 3, 8], // gradini, da 20 a 30 m
        [3, 20, 7],
      ]),
      'steepness': extra([
        [0, 5, 0],
        [5, 13, 4], // salita del 10-16%, da 50 a 130 m
        [13, 15, -2], // discesa del 4-7%, da 130 a 150 m
        [15, 20, 0],
      ]),
      'surface': extra([
        [0, 10, 3],
        [10, 12, 10], // ghiaia, da 100 a 120 m
        [12, 14, 5], // ciottoli, da 120 a 140 m
        [14, 20, 3],
      ]),
    };

    test('dà i tratti con la posizione in metri dalla partenza', () {
      final spans = parseTerrainSpans(extras, points);
      expect(spans.map((s) => s.kind), [
        TerrainKind.steps,
        TerrainKind.slope,
        TerrainKind.slope,
        TerrainKind.surface,
        TerrainKind.surface,
      ]);
      expect(spans[0].from, closeTo(20, 1));
      expect(spans[0].to, closeTo(30, 1));
      expect(spans[1].from, closeTo(50, 1));
      expect(spans[1].to, closeTo(130, 1));
      expect(spans[1].value, 4);
      expect(spans[2].from, closeTo(130, 1));
      expect(spans[2].to, closeTo(150, 1));
      expect(spans[2].value, -2);
      expect(spans[3].from, closeTo(100, 1));
      expect(spans[3].to, closeTo(120, 1));
      expect(spans[3].value, 10);
      expect(spans[4].value, 5);
      expect(spans[4].to, closeTo(140, 1));
      // Senza limiti personali nessuna pendenza è «oltre i limiti».
      expect(spans.any((s) => s.overLimit), isFalse);
      expect(roughSurfaceName(10), 'ghiaia');
      expect(roughSurfaceName(3), isNull);
    });

    test('oltre i limiti solo con i limiti della persona', () {
      final spans = parseTerrainSpans(
        extras,
        points,
        limits: const SlopeLimits(uphill: 7, downhill: 10),
      );
      final slopes = spans.where((s) => s.kind == TerrainKind.slope).toList();
      expect(slopes.first.overLimit, isTrue);
      expect(slopes.last.overLimit, isFalse);
    });

    test('dati mancanti, malformati o percorso troppo corto: nessun tratto', () {
      expect(parseTerrainSpans({}, points), isEmpty);
      expect(
        parseTerrainSpans({
          'steepness': {'values': 'boh'},
        }, points),
        isEmpty,
      );
      expect(parseTerrainSpans(extras, [points.first]), isEmpty);
    });

    test('un tratto si sposta di tanti metri', () {
      const span = TerrainSpan(TerrainKind.slope, 10, 30, value: 3);
      final moved = span.shifted(100);
      expect(moved.from, 110);
      expect(moved.to, 130);
      expect(moved.value, 3);
      expect(moved.length, 20);
    });
  });

  test('OpenRouteService riceve extra_info e i percorsi con gradini scendono '
      'in classifica', () async {
    Map<String, dynamic> feature(double distance, {bool steps = false}) => {
      'type': 'Feature',
      'geometry': {
        'type': 'LineString',
        'coordinates': [
          [10.2200, 45.5400],
          [10.2230, 45.5400],
          [10.2260, 45.5400],
        ],
      },
      'properties': {
        'summary': {'distance': distance, 'duration': distance},
        'segments': [],
        'extras': {
          'waytype': extra([
            [0, 2, steps ? 8 : 7],
          ]),
          'steepness': extra([
            [0, 2, 0],
          ]),
          'surface': extra([
            [0, 2, 3],
          ]),
        },
      },
    };
    Map<String, dynamic>? body;
    final client = MockClient((request) async {
      body = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({
          'type': 'FeatureCollection',
          'features': [feature(400, steps: true), feature(520)],
        }),
        200,
      );
    });
    final routes = await RoutingService(
      client: client,
      orsApiKey: 'k',
      valhallaAttributes: false,
    ).getRoutes(const LatLng(45.54, 10.22), const LatLng(45.54, 10.226), []);

    expect(body?['extra_info'], kOrsExtraInfo);
    expect(routes.first.distance, 520);
    expect(routes.first.hasTerrainData, isTrue);
    expect(routes.first.warnings, isEmpty);
    expect(routes.last.warnings.single.kind, RouteWarningKind.steps);
  });
}
