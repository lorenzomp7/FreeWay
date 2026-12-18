import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/route_option.dart';
import 'package:freeway/services/route_cost.dart';
import 'package:freeway/services/route_warnings.dart';
import 'package:freeway/services/routing_service.dart';
import 'package:freeway/services/valhalla_attributes.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

const start = LatLng(45.5400, 10.2200);
const end = LatLng(45.5400, 10.2260);

// 12 m di scale tra il secondo e il terzo punto (circa 117 m dalla partenza).
const points = [
  start,
  LatLng(45.54, 10.2215),
  LatLng(45.54, 10.221654),
  end,
];

Map<String, dynamic> trip(List<LatLng> shape, {double km = 0.47}) => {
  'legs': [
    {
      'shape': RoutingService.encodePolyline(shape, 6),
      'summary': {'length': km, 'time': 420.0},
      'maneuvers': [
        {
          'type': 1,
          'street_names': ['Via di prova'],
          'length': 0.47,
          'time': 420.0,
          'begin_shape_index': 0,
          'end_shape_index': shape.length - 1,
        },
        {
          'type': 4,
          'length': 0.0,
          'time': 0.0,
          'begin_shape_index': shape.length - 1,
          'end_shape_index': shape.length - 1,
        },
      ],
    },
  ],
  'summary': {'length': km, 'time': 420.0},
  'status': 0,
};

Map<String, dynamic> edge(String use, double km, {String surface = 'paved'}) =>
    {'use': use, 'length': km, 'surface': surface};

/// Tre tratti: 116,8 m di marciapiede, 12 m di [middle], il resto.
Map<String, dynamic> attributes({
  String use = 'steps',
  String surface = 'paved',
  double extra = 0,
}) => {
  'edges': [
    edge('footway', 0.1168),
    edge(use, 0.012 + extra, surface: surface),
    edge('footway', 0.3382),
  ],
};

class Calls {
  final paths = <String>[];
  final traces = <Map<String, dynamic>>[];
}

RoutingService service(
  Calls calls, {
  Object? trace,
  int traceStatus = 200,
  List<Duration>? pauses,
  List<LatLng> shape = points,
  Map<String, dynamic>? alternate,
}) {
  final client = MockClient((request) async {
    calls.paths.add(request.url.path);
    if (request.url.path == '/trace_attributes') {
      calls.traces.add(
        jsonDecode(request.url.queryParameters['json']!)
            as Map<String, dynamic>,
      );
      if (trace is Exception) throw trace;
      return http.Response(
        trace is String ? trace : jsonEncode(trace ?? attributes()),
        traceStatus,
      );
    }
    return http.Response(
      jsonEncode({
        'trip': trip(shape),
        if (alternate != null) 'alternates': [
          {'trip': alternate},
        ],
      }),
      200,
    );
  });
  return RoutingService(
    client: client,
    orsApiKey: '',
    sleep: (d) async => pauses?.add(d),
  );
}

