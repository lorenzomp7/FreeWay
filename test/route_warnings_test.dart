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
    ).getRoutes(const LatLng(45.54, 10.22), const LatLng(45.54, 10.226), []);

    expect(body?['extra_info'], kOrsExtraInfo);
    expect(body?['elevation'], isTrue);
    expect(routes.first.distance, 520);
    expect(routes.first.hasTerrainData, isTrue);
    expect(routes.first.warnings, isEmpty);
    expect(routes.last.warnings.single.kind, RouteWarningKind.steps);
  });

  group('segmenti degli avvisi (voce 7)', () {
    RouteWarning byKind(List<RouteWarning> list, RouteWarningKind kind) =>
        list.firstWhere((w) => w.kind == kind);

    test('gli avvisi conservano indici e distanza dalla partenza', () {
      final warnings = parseRouteWarnings({
        'steepness': extra([
          [0, 5, 0],
          [5, 13, 4],
          [13, 20, 0],
        ]),
      }, points);
      final segment = byKind(warnings, RouteWarningKind.steepUp).segments.single;
      expect(segment.fromIndex, 5);
      expect(segment.toIndex, 13);
      expect(segment.from, closeTo(50, 1));
      expect(segment.to, closeTo(130, 1));
      expect(segment.value, 4);
      expect(segment.meters, closeTo(80, 1));
    });

    test('un avviso su più tratti ha un segmento per tratto, in ordine', () {
      final warnings = parseRouteWarnings({
        'waytype': extra([
          [0, 2, 8],
          [2, 10, 3],
          [10, 12, 8],
          [12, 20, 3],
        ]),
      }, points);
      final steps = byKind(warnings, RouteWarningKind.steps);
      expect(steps.segments, hasLength(2));
      expect(steps.segments[0].from, closeTo(0, 1));
      expect(steps.segments[1].from, closeTo(100, 1));
      expect(steps.meters, closeTo(40, 1));
    });

    test('tratti contigui dello stesso avviso si uniscono', () {
      final warnings = parseRouteWarnings({
        'steepness': extra([
          [5, 8, 3],
          [8, 13, 4],
        ]),
      }, points);
      final up = byKind(warnings, RouteWarningKind.steepUp);
      expect(up.segments, hasLength(1));
      expect(up.segments.single.from, closeTo(50, 1));
      expect(up.segments.single.to, closeTo(130, 1));
      expect(up.segments.single.value, 4);
      expect(up.meters, closeTo(80, 1));
    });

    test('salita e discesa moderate non si uniscono', () {
      final warnings = parseRouteWarnings({
        'steepness': extra([
          [0, 4, 2],
          [4, 8, -2],
        ]),
      }, points);
      final moderate = byKind(warnings, RouteWarningKind.moderateSlope);
      expect(moderate.segments, hasLength(2));
      expect(moderate.segments[0].value, 2);
      expect(moderate.segments[1].value, -2);
    });

    test('i metri del totale non cambiano', () {
      final warnings = parseRouteWarnings({
        'waytype': extra([
          [0, 2, 3],
          [2, 3, 8],
          [3, 20, 7],
        ]),
        'steepness': extra([
          [0, 5, 0],
          [5, 13, 4],
          [13, 15, -2],
          [15, 20, 0],
        ]),
        'surface': extra([
          [0, 10, 3],
          [10, 12, 10],
          [12, 14, 5],
          [14, 20, 3],
        ]),
      }, points);
      expect(byKind(warnings, RouteWarningKind.steps).meters, closeTo(10, 0.5));
      expect(byKind(warnings, RouteWarningKind.steepUp).meters, closeTo(80, 1));
      expect(
        byKind(warnings, RouteWarningKind.roughSurface).meters,
        closeTo(40, 1),
      );
    });

    test('avviso sotto soglia: nessun segmento', () {
      final warnings = parseRouteWarnings({
        'steepness': extra([
          [0, 2, 2], // 20 m al 4-7%: sotto i 30 m
        ]),
      }, points);
      expect(warnings, isEmpty);
    });

    test('un avviso senza segmenti resta valido (cordoli, cantieri)', () {
      const kerb = RouteWarning(
        RouteWarningKind.highKerb,
        0,
        positions: [120],
      );
      expect(kerb.segments, isEmpty);
      expect(kerb.positions, [120]);
    });

    test('shifted sposta solo i segmenti, non le posizioni', () {
      final warnings = parseRouteWarnings({
        'steepness': extra([
          [5, 13, 4],
        ]),
      }, points);
      final up = byKind(warnings, RouteWarningKind.steepUp);
      final moved = up.shifted(500, 30);
      expect(moved.segments.single.fromIndex, 35);
      expect(moved.segments.single.toIndex, 43);
      expect(moved.segments.single.from, closeTo(550, 1));
      expect(moved.segments.single.to, closeTo(630, 1));
      expect(moved.meters, up.meters);

      const kerb = RouteWarning(
        RouteWarningKind.highKerb,
        0,
        positions: [120],
      );
      expect(kerb.shifted(500, 30).positions, [120]);
    });
  });

  group('etichette dei tratti (voce 7)', () {
    test('salita: «a 350 m: 40 m di salita al 7–10%»', () {
      const warning = RouteWarning(RouteWarningKind.steepUp, 40);
      const segment = WarningSegment(
        fromIndex: 1,
        toIndex: 5,
        from: 350,
        to: 390,
        value: 3,
      );
      expect(
        warningSegmentLabel(warning, segment),
        'a 350 m: 40 m di salita al 7–10%',
      );
      expect(
        warningSegmentSemantics(warning, segment),
        'Salita ripida a 350 m dalla partenza, per 40 m, dal 7 al 10%',
      );
    });

    test('discesa e classe più alta', () {
      const warning = RouteWarning(RouteWarningKind.steepDown, 60);
      const segment = WarningSegment(
        fromIndex: 0,
        toIndex: 3,
        from: 1200,
        to: 1260,
        value: -5,
      );
      expect(
        warningSegmentLabel(warning, segment),
        'a 1,2 km: 60 m di discesa oltre il 16%',
      );
      expect(
        warningSegmentSemantics(warning, segment),
        'Discesa ripida a 1,2 km dalla partenza, per 60 m, oltre il 16%',
      );
    });

    test('pendenza entro i limiti: salita o discesa dal segno', () {
      const warning = RouteWarning(RouteWarningKind.moderateSlope, 40);
      const up = WarningSegment(
        fromIndex: 0,
        toIndex: 2,
        from: 100,
        to: 140,
        value: 2,
      );
      const down = WarningSegment(
        fromIndex: 0,
        toIndex: 2,
        from: 100,
        to: 140,
        value: -2,
      );
      expect(
        warningSegmentLabel(warning, up),
        'a 100 m: 40 m di salita al 4–7%',
      );
      expect(
        warningSegmentLabel(warning, down),
        'a 100 m: 40 m di discesa al 4–7%',
      );
    });

    test('fondo sconnesso e gradini', () {
      const rough = RouteWarning(RouteWarningKind.roughSurface, 20);
      const gravel = WarningSegment(
        fromIndex: 0,
        toIndex: 2,
        from: 100,
        to: 120,
        value: 10,
      );
      expect(
        warningSegmentLabel(rough, gravel),
        'a 100 m: 20 m di fondo sconnesso (ghiaia)',
      );
      const steps = RouteWarning(RouteWarningKind.steps, 10);
      const stairs = WarningSegment(
        fromIndex: 0,
        toIndex: 1,
        from: 20,
        to: 30,
      );
      expect(
        warningSegmentLabel(steps, stairs),
        'a 20 m: 10 m di gradini o scale',
      );
      expect(
        warningSegmentSemantics(steps, stairs),
        'Gradini o scale a 20 m dalla partenza, per 10 m',
      );
    });

    test('lavori e lunghezze sopra il chilometro', () {
      const warning = RouteWarning(RouteWarningKind.construction, 1500);
      const segment = WarningSegment(
        fromIndex: 0,
        toIndex: 9,
        from: 0,
        to: 1500,
      );
      expect(
        warningSegmentLabel(warning, segment),
        'a 0 m: 1,5 km di tratto in costruzione',
      );
    });

    test('cordoli e cantieri hanno solo la posizione', () {
      const kerb = RouteWarning(
        RouteWarningKind.highKerb,
        0,
        detail: 'da scendere di 4 cm',
        count: 1,
        limit: '3 cm',
        positions: [120],
      );
      expect(warningPositionLabel(kerb, 120), 'a 120 m: cordolo da scendere di 4 cm');
      expect(
        warningPositionSemantics(kerb, 120),
        'Cordolo da scendere di 4 cm a 120 m dalla partenza',
      );
      const incident = RouteWarning(
        RouteWarningKind.roadIncident,
        0,
        count: 1,
        positions: [800],
      );
      expect(
        warningPositionLabel(incident, 800),
        'a 800 m: cantiere o chiusura stradale',
      );
    });

    test('warningPlaces ordina per distanza dalla partenza', () {
      const up = RouteWarning(
        RouteWarningKind.steepUp,
        40,
        segments: [
          WarningSegment(fromIndex: 0, toIndex: 4, from: 350, to: 390, value: 3),
        ],
      );
      const steps = RouteWarning(
        RouteWarningKind.steps,
        10,
        segments: [
          WarningSegment(fromIndex: 0, toIndex: 1, from: 100, to: 110),
        ],
      );
      const kerb = RouteWarning(
        RouteWarningKind.highKerb,
        0,
        detail: 'da salire di 5 cm',
        positions: [200],
      );
      final places = warningPlaces([up, steps, kerb]);
      expect(places.map((p) => p.along), [100, 200, 350]);
      expect(places.map((p) => p.warning.kind), [
        RouteWarningKind.steps,
        RouteWarningKind.highKerb,
        RouteWarningKind.steepUp,
      ]);
      expect(places.first.label, 'a 100 m: 10 m di gradini o scale');
    });
  });

  group('quote di OpenRouteService (voce 7)', () {
    Future<RouteOption> fetch(List<List<num>> coordinates) async {
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'type': 'FeatureCollection',
            'features': [
              {
                'type': 'Feature',
                'geometry': {'type': 'LineString', 'coordinates': coordinates},
                'properties': {
                  'summary': {'distance': 600, 'duration': 500},
                  'segments': [],
                  'extras': {
                    'waytype': extra([
                      [0, 2, 7],
                    ]),
                    'steepness': extra([
                      [0, 2, 0],
                    ]),
                    'surface': extra([
                      [0, 2, 3],
                    ]),
                  },
                },
              },
            ],
          }),
          200,
        );
      });
      final routes = await RoutingService(
        client: client,
        orsApiKey: 'k',
      ).getRoutes(const LatLng(45.54, 10.22), const LatLng(45.54, 10.226), []);
      return routes.first;
    }

    test('le quote si leggono se ci sono per ogni punto', () async {
      final route = await fetch([
        [10.2200, 45.5400, 100],
        [10.2230, 45.5400, 105.5],
        [10.2260, 45.5400, 103],
      ]);
      expect(route.points, hasLength(3));
      expect(route.elevations, [100, 105.5, 103]);
    });

    test('senza la terza coordinata la lista è vuota', () async {
      final route = await fetch([
        [10.2200, 45.5400],
        [10.2230, 45.5400],
        [10.2260, 45.5400],
      ]);
      expect(route.elevations, isEmpty);
    });

    test('con una quota mancante la lista è vuota', () async {
      final route = await fetch([
        [10.2200, 45.5400, 100],
        [10.2230, 45.5400],
        [10.2260, 45.5400, 103],
      ]);
      expect(route.elevations, isEmpty);
    });

    test('withPace conserva le quote', () async {
      final route = await fetch([
        [10.2200, 45.5400, 100],
        [10.2230, 45.5400, 105],
        [10.2260, 45.5400, 103],
      ]);
      expect(route.withPace(0.75).elevations, [100, 105, 103]);
    });
  });

  test('ORS riempie la copertura dei dati del percorso (voce 8)', () async {
    final client = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'type': 'FeatureCollection',
          'features': [
            {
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
                'summary': {'distance': 600, 'duration': 500},
                'segments': [],
                'extras': {
                  'surface': extra([
                    [0, 1, 0],
                    [1, 2, 3],
                  ]),
                },
              },
            },
          ],
        }),
        200,
      );
    });
    final route =
        (await RoutingService(client: client, orsApiKey: 'k').getRoutes(
          const LatLng(45.54, 10.22),
          const LatLng(45.54, 10.226),
          [],
        )).first;
    expect(route.dataCoverage!.surfacePercent, 50);
  });
}