void main() {
  test('encodePolyline e decodePolyline (precisione 6) si invertono', () {
    const route = [
      LatLng(45.5400, 10.2200),
      LatLng(45.5411, 10.2187),
      LatLng(-33.8688, 151.2093),
      LatLng(-12.5, -77.25),
      LatLng(0, -0.000001),
    ];
    final encoded = RoutingService.encodePolyline(route, 6);
    final decoded = RoutingService.decodePolyline(encoded, 6);
    expect(decoded, hasLength(route.length));
    for (var i = 0; i < route.length; i++) {
      expect(decoded[i].latitude, closeTo(route[i].latitude, 1e-6));
      expect(decoded[i].longitude, closeTo(route[i].longitude, 1e-6));
    }
  });

  test(
    'la richiesta trace_attributes è un GET con encoded_polyline, edge_walk, '
    'pedestrian wheelchair e solo use, surface, length',
    () async {
      final calls = Calls();
      await service(calls).getRoutes(start, end, const []);
      expect(calls.paths, ['/route', '/trace_attributes']);
      final request = calls.traces.single;
      expect(
        request['encoded_polyline'],
        RoutingService.encodePolyline(points, 6),
      );
      expect(request['shape_match'], 'edge_walk');
      expect(request['costing'], 'pedestrian');
      expect(request['costing_options']['pedestrian']['type'], 'wheelchair');
      expect(request['filters']['attributes'], [
        'edge.use',
        'edge.surface',
        'edge.length',
      ]);
      expect(request['filters']['action'], 'include');
    },
  );

  test('una scalinata (use=steps) diventa l\'avviso «Gradini o scale per 15 m»',
      () async {
    final route = (await service(Calls()).getRoutes(
      start,
      end,
      const [],
    )).single;
    final warning = route.warnings.single;
    expect(warning.kind, RouteWarningKind.steps);
    expect(warning.label, 'Gradini o scale per 15 m');
    final span = route.terrainSpans.single;
    expect(span.kind, TerrainKind.steps);
    expect(span.from, closeTo(116.8, 0.5));
    expect(span.to, closeTo(128.8, 0.5));
  });

  test('fondi gravel, dirt e paved_rough diventano «Fondo sconnesso»', () {
    final extras = valhallaExtras({
      'edges': [
        edge('footway', 0.1168, surface: 'gravel'),
        edge('footway', 0.012, surface: 'dirt'),
        edge('footway', 0.1, surface: 'paved_rough'),
        edge('footway', 0.2382),
      ],
    }, points);
    final warnings = parseRouteWarnings(extras, points);
    final rough = warnings.single;
    expect(rough.kind, RouteWarningKind.roughSurface);
    expect(rough.detail, 'ghiaia, sterrato, ciottoli');
    expect(rough.label, startsWith('Fondo sconnesso (ghiaia, sterrato'));
  });

  test('compacted, paved e paved_smooth non danno avvisi', () {
    for (final surface in ['compacted', 'paved', 'paved_smooth']) {
      final extras = valhallaExtras({
        'edges': [
          edge('footway', 0.2, surface: surface),
          edge('footway', 0.267, surface: surface),
        ],
      }, points);
      expect(parseRouteWarnings(extras, points), isEmpty, reason: surface);
    }
  });

  test('i codici dei fondi di Valhalla', () {
    expect(valhallaSurfaceCode('paved_smooth'), 3);
    expect(valhallaSurfaceCode('paved'), 1);
    expect(valhallaSurfaceCode('compacted'), 8);
    expect(valhallaSurfaceCode('paved_rough'), 5);
    expect(valhallaSurfaceCode('gravel'), 10);
    expect(valhallaSurfaceCode('dirt'), 11);
    expect(valhallaSurfaceCode('path'), 2);
    expect(valhallaSurfaceCode('impassable'), 2);
    expect(valhallaSurfaceCode('altro'), isNull);
    expect(valhallaSurfaceCode(null), isNull);
  });

  test('use=construction dà «Tratto in costruzione»; escalator conta come scale',
      () {
    final works = parseRouteWarnings(
      valhallaExtras(attributes(use: 'construction'), points),
      points,
    );
    expect(works.single.kind, RouteWarningKind.construction);
    expect(works.single.label, 'Tratto in costruzione per 15 m');

    final escalator = parseRouteWarnings(
      valhallaExtras(attributes(use: 'escalator'), points),
      points,
    );
    expect(escalator.single.kind, RouteWarningKind.steps);
    expect(valhallaWaytype('footway'), isNull);
  });

  test('le lunghezze dei tratti diventano indici di points anche se Valhalla '
      'misura qualche metro in più', () {
    // 5 m in più in fondo: le scale restano tra il secondo e il terzo punto.
    final extras = valhallaExtras(attributes(extra: 0.005), points);
    final values = (extras['waytype'] as Map)['values'] as List;
    expect(values, [
      [1, 2, 8],
    ]);
  });

  test('con il tratto precedente più lungo o più corto di 1 m e 3 m le scale '
      'restano sul tratto giusto', () {
    for (final delta in [-0.003, -0.001, 0.001, 0.003]) {
      final extras = valhallaExtras({
        'edges': [
          edge('footway', 0.1168 + delta),
          edge('steps', 0.012),
          edge('footway', 0.3382),
        ],
      }, points);
      expect(
        (extras['waytype'] as Map)['values'],
        [
          [1, 2, 8],
        ],
        reason: 'scarto di ${delta * 1000} m',
      );
    }
  });

  test('i confini che non coincidono coi vertici si agganciano al più vicino',
      () {
    const dense = [
      LatLng(45.54, 10.2200),
      LatLng(45.54, 10.2213),
      LatLng(45.54, 10.2226),
      LatLng(45.54, 10.2239),
      LatLng(45.54, 10.2252),
    ];
    final extras = valhallaExtras({
      'edges': [
        edge('footway', 0.14),
        edge('steps', 0.13),
        edge('footway', 0.14),
      ],
    }, dense);
    expect((extras['waytype'] as Map)['values'], [
      [1, 3, 8],
    ]);
  });

  test('tratti consecutivi con lo stesso codice si uniscono', () {
    final extras = valhallaExtras({
      'edges': [
        edge('steps', 0.1168),
        edge('steps', 0.012),
        edge('footway', 0.3382),
      ],
    }, points);
    expect((extras['waytype'] as Map)['values'], [
      [0, 2, 8],
    ]);
  });

  test('trace_attributes in errore: restano gli avvisi dalle manovre', () async {
    final cases = <String, (Object?, int)>{
      '500': (attributes(), 500),
      'JSON rotto': ('{non json', 200),
      'senza edges': ({'shape': 'x'}, 200),
      'edges vuoto': ({'edges': <Object>[]}, 200),
      'timeout': (TimeoutException('lento'), 200),
    };
    for (final entry in cases.entries) {
      final route = (await service(
        Calls(),
        trace: entry.value.$1,
        traceStatus: entry.value.$2,
      ).getRoutes(start, end, const [])).single;
      expect(route.provider, 'valhalla', reason: entry.key);
      expect(route.warnings, isEmpty, reason: entry.key);
      expect(route.terrainSpans, isEmpty, reason: entry.key);
    }
  });

  test('senza scale negli attributi ma con la manovra 40 resta l\'avviso',
      () async {
    final stairsTrip = trip(points);
    ((stairsTrip['legs'] as List).first as Map)['maneuvers'] = [
      {
        'type': 1,
        'length': 0.1168,
        'time': 100.0,
        'begin_shape_index': 0,
        'end_shape_index': 1,
      },
      {
        'type': RoutingService.valhallaStepsEnter,
        'length': 0.012,
        'time': 20.0,
        'begin_shape_index': 1,
        'end_shape_index': 2,
      },
      {
        'type': 4,
        'length': 0.0,
        'time': 0.0,
        'begin_shape_index': 3,
        'end_shape_index': 3,
      },
    ];
    final client = MockClient((request) async {
      if (request.url.path == '/trace_attributes') {
        return http.Response(
          jsonEncode(attributes(use: 'footway', surface: 'gravel', extra: 0)),
          200,
        );
      }
      return http.Response(jsonEncode({'trip': stairsTrip}), 200);
    });
    final route = (await RoutingService(
      client: client,
      orsApiKey: '',
      sleep: (_) async {},
    ).getRoutes(start, end, const [])).single;
    final kinds = route.warnings.map((w) => w.kind).toList();
    expect(kinds, contains(RouteWarningKind.steps));
    expect(kinds, contains(RouteWarningKind.roughSurface));
    expect(
      route.terrainSpans.where((s) => s.kind == TerrainKind.steps),
      hasLength(1),
    );
  });

  test('con gli attributi il percorso Valhalla resta «parziale», '
      'hasTerrainData falso, punteggio calcolato', () async {
    final route = (await service(Calls()).getRoutes(
      start,
      end,
      const [],
    )).single;
    expect(route.dataLevel, RouteDataLevel.partial);
    expect(route.hasTerrainData, isFalse);
    expect(route.accessibilityScore, isNotNull);
    expect(route.accessibilityScore, lessThan(100));
  });

  test('un indirizzo oltre 8000 caratteri non chiede trace_attributes',
      () async {
    // Un tracciato lungo con molte svolte: l'indirizzo supera 8000 caratteri.
    final long = [
      for (var i = 0; i < 2000; i++)
        LatLng(45.54 + (i.isEven ? 0.0004 : 0) + i * 0.00001, 10.22 + i * 0.0001),
    ];
    final url = Uri.https(kValhallaHost, '/trace_attributes', {
      'json': jsonEncode(RoutingService.valhallaTraceRequest(long)),
    });
    expect(
      url.toString().length,
      greaterThan(RoutingService.maxTraceUrlLength),
    );
    final calls = Calls();
    final route = (await service(
      calls,
      shape: long,
    ).getRoutes(long.first, long.last, const [])).single;
    expect(calls.paths, ['/route']);
    expect(route.provider, 'valhalla');
  });

  test('prima di ogni trace_attributes si aspetta 1 s', () async {
    final pauses = <Duration>[];
    final routes = await service(
      Calls(),
      pauses: pauses,
      alternate: trip(const [start, LatLng(45.5405, 10.223), end], km: 0.6),
    ).getRoutes(start, end, const []);
    expect(routes, hasLength(2));
    expect(pauses, const [Duration(seconds: 1), Duration(seconds: 1)]);
  });

  test('il tetto di 8 s conta anche la durata delle richieste e la pausa', () async {
    var now = DateTime(2026);
    final traces = <String>[];
    final client = MockClient((request) async {
      if (request.url.path == '/trace_attributes') {
        traces.add(request.url.path);
        now = now.add(const Duration(milliseconds: 6500));
        return http.Response(jsonEncode(attributes()), 200);
      }
      return http.Response(
        jsonEncode({
          'trip': trip(points),
          'alternates': [
            {'trip': trip(const [start, LatLng(45.5405, 10.223), end], km: 0.6)},
          ],
        }),
        200,
      );
    });
    final routes = await RoutingService(
      client: client,
      orsApiKey: '',
      sleep: (d) async => now = now.add(d),
      now: () => now,
    ).getRoutes(start, end, const []);
    expect(routes, hasLength(2));
    // Dopo 7,5 s (1 s di pausa + 6,5 s) non resta tempo per il secondo.
    expect(traces, hasLength(1));
  });

  test('con 1 s di tempo residuo dopo la pausa la seconda richiesta parte',
      () async {
    var now = DateTime(2026);
    final traces = <String>[];
    final client = MockClient((request) async {
      if (request.url.path == '/trace_attributes') {
        traces.add(request.url.path);
        now = now.add(const Duration(seconds: 5));
        return http.Response(jsonEncode(attributes()), 200);
      }
      return http.Response(
        jsonEncode({
          'trip': trip(points),
          'alternates': [
            {'trip': trip(const [start, LatLng(45.5405, 10.223), end], km: 0.6)},
          ],
        }),
        200,
      );
    });
    await RoutingService(
      client: client,
      orsApiKey: '',
      sleep: (d) async => now = now.add(d),
      now: () => now,
    ).getRoutes(start, end, const []);
    // 1 s di pausa + 5 s = 6 s: restano 2 s, tolta la pausa 1 s.
    expect(traces, hasLength(2));
  });

  test('con valhallaAttributes falso non chiede trace_attributes', () async {
    final calls = Calls();
    final client = MockClient((request) async {
      calls.paths.add(request.url.path);
      return http.Response(jsonEncode({'trip': trip(points)}), 200);
    });
    await RoutingService(
      client: client,
      orsApiKey: '',
      valhallaAttributes: false,
    ).getRoutes(start, end, const []);
    expect(calls.paths, ['/route']);
  });
}
