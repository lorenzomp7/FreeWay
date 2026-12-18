import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/disabled_parking.dart';
import 'package:freeway/models/obstacle.dart';
import 'package:freeway/models/route_option.dart';
import 'package:freeway/models/route_preferences.dart';
import 'package:freeway/models/travel_mode.dart';
import 'package:freeway/services/geo_utils.dart';
import 'package:freeway/services/route_cost.dart';
import 'package:freeway/services/routing_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'helpers/ors.dart';

const start = LatLng(45.5400, 10.2200);
const end = LatLng(45.5400, 10.2260);

/// Ostacolo sulla linea retta tra partenza e arrivo.
final obstacle = Obstacle(
  id: 'o1',
  position: const LatLng(45.5400, 10.2230),
  type: 'Gradino che rende impossibile il passaggio',
);

/// Risposta GeoJSON di OpenRouteService con un solo percorso.
Map<String, dynamic> orsResponse(List<List<double>> lngLat, double distance) {
  return {
    'type': 'FeatureCollection',
    'features': [
      {
        'type': 'Feature',
        'geometry': {'type': 'LineString', 'coordinates': lngLat},
        'properties': {
          'summary': {'distance': distance, 'duration': distance / 1.1},
          'segments': [
            {
              'distance': distance,
              'duration': distance / 1.1,
              'steps': [
                {
                  'distance': distance,
                  'duration': distance / 1.1,
                  'type': 11,
                  'instruction': 'Head east',
                  'name': 'Via Branze',
                  'way_points': [0, lngLat.length - 1],
                },
                {
                  'distance': 0,
                  'duration': 0,
                  'type': 10,
                  'instruction': 'Arrive',
                  'name': '-',
                  'way_points': [lngLat.length - 1, lngLat.length - 1],
                },
              ],
            },
          ],
        },
      },
    ],
  };
}

/// Percorso dritto con un punto ogni 8 m circa, che passa sopra l'ostacolo.
final straight = orsResponse([
  for (var i = 0; i <= 60; i++) [10.2200 + i * 0.0001, 45.5400],
], 470);

/// Percorso che passa un isolato più a nord.
final detour = orsResponse([
  [10.2200, 45.5400],
  [10.2200, 45.5410],
  [10.2230, 45.5410],
  [10.2260, 45.5410],
  [10.2260, 45.5400],
], 690);

void main() {
  group('parseOrsRoutes', () {
    test('converte geometria, distanze e manovre', () {
      final routes = RoutingService.parseOrsRoutes(straight);
      expect(routes, hasLength(1));
      final route = routes.single;
      expect(route.points.first, start);
      expect(route.points.last, end);
      expect(route.distance, 470);
      expect(route.steps.first.maneuverType, 'depart');
      expect(route.steps.first.instruction, 'depart||Via Branze');
      expect(route.steps.last.maneuverType, 'arrive');
      expect(route.steps.last.streetName, '');
      expect(route.steps.last.location, end);
    });

    test('ignora risposte senza percorsi', () {
      expect(RoutingService.parseOrsRoutes({'features': []}), isEmpty);
      expect(RoutingService.parseOrsRoutes({}), isEmpty);
    });
  });

  test('avoidPolygons crea un quadrato chiuso di circa 30 m', () {
    final polygons = RoutingService.avoidPolygons([obstacle]);
    expect(polygons['type'], 'MultiPolygon');
    final ring = (polygons['coordinates'] as List).single.single as List;
    expect(ring, hasLength(5));
    expect(ring.first, ring.last);
    final sw = LatLng(ring[0][1] as double, ring[0][0] as double);
    final se = LatLng(ring[1][1] as double, ring[1][0] as double);
    final ne = LatLng(ring[2][1] as double, ring[2][0] as double);
    expect(haversineDistance(sw, se), closeTo(30, 1));
    expect(haversineDistance(se, ne), closeTo(30, 1));
  });

  test('obstaclesNear esclude gli ostacoli lontani dal tragitto', () {
    final far = Obstacle(
      id: 'far',
      position: const LatLng(45.60, 10.30),
      type: 'Tratto con sassi/ghiaia',
    );
    final near = RoutingService.obstaclesNear(start, end, [far, obstacle]);
    expect(near.map((o) => o.id), ['o1']);
  });

  group('countObstaclesAlong', () {
    // Tratto dritto di circa 300 m con due soli vertici, come i rettilinei
    // di OpenRouteService e Valhalla.
    const a = LatLng(45.54, 10.22);
    const b = LatLng(45.54, 10.22385);
    const midLng = (10.22 + 10.22385) / 2;
    final dense = [
      for (var i = 0; i <= 30; i++) LatLng(45.54, 10.22 + i * 0.00385 / 30),
    ];
    Obstacle at(String id, double lat, double lng) =>
        Obstacle(id: id, position: LatLng(lat, lng), type: 'Gradino');

    test('conta un ostacolo a metà del tratto, a 5 m dalla linea', () {
      final near = at('near', 45.540045, midLng);
      expect(RoutingService.countObstaclesAlong(const [a, b], [near]), 1);
      expect(RoutingService.countObstaclesAlong(dense, [near]), 1);
    });

    test('non conta un ostacolo a 40 m dalla linea', () {
      final far = at('far', 45.540362, midLng);
      expect(RoutingService.countObstaclesAlong(const [a, b], [far]), 0);
      expect(RoutingService.countObstaclesAlong(dense, [far]), 0);
    });

    test('obstaclesAlong li mette in ordine lungo il percorso', () {
      // A circa 250 m e 50 m dalla partenza, passati al contrario.
      final later = at('later', 45.540045, 10.22321);
      final sooner = at('sooner', 45.540045, 10.220642);
      final hits = RoutingService.obstaclesAlong(const [a, b], [
        later,
        sooner,
      ]);
      expect(hits.map((h) => h.obstacle.id), ['sooner', 'later']);
      expect(hits.first.along, closeTo(50, 2));
      expect(hits.last.along, closeTo(250, 2));
      expect(hits.first.offset, closeTo(5, 0.5));
    });
  });

  group('getRoutes', () {
    test(
      'un ostacolo tra due vertici lontani conta nel punteggio',
      () async {
        // Due soli punti a circa 470 m: l'ostacolo è a metà, a 5 m.
        final twoPoints = orsResponse([
          [10.2200, 45.5400],
          [10.2260, 45.5400],
        ], 470);
        final client = MockClient(
          (request) async => http.Response(jsonEncode(twoPoints), 200),
        );
        final service = RoutingService(client: client, ors: testOrs(client));
        final between = Obstacle(
          id: 'between',
          position: const LatLng(45.540045, 10.2230),
          type: 'Gradino',
        );

        final routes = await service.getRoutes(start, end, [between]);

        final route = routes.single;
        expect(route.obstacleCount, 1);
        // Un pezzo di circa 19 m su 467 m vale 0: media 96, peggiore 0.
        expect(route.accessibilityScore, 96);
        expect(route.accessibility!.worst, 0);
        expect(route.obstaclesOnRoute.single.blocks, isTrue);
        expect(route.obstaclesOnRoute.single.obstacle.id, 'between');
        expect(route.obstaclesOnRoute.single.along, closeTo(235, 3));
      },
    );

    test(
      'con un account usa il server /ors/wheelchair e mai api.openrouteservice.org',
      () async {
        final requests = <Map<String, dynamic>>[];
        final client = MockClient((request) async {
          expect(request.url.host, 'api.test');
          expect(request.url.host, isNot('api.openrouteservice.org'));
          expect(request.url.path, '/ors/wheelchair');
          expect(request.headers['Authorization'], 'Bearer token-di-prova');
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          requests.add(body);
          final avoids = body['options']?['avoid_polygons'] != null;
          return http.Response(jsonEncode(avoids ? detour : straight), 200);
        });
        final service = RoutingService(client: client, ors: testOrs(client));

        final routes = await service.getRoutes(start, end, [obstacle]);

        expect(requests, hasLength(2));
        expect(
          requests.where((b) => b['alternative_routes'] != null),
          hasLength(1),
        );
        expect(routes, hasLength(2));
        expect(routes.first.obstacleCount, 0);
        expect(routes.first.distance, 690);
        expect(routes.first.label, 'Evita ostacoli');
        expect(routes.first.isRecommended, isTrue);
        expect(routes.last.obstacleCount, 1);
      },
    );

    test(
      'in sedia a rotelle non evita un ostacolo che si dice superabile',
      () async {
        var calls = 0;
        final client = MockClient((request) async {
          calls++;
          return http.Response(jsonEncode(straight), 200);
        });
        final service = RoutingService(client: client, ors: testOrs(client));
        final passable = Obstacle(
          id: 'o1',
          position: obstacle.position,
          type: obstacle.type,
          passYesBy: const ['a', 'b'],
          passNoBy: const ['c'],
        );

        final routes = await service.getRoutes(start, end, [passable]);

        expect(calls, 1);
        expect(routes.single.obstacleCount, 0);
      },
    );

    test('senza ostacoli vicini fa una sola richiesta', () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        return http.Response(jsonEncode(straight), 200);
      });
      final service = RoutingService(client: client, ors: testOrs(client));

      final routes = await service.getRoutes(start, end, []);

      expect(calls, 1);
      expect(routes.single.label, 'Consigliato');
    });

    test('se OpenRouteService fallisce ripiega su OSRM', () async {
      final hosts = <String>[];
      final client = MockClient((request) async {
        hosts.add(request.url.host);
        if (request.url.host == 'api.test') {
          return http.Response('{"error":"quota"}', 403);
        }
        return http.Response(jsonEncode(osrmResponse), 200);
      });
      final service = RoutingService(client: client, ors: testOrs(client));

      final routes = await service.getRoutes(start, end, []);

      // Quota finita: nessun secondo tentativo senza limiti su
      // OpenRouteService. Prima Valhalla (qui risponde senza percorsi), poi
      // OSRM pedonale.
      expect(
        hosts.where((h) => h == 'api.test'),
        hasLength(1),
      );
      expect(hosts, contains('valhalla1.openstreetmap.de'));
      expect(hosts.last, 'routing.openstreetmap.de');
      expect(routes.single.distance, 470);
      expect(routes.single.provider, 'osrm');
    });

    test('senza server non chiama openrouteservice', () async {
      final hosts = <String>[];
      final client = MockClient((request) async {
        hosts.add(request.url.host);
        return http.Response(jsonEncode(osrmResponse), 200);
      });
      final service = RoutingService(client: client);

      expect(service.usesWheelchairProfile, isFalse);
      await service.getRoutes(start, end, []);
      expect(hosts, isNot(contains('api.test')));
      expect(hosts, contains('routing.openstreetmap.de'));
    });

    test(
      'ospite: nessuna richiesta /ors, Valhalla poi OSRM come senza chiave',
      () async {
        final requests = <Uri>[];
        final client = MockClient((request) async {
          requests.add(request.url);
          return http.Response(jsonEncode(osrmResponse), 200);
        });
        final service = RoutingService(
          client: client,
          ors: testOrs(client, token: null),
        );

        final routes = await service.getRoutes(start, end, []);

        expect(requests.where((u) => u.path.startsWith('/ors/')), isEmpty);
        expect(requests.where((u) => u.host == 'api.test'), isEmpty);
        expect(requests.first.host, 'valhalla1.openstreetmap.de');
        expect(requests.last.host, 'routing.openstreetmap.de');
        expect(routes.single.provider, 'osrm');
      },
    );

    for (final status in [401, 403, 429, 503]) {
      test(
        'il server risponde $status: Valhalla senza secondo tentativo ORS',
        () async {
          final requests = <Uri>[];
          final client = MockClient((request) async {
            requests.add(request.url);
            if (request.url.host == 'api.test') {
              return http.Response('Tetto mensile raggiunto', status);
            }
            return http.Response(jsonEncode(osrmResponse), 200);
          });
          final service = RoutingService(client: client, ors: testOrs(client));

          final routes = await service.getRoutes(start, end, []);

          expect(requests.where((u) => u.host == 'api.test'), hasLength(1));
          expect(requests.map((u) => u.host), contains('valhalla1.openstreetmap.de'));
          expect(routes.single.provider, 'osrm');
        },
      );
    }

    test(
      '404 «nessun percorso» dal server: riprova senza limiti come prima',
      () async {
        final bodies = <Map<String, dynamic>>[];
        final client = MockClient((request) async {
          expect(request.url.path, '/ors/wheelchair');
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          bodies.add(body);
          if (body['options']?['profile_params'] != null) {
            return http.Response(
              '{"error":{"code":2009,"message":"Route could not be found"}}',
              404,
            );
          }
          return http.Response(jsonEncode(straight), 200);
        });
        final service = RoutingService(client: client, ors: testOrs(client));

        final routes = await service.getRoutes(start, end, []);

        expect(bodies, hasLength(2));
        expect(routes.single.ignoresPreferences, isTrue);
        expect(routes.single.provider, 'openrouteservice');
      },
    );

    test(
      'a piedi con un account: /ors/foot-walking; da ospite: OSRM pedonale',
      () async {
        final withAccount = <Uri>[];
        final client = MockClient((request) async {
          withAccount.add(request.url);
          return http.Response(jsonEncode(straight), 200);
        });
        await RoutingService(client: client, ors: testOrs(client)).getRoutes(
          start,
          end,
          [],
          mode: TravelMode.walking,
        );
        expect(withAccount.single.path, '/ors/foot-walking');

        final guest = <Uri>[];
        final guestClient = MockClient((request) async {
          guest.add(request.url);
          return http.Response(jsonEncode(osrmResponse), 200);
        });
        final routes = await RoutingService(
          client: guestClient,
          ors: testOrs(guestClient, token: null),
        ).getRoutes(start, end, [], mode: TravelMode.walking);
        expect(guest.single.host, 'routing.openstreetmap.de');
        expect(guest.where((u) => u.path.startsWith('/ors/')), isEmpty);
        expect(routes.single.provider, 'osrm');
      },
    );

    test('a piedi usa foot-walking e non chiede zone da evitare', () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode(straight), 200);
      });
      final service = RoutingService(client: client, ors: testOrs(client));

      final routes = await service.getRoutes(start, end, [
        obstacle,
      ], mode: TravelMode.walking);

      expect(requests, hasLength(1));
      expect(requests.single.url.path, '/ors/foot-walking');
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(body['options'], isNull);
      // L'ostacolo non viene evitato, ma resta contato sul percorso.
      expect(routes.single.obstacleCount, 1);
      expect(routes.single.label, 'Più veloce');
    });

    test('a piedi senza chiave usa OSRM senza deviazioni', () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        // Il server con il profilo pedonale: il server dimostrativo di
        // OSRM ha solo l'auto. A piedi Valhalla non serve.
        expect(request.url.host, 'routing.openstreetmap.de');
        expect(request.url.path, startsWith('/routed-foot/route/v1/foot/'));
        return http.Response(jsonEncode(osrmResponse), 200);
      });
      final service = RoutingService(client: client);

      final routes = await service.getRoutes(start, end, [
        obstacle,
      ], mode: TravelMode.walking);

      // Nessuna richiesta in più per girare intorno all'ostacolo.
      expect(calls, 1);
      expect(routes.single.label, 'Più veloce');
    });
  });

  group('livello dei dati', () {
    /// La stessa risposta di [straight] con i dati sul terreno (`extras`).
    Map<String, dynamic> withExtras(Map<String, dynamic> response) {
      final copy = jsonDecode(jsonEncode(response)) as Map<String, dynamic>;
      final feature = (copy['features'] as List).single as Map;
      (feature['properties'] as Map)['extras'] = <String, dynamic>{};
      return copy;
    }

    test('senza chiave e senza Valhalla il percorso OSRM non è verificato',
        () async {
      final client = MockClient((request) async {
        if (request.url.host == 'valhalla1.openstreetmap.de') {
          return http.Response('errore', 500);
        }
        return http.Response(jsonEncode(osrmResponse), 200);
      });
      final service = RoutingService(client: client);

      final route = (await service.getRoutes(start, end, [])).single;

      expect(route.provider, 'osrm');
      expect(route.dataLevel, RouteDataLevel.unverified);
      expect(route.accessibilityScore, isNull);
      expect(route.isRecommended, isFalse);
      expect(route.label, 'Da verificare');
      expect(route.providerName, 'OSRM');
    });

    test('un percorso OSRM non riceve mai 100, con o senza ostacoli',
        () async {
      final client = MockClient(
        (request) async => http.Response(jsonEncode(osrmResponse), 200),
      );
      final service = RoutingService(
        client: client,
        useValhalla: false,
      );
      for (final obstacles in [<Obstacle>[], [obstacle]]) {
        final routes = await service.getRoutes(start, end, obstacles);
        expect(routes, isNotEmpty);
        for (final route in routes) {
          expect(route.accessibilityScore, isNot(100));
          expect(route.accessibilityScore, isNull);
          expect(route.isRecommended, isFalse);
        }
      }
    });

    test('OpenRouteService: completi con i dati sul terreno, se no parziali',
        () async {
      for (final (response, level) in [
        (withExtras(straight), RouteDataLevel.complete),
        (straight, RouteDataLevel.partial),
      ]) {
        final client = MockClient(
          (request) async => http.Response(jsonEncode(response), 200),
        );
        final service = RoutingService(client: client, ors: testOrs(client));
        final route = (await service.getRoutes(start, end, [])).single;
        expect(route.dataLevel, level);
        expect(route.accessibilityScore, 100);
        expect(route.isRecommended, isTrue);
        expect(route.label, 'Consigliato');
      }
    });

    test('a piedi il livello dei dati non si classifica', () async {
      final client = MockClient(
        (request) async => http.Response(jsonEncode(osrmResponse), 200),
      );
      final service = RoutingService(client: client);
      final route = (await service.getRoutes(
        start,
        end,
        [],
        mode: TravelMode.walking,
      )).single;
      expect(route.dataLevel, isNull);
      expect(route.accessibilityScore, 100);
      expect(route.isRecommended, isTrue);
      expect(route.label, 'Più veloce');
    });

    test('dataLevelFor dipende dal servizio e dai dati sul terreno', () {
      RouteOption option(String provider, {bool terrain = false}) =>
          RouteOption(
              points: const [start, end],
              distance: 470,
              duration: 400,
              steps: const [],
              index: 0,
            )
            ..provider = provider
            ..hasTerrainData = terrain;
      expect(
        RoutingService.dataLevelFor(option('openrouteservice', terrain: true)),
        RouteDataLevel.complete,
      );
      expect(
        RoutingService.dataLevelFor(option('openrouteservice')),
        RouteDataLevel.partial,
      );
      expect(
        RoutingService.dataLevelFor(option('valhalla')),
        RouteDataLevel.partial,
      );
      expect(
        RoutingService.dataLevelFor(option('osrm')),
        RouteDataLevel.unverified,
      );
      expect(RouteDataLevel.unverified.label, 'non verificati');
      expect(option('valhalla').providerName, 'Valhalla (FOSSGIS)');
    });
  });

  group('corpo della richiesta a OpenRouteService', () {
    test('in sedia a rotelle: scale, zone da evitare e limiti', () {
      final body = RoutingService.orsRequestBody(
        const [start, end],
        alternatives: true,
        avoid: [obstacle],
        restrictions: const {'maximum_incline': 6},
        avoidFeatures: const ['steps'],
      );
      expect(body['coordinates'], [
        [start.longitude, start.latitude],
        [end.longitude, end.latitude],
      ]);
      expect(body['instructions'], isTrue);
      expect(body['alternative_routes'], isNotNull);
      final options = body['options'] as Map;
      expect(options['avoid_features'], ['steps']);
      expect(options['avoid_polygons'], RoutingService.avoidPolygons([obstacle]));
      expect(options['profile_params'], {
        'restrictions': {'maximum_incline': 6},
      });
    });

    test('a piedi: solo le scale, mai i limiti della carrozzina', () {
      expect(
        RoutingService.orsRequestBody(
          const [start, end],
          avoidFeatures: const ['steps'],
        )['options'],
        {
          'avoid_features': ['steps'],
        },
      );
      expect(
        RoutingService.orsRequestBody(const [start, end]),
        isNot(contains('options')),
      );
    });
  });

  test('solo «nessun percorso» è una risposta di OpenRouteService', () {
    expect(RoutingService.isOrsNoRoute(404, ''), isTrue);
    expect(
      RoutingService.isOrsNoRoute(400, '{"error":{"code":2010}}'),
      isTrue,
    );
    expect(
      RoutingService.isOrsNoRoute(400, '{"error":{"code":2009}}'),
      isTrue,
    );
    expect(RoutingService.isOrsNoRoute(403, '{"error":"quota"}'), isFalse);
    expect(RoutingService.isOrsNoRoute(500, 'errore'), isFalse);
    expect(
      RoutingService.isOrsNoRoute(400, '{"error":{"code":2003}}'),
      isFalse,
    );
  });

  test('con un errore 500 di OpenRouteService si passa a Valhalla', () async {
    final hosts = <String>[];
    final client = MockClient((request) async {
      hosts.add(request.url.host);
      if (request.url.host == 'api.test') {
        return http.Response('errore', 500);
      }
      return http.Response(jsonEncode(osrmResponse), 200);
    });
    final service = RoutingService(client: client, ors: testOrs(client));
    await service.getRoutes(start, end, [obstacle]);
    // Due richieste in parallelo (con le alternative e con le zone da
    // evitare), nessun ripiego senza limiti.
    expect(
      hosts.where((h) => h == 'api.test'),
      hasLength(2),
    );
    expect(hosts, contains('valhalla1.openstreetmap.de'));
  });

  group('etichette in sedia a rotelle', () {
    RouteOption option(double distance, {List<RouteWarning> warnings = const []}) =>
        RouteOption(
            points: const [start, end],
            distance: distance,
            duration: distance,
            steps: const [],
            index: 0,
          )
          ..dataLevel = RouteDataLevel.complete
          ..warnings = warnings;

    test('si possono ricalcolare dopo un avviso arrivato dopo', () {
      final routes = [option(500), option(520)];
      RoutingService.labelWheelchairRoutes(routes);
      expect(routes.first.label, 'Consigliato');
      expect(routes.first.isRecommended, isTrue);
      expect(routes.last.label, 'Alternativa 2');

      routes.first.warnings = const [
        RouteWarning(RouteWarningKind.highKerb, 0, count: 1, limit: '3 cm'),
      ];
      RoutingService.labelWheelchairRoutes(routes);
      expect(routes.first.label, 'Oltre i limiti');
      expect(routes.first.isRecommended, isFalse);
      expect(routes.last.isRecommended, isFalse);
    });

    test('dopo il primo, «Evita ostacoli» se ne ha meno che bloccano', () {
      // Il primo ha un ostacolo che blocca ma dati verificati; il secondo
      // nessuno ma dati non verificati: costa di più (fascia) e lo dice.
      final blocked = option(500)..blockingCount = 1;
      final unverified = option(400)..dataLevel = RouteDataLevel.unverified;
      final routes = [blocked, unverified];
      RoutingService.labelWheelchairRoutes(routes);
      expect(blocked.label, 'Consigliato');
      expect(blocked.isRecommended, isTrue);
      expect(unverified.label, 'Evita ostacoli');
      expect(unverified.isRecommended, isFalse);
      // Senza meno ostacoli il più corto resta «Più corto».
      final shorter = [option(500), option(400)];
      RoutingService.labelWheelchairRoutes(shorter);
      expect(shorter.last.label, 'Più corto');
    });

    test('in auto il primo oltre i limiti non è consigliato', () {
      final routes = [
        option(900, warnings: const [
          RouteWarning(RouteWarningKind.steepUp, 40, limit: '7%'),
        ]),
        option(950),
      ];
      RoutingService.labelCarRoutes(routes);
      expect(routes.first.label, 'Oltre i limiti');
      expect(routes.first.isRecommended, isFalse);
      expect(routes.last.label, 'Altro parcheggio');
    });
  });

  group('limiti di pendenza e scale', () {
    /// Profilo carrozzina manuale: salita fino al 7%, discesa fino al 10%.
    const manual = RoutePreferences(
      maxUphill: MaxIncline.seven,
      maxDownhill: MaxIncline.ten,
    );

    /// Un percorso di circa 470 m con una sola classe di pendenza
    /// (positiva in salita, negativa in discesa).
    Map<String, dynamic> feature(double distance, int steepness) => {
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
          'steepness': {
            'values': [
              [0, 2, steepness],
            ],
          },
        },
      },
    };

    MockClient orsWith(List<Map<String, dynamic>> features) => MockClient(
      (request) async => http.Response(
        jsonEncode({'type': 'FeatureCollection', 'features': features}),
        200,
      ),
    );

    test('la discesa al 9% passa davanti a una salita al 9% più corta',
        () async {
      final client = orsWith([feature(600, -3), feature(500, 3)]);
      final service = RoutingService(
        client: client,
        ors: testOrs(client),
      );
      final routes = await service.getRoutes(
        start,
        end,
        [],
        preferences: manual,
      );
      expect(routes, hasLength(2));
      expect(routes.first.distance, 600);
      expect(routes.first.exceedsLimits, isFalse);
      expect(routes.first.isRecommended, isTrue);
      expect(routes.first.label, 'Consigliato');
      expect(
        routes.first.warnings.single.kind,
        RouteWarningKind.moderateSlope,
      );
      expect(routes.last.distance, 500);
      expect(routes.last.exceedsLimits, isTrue);
      expect(routes.last.warnings.single.kind, RouteWarningKind.steepUp);
      expect(
        routes.last.warnings.single.label,
        'Salita oltre il tuo limite (7%) per 470 m',
      );
    });

    test('se tutti superano i limiti si mostrano, senza consigliarli',
        () async {
      final client = orsWith([feature(500, 3)]);
      final service = RoutingService(
        client: client,
        ors: testOrs(client),
      );
      final route = (await service.getRoutes(
        start,
        end,
        [],
        preferences: manual,
      )).single;
      expect(route.isRecommended, isFalse);
      expect(route.label, 'Oltre i limiti');
      expect(route.ignoresPreferences, isFalse);
    });

    test('a piedi «Evita scale» usa foot-walking senza i limiti', () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode(straight), 200);
      });
      final service = RoutingService(client: client, ors: testOrs(client));
      final routes = await service.getRoutes(
        start,
        end,
        [],
        mode: TravelMode.walking,
        preferences: const RoutePreferences(avoidStepsOnFoot: true),
      );
      expect(requests.single.url.path, '/ors/foot-walking');
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(body['options'], {
        'avoid_features': ['steps'],
      });
      expect(routes.single.ignoresPreferences, isFalse);
    });

    test('a piedi, se non c\'è un percorso senza scale, lo dice', () async {
      final bodies = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        bodies.add(body);
        if (body['options'] != null) {
          return http.Response('{"error":{"code":2009}}', 404);
        }
        return http.Response(jsonEncode(straight), 200);
      });
      final service = RoutingService(client: client, ors: testOrs(client));
      final routes = await service.getRoutes(
        start,
        end,
        [],
        mode: TravelMode.walking,
        preferences: const RoutePreferences(avoidStepsOnFoot: true),
      );
      expect(bodies, hasLength(2));
      expect(bodies.last['options'], isNull);
      expect(routes.single.ignoresPreferences, isTrue);
    });

    test('a piedi senza chiave OSRM non sa evitare le scale e lo dice',
        () async {
      final client = MockClient(
        (request) async => http.Response(jsonEncode(osrmResponse), 200),
      );
      final service = RoutingService(client: client);
      final withSteps = await service.getRoutes(
        start,
        end,
        [],
        mode: TravelMode.walking,
        preferences: const RoutePreferences(avoidStepsOnFoot: true),
      );
      expect(withSteps.single.provider, 'osrm');
      expect(withSteps.single.ignoresPreferences, isTrue);
      final plain = await service.getRoutes(
        start,
        end,
        [],
        mode: TravelMode.walking,
      );
      expect(plain.single.ignoresPreferences, isFalse);
    });
  });

  group('costo unico', () {
    /// Un percorso di OpenRouteService sullo stesso tracciato di circa
    /// 467 m, con distanza, durata e dati sul terreno dati.
    Map<String, dynamic> feature(
      double distance,
      double duration,
      Map<String, dynamic> extras,
    ) => {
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
        'summary': {'distance': distance, 'duration': duration},
        'segments': [],
        'extras': extras,
      },
    };
    Map<String, dynamic> waytype(int code) => {
      'waytype': {
        'values': [
          [0, 2, code],
        ],
      },
    };
    RoutingService serviceWith(List<Map<String, dynamic>> features) {
      final client = MockClient(
            (request) async => http.Response(
              jsonEncode({'type': 'FeatureCollection', 'features': features}),
              200,
            ),
          );
      return RoutingService(client: client, ors: testOrs(client));
    }

    test('400 m con lavori battono 3 km senza difficoltà', () async {
      // Prima: 3 km senza ostacoli vinceva per numero di avvisi gravi.
      // Adesso: 400 s + 900 s di lavori + 600 s di tratto peggiore (20%)
      // contro 3000 s.
      final routes = await serviceWith([
        feature(3000, 3000, waytype(7)),
        feature(400, 400, waytype(10)),
      ]).getRoutes(start, end, []);
      expect(routes, hasLength(2));
      expect(routes.first.distance, 400);
      expect(routes.first.warnings.single.kind, RouteWarningKind.construction);
      expect(routes.first.cost.total, 1900);
      expect(routes.first.label, 'Consigliato');
      expect(routes.first.isRecommended, isTrue);
      expect(routes.last.distance, 3000);
      expect(routes.last.cost.total, 3000);
      expect(routes.last.label, 'Alternativa 2');
    });

    test('con la velocità lenta l\'ordine segue il costo dopo il passo',
        () async {
      // A: 500 s e 467 m di ghiaia (467 s); B: 900 s senza difficoltà.
      final features = [
        feature(500, 500, {
          'surface': {
            'values': [
              [0, 2, 10],
            ],
          },
        }),
        feature(900, 900, waytype(7)),
      ];
      final normal = await serviceWith(features).getRoutes(start, end, []);
      expect(normal.first.distance, 900);
      expect(normal.first.cost.total, 900);
      expect(normal.last.cost.total, 967);

      // Con il passo lento i tempi crescono di un terzo, la ghiaia no:
      // 667 + 467 = 1134 contro 1200.
      final slow = await serviceWith(features).getRoutes(
        start,
        end,
        [],
        preferences: const RoutePreferences(pace: TravelPace.slow),
      );
      expect(slow.first.distance, 500);
      expect(slow.first.cost.total, 1134);
      expect(slow.first.label, 'Consigliato');
      expect(slow.last.distance, 900);
      expect(slow.last.cost.total, 1200);
    });
  });

  group('cambio di velocità', () {
    const parking = DisabledParking(
      id: 'node/1',
      position: LatLng(45.5402, 10.2255),
    );

    /// A: 500 m in 500 s con 467 m di ghiaia (467 s); B: 900 m in 900 s
    /// senza difficoltà. Al passo normale B costa 900 e A 967.
    (RouteOption, RouteOption) pair() {
      RouteOption make(double meters, List<RouteWarning> warnings) =>
          RouteOption(
              points: const [start, end],
              distance: meters,
              duration: meters,
              steps: const [],
              index: 0,
            )
            ..dataLevel = RouteDataLevel.complete
            ..warnings = warnings;
      return (
        make(500, const [RouteWarning(RouteWarningKind.roughSurface, 467)]),
        make(900, const []),
      );
    }

    test('in sedia a rotelle riordina e tiene scelto lo stesso percorso', () {
      final (a, b) = pair();
      final routes = [b, a];
      RoutingService.labelWheelchairRoutes(routes);
      expect(b.cost.total, 900);
      expect(a.cost.total, 967);

      // Passo lento: 667 + 467 = 1134 contro 1200.
      final (slow, selected) = RoutingService.withPaceRanked(
        routes,
        0.75,
        mode: TravelMode.wheelchair,
        selected: 1,
      );
      expect(slow.map((r) => r.distance), [500, 900]);
      expect(selected, 0);
      expect(slow[selected].distance, 500);
      expect(slow.first.cost.total, 1134);
      expect(slow.last.cost.total, 1200);
      expect(slow.first.label, 'Consigliato');
      expect(slow.first.isRecommended, isTrue);
      expect(slow.last.isRecommended, isFalse);
    });

    test('un cordolo arrivato dopo non fa scendere il percorso', () {
      // Come un nuovo calcolo: il costo si confronta senza i cordoli, che
      // poi tolgono solo «Consigliato» (D6).
      final (a, b) = pair();
      a.warnings = const [
        RouteWarning(RouteWarningKind.roughSurface, 467),
        RouteWarning(
          RouteWarningKind.highKerb,
          0,
          count: 1,
          limit: '3 cm',
          positions: [100],
        ),
      ];
      final kerbWarnings = a.warnings;
      expect(a.exceedsLimits, isTrue);
      // Con il cordolo nel costo A sarebbe nella fascia «oltre i limiti».
      expect(a.withPace(0.75).cost.tier, 1);

      // Passo lento: senza cordoli A 667 + 467 = 1134, B 1200.
      final (slow, selected) = RoutingService.withPaceRanked(
        [a, b],
        0.75,
        mode: TravelMode.wheelchair,
        selected: 1,
      );
      expect(slow.map((r) => r.distance), [500, 900]);
      expect(selected, 1);
      expect(slow.first.warnings, same(kerbWarnings));
      expect(slow.first.label, 'Oltre i limiti');
      expect(slow.first.isRecommended, isFalse);
      expect(slow.last.label, 'Alternativa 2');
      expect(slow.last.isRecommended, isFalse);
    });

    test('«Meno traffico» resta dopo il cambio di velocità', () {
      RouteOption make(double meters, List<RouteWarning> warnings) =>
          RouteOption(
              points: const [start, end],
              distance: meters,
              duration: meters,
              steps: const [],
              index: 0,
            )
            ..dataLevel = RouteDataLevel.complete
            ..warnings = warnings;
      // A: 600 s con 4 punti trafficati (180 s); B: 650 s tranquillo. Il
      // nuovo calcolo ordina A prima di B senza traffico, poi il traffico
      // mette davanti B («Meno traffico»).
      final busy = make(600, const [
        RouteWarning(RouteWarningKind.busyRoad, 0, count: 4),
      ]);
      final calm = make(650, const []);
      final (slow, selected) = RoutingService.withPaceRanked(
        [calm, busy],
        0.75,
        mode: TravelMode.wheelchair,
      );
      // Passo lento: A 800 + 180 = 980, B 867.
      expect(slow.map((r) => r.distance), [650, 600]);
      expect(selected, 0);
      expect(slow.first.cost.total, 867);
      expect(slow.last.cost.total, 980);
      expect(slow.first.label, 'Meno traffico');
      expect(slow.first.isRecommended, isTrue);
      expect(slow.last.label, 'Alternativa');
      expect(slow.last.isRecommended, isFalse);
    });

    test('a piedi l\'ordine resta quello di prima', () {
      final (a, b) = pair();
      final (slow, selected) = RoutingService.withPaceRanked(
        [b, a],
        0.75,
        mode: TravelMode.walking,
        selected: 1,
      );
      expect(slow.map((r) => r.distance), [900, 500]);
      expect(selected, 1);
      expect(slow.first.duration, 1200);
    });

    test('in auto riordina solo con i parcheggi', () {
      final (a, b) = pair();
      a.parking = parking;
      b.parking = parking;
      final (slow, selected) = RoutingService.withPaceRanked(
        [b, a],
        0.75,
        mode: TravelMode.car,
      );
      expect(slow.map((r) => r.distance), [500, 900]);
      expect(selected, 1);
      expect(slow.first.label, 'Consigliato');
      expect(slow.last.label, 'Altro parcheggio');

      // Senza parcheggi («In auto») niente costo da confrontare.
      final (c, d) = pair();
      d.label = 'In auto';
      c.label = 'Alternativa';
      final (plain, _) = RoutingService.withPaceRanked(
        [d, c],
        0.75,
        mode: TravelMode.car,
      );
      expect(plain.map((r) => r.label), ['In auto', 'Alternativa']);
    });
  });

  group('tappe intermedie', () {
    RouteStep step(String type, String street) => RouteStep(
          instruction: '$type||$street',
          location: start,
          maneuverType: type,
          modifier: '',
          streetName: street,
        );

    test("l'arrivo a una tappa diventa \"Hai raggiunto la tappa\"", () {
      final legs = [
        [step('depart', 'Via A'), step('turn', 'Via B'), step('arrive', 'Via B')],
        [step('depart', 'Via B'), step('arrive', 'Via C')],
      ];
      final joined = RoutingService.joinLegs(legs, keepStops: true);
      expect(joined.map((s) => s.maneuverType),
          ['depart', 'turn', 'stop', 'continue', 'arrive']);
      final detour = RoutingService.joinLegs(legs, keepStops: false);
      expect(detour.map((s) => s.maneuverType),
          ['depart', 'turn', 'continue', 'arrive']);
    });

    test('OpenRouteService riceve le tappe e non chiede alternative', () async {
      final bodies = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response(jsonEncode(straight), 200);
      });
      final service = RoutingService(client: client, ors: testOrs(client));
      const stop = LatLng(45.5402, 10.2230);
      await service.getRoutes(start, end, [], via: [stop]);
      expect(bodies.single['coordinates'], [
        [start.longitude, start.latitude],
        [stop.longitude, stop.latitude],
        [end.longitude, end.latitude],
      ]);
      expect(bodies.single['alternative_routes'], isNull);
    });
  });

  group('gravità degli ostacoli', () {
    const signage = 'Mancanza di segnaletica adeguata';
    const potholes = 'Buche o pavimentazione accidentata';

    /// Client che conta le richieste a OpenRouteService e risponde con il
    /// percorso dritto o, se ci sono zone da evitare, con [detour].
    (MockClient, List<Map<String, dynamic>>) orsClient() {
      final bodies = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        bodies.add(body);
        final avoids = body['options']?['avoid_polygons'] != null;
        return http.Response(jsonEncode(avoids ? detour : straight), 200);
      });
      return (client, bodies);
    }

    test('un ostacolo «informa» non si evita ma si conta', () async {
      final (client, bodies) = orsClient();
      final service = RoutingService(client: client, ors: testOrs(client));
      final sign = Obstacle(id: 's', position: obstacle.position, type: signage);

      final route = (await service.getRoutes(start, end, [sign])).single;

      expect(bodies, hasLength(1));
      // Limiti e scale sì (N°6, N°48), zone da evitare no.
      final options = bodies.single['options'] as Map;
      expect(options.containsKey('avoid_polygons'), isFalse);
      expect(options['avoid_features'], ['steps']);
      expect(options['profile_params']['restrictions'], isA<Map>());
      expect(route.obstacleCount, 1);
      expect(route.blockingCount, 0);
      expect(route.obstaclesOnRoute.single.obstacle.id, 's');
      expect(route.label, 'Consigliato');
      // Un ostacolo «informa» vale 90 su un pezzo di 8 m: media 100.
      expect(route.accessibilityScore, 100);
      expect(route.accessibility!.worst, 90);
    });

    test('con uno «blocca» il percorso lo evita', () async {
      final (client, bodies) = orsClient();
      final service = RoutingService(client: client, ors: testOrs(client));

      final routes = await service.getRoutes(start, end, [obstacle]);

      expect(bodies, hasLength(2));
      expect(routes.first.blockingCount, 0);
      expect(routes.first.label, 'Evita ostacoli');
      expect(routes.last.blockingCount, 1);
      expect(routes.last.accessibilityScore, 98);
      expect(routes.last.accessibility!.worst, 0);
    });

    test('buche segnalate come «blocca» si evitano', () async {
      final (client, bodies) = orsClient();
      final service = RoutingService(client: client, ors: testOrs(client));
      final blocked = Obstacle(
        id: 'b',
        position: obstacle.position,
        type: potholes,
        reportedImpact: ObstacleImpact.blocks,
      );

      final routes = await service.getRoutes(start, end, [blocked]);

      expect(bodies, hasLength(2));
      expect(routes.first.label, 'Evita ostacoli');
      expect(routes.last.blockingCount, 1);
    });

    test('chi toglie i gradini dall\'elenco non li evita più', () async {
      final (client, bodies) = orsClient();
      final service = RoutingService(client: client, ors: testOrs(client));

      final route = (await service.getRoutes(
        start,
        end,
        [obstacle],
        preferences: const RoutePreferences(blockingTypes: <String>{}),
      )).single;

      expect(bodies, hasLength(1));
      final options = bodies.single['options'] as Map;
      expect(options.containsKey('avoid_polygons'), isFalse);
      expect(options['avoid_features'], ['steps']);
      expect(options['profile_params']['restrictions'], isA<Map>());
      expect(route.obstacleCount, 1);
      expect(route.blockingCount, 0);
      // Si passa, ma rallenta: 50 su un pezzo di 8 m.
      expect(route.accessibilityScore, 99);
      expect(route.accessibility!.worst, 50);
    });

    test('le buche si evitano solo se sono nell\'elenco', () async {
      final pothole = Obstacle(
        id: 'p',
        position: obstacle.position,
        type: potholes,
      );
      for (final (types, requests, blocking) in [
        (kDefaultBlockingTypes, 1, 0),
        ({...kDefaultBlockingTypes, potholes}, 2, 1),
      ]) {
        final (client, bodies) = orsClient();
        final service = RoutingService(client: client, ors: testOrs(client));
        final routes = await service.getRoutes(
          start,
          end,
          [pothole],
          preferences: RoutePreferences(blockingTypes: types),
        );
        expect(bodies, hasLength(requests));
        expect(routes.last.obstacleCount, 1);
        expect(routes.last.blockingCount, blocking);
      }
    });

    test('OSRM non cerca deviazioni per un solo ostacolo «informa»', () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        return http.Response(jsonEncode(osrmResponse), 200);
      });
      final service = RoutingService(
        client: client,
        useValhalla: false,
      );
      final sign = Obstacle(
        id: 's',
        position: const LatLng(45.540045, 10.2230),
        type: signage,
      );

      final route = (await service.getRoutes(start, end, [sign])).single;

      expect(calls, 1);
      expect(route.obstacleCount, 1);
      expect(route.blockingCount, 0);
    });

    test('OpenRouteService riceve al massimo 100 zone, le più vicine', () async {
      // 150 gradini a nord del punto medio, uno ogni 2 m.
      final many = [
        for (var i = 0; i < 150; i++)
          Obstacle(
            id: 'g${i.toString().padLeft(3, '0')}',
            position: LatLng(45.54 + i * 2 / 110540, 10.223),
            type: 'Gradino che rende impossibile il passaggio',
          ),
      ];
      final (client, bodies) = orsClient();
      final service = RoutingService(client: client, ors: testOrs(client));

      await service.getRoutes(start, end, many);

      final avoiding = bodies.singleWhere(
        (b) => b['options']?['avoid_polygons'] != null,
      );
      final polygons =
          avoiding['options']['avoid_polygons']['coordinates'] as List;
      expect(polygons, hasLength(RoutingService.maxAvoidedObstacles));
      // Il centro dei quadrati: tutti entro i primi 100 gradini (≤ 198 m).
      for (final polygon in polygons) {
        final ring = (polygon as List).single as List;
        final south = (ring[0] as List)[1] as double;
        final north = (ring[2] as List)[1] as double;
        final center = (south + north) / 2;
        expect(center, lessThan(45.54 + 199 / 110540));
      }
    });

    test('ogni ostacolo sul percorso dice se blocca', () async {
      final pothole = Obstacle(
        id: 'p',
        position: const LatLng(45.5400, 10.2215),
        type: potholes,
      );
      final (client, _) = orsClient();
      final service = RoutingService(client: client, ors: testOrs(client));

      // In sedia a rotelle: il gradino è nell'elenco predefinito, le buche
      // no.
      final routes = await service.getRoutes(start, end, [obstacle, pothole]);
      final both = routes.singleWhere((r) => r.obstacleCount == 2);
      final blocks = {
        for (final hit in both.obstaclesOnRoute) hit.obstacle.id: hit.blocks,
      };
      expect(blocks, {'o1': true, 'p': false});
      expect(both.blockingCount, 1);

      // A piedi blocca solo chi ha gravità «blocca», ma contano tutti.
      final walk = (await service.getRoutes(
        start,
        end,
        [obstacle, pothole],
        mode: TravelMode.walking,
      )).single;
      final onFoot = {
        for (final hit in walk.obstaclesOnRoute) hit.obstacle.id: hit.blocks,
      };
      expect(onFoot, {'o1': true, 'p': false});
      expect(walk.blockingCount, 2);
    });

    test('RouteOption.withPace copia gli ostacoli che bloccano', () {
      final route = RouteOption(
        points: const [start, end],
        distance: 470,
        duration: 400,
        steps: const [],
        index: 0,
      )
        ..obstacleCount = 3
        ..blockingCount = 2
        ..terrainSpans = const [
          TerrainSpan(TerrainKind.slope, 0, 100, value: 3),
        ];
      final slow = route.withPace(0.75);
      expect(slow.obstacleCount, 3);
      expect(slow.blockingCount, 2);
      expect(slow.terrainSpans, same(route.terrainSpans));
      // Su circa 467 m (24 pezzi da 19,47 m) la salita al 7-10% sui primi
      // 100 m tocca 6 pezzi (116,8 m) a 65: media 91,25. I due ostacoli
      // senza posizione tolgono 40 m a 0 (40 × 100 / 467,3 = 8,56): 82,69.
      expect(slow.accessibilityScore, 83);
      expect(slow.accessibility!.worst, 0);
      // Il tempo (e quindi il costo) cambia con la velocità.
      expect(slow.duration, closeTo(533.3, 0.1));
      expect(slow.cost.moveSeconds, greaterThan(route.cost.moveSeconds));
    });
  });

  group('selectAvoided', () {
    const step = 'Gradino che rende impossibile il passaggio';
    const potholes = 'Buche o pavimentazione accidentata';
    String id(String prefix, int i) => '$prefix${i.toString().padLeft(3, '0')}';

    test('con 120 ostacoli entrano prima i più gravi', () {
      // 60 gradini a 300 m dalla linea e 60 buche a 5 m (nell'elenco
      // dell'utente): i gradini contano di più.
      final steps = [
        for (var i = 0; i < 60; i++)
          Obstacle(
            id: id('g', i),
            position: LatLng(45.54 + 300 / 110540, 10.2200 + i * 0.0001),
            type: step,
          ),
      ];
      final holes = [
        for (var i = 0; i < 60; i++)
          Obstacle(
            id: id('b', i),
            position: LatLng(45.54 + 5 / 110540, 10.2200 + i * 0.0001),
            type: potholes,
          ),
      ];
      final chosen = RoutingService.selectAvoided(
        const [start, end],
        [...holes, ...steps],
        limit: 60,
      );
      expect(chosen.map((o) => o.id).toSet(), steps.map((o) => o.id).toSet());
    });

    test('a parità di gravità entrano i più vicini alla linea', () {
      // 120 gradini a 0, 5, 10… 595 m dalla linea, passati al contrario.
      final all = [
        for (var i = 119; i >= 0; i--)
          Obstacle(
            id: id('g', i),
            position: LatLng(45.54 + i * 5 / 110540, 10.223),
            type: step,
          ),
      ];
      expect(
        RoutingService.selectAvoided(const [start, end], all, limit: 60)
            .map((o) => o.id),
        [for (var i = 0; i < 60; i++) id('g', i)],
      );
      expect(
        RoutingService.selectAvoided(const [start, end], all, limit: 100)
            .map((o) => o.id),
        [for (var i = 0; i < 100; i++) id('g', i)],
      );
    });

    test('skipWaypoints toglie gli ostacoli sopra partenza, tappe e arrivo',
        () {
      const stop = LatLng(45.5402, 10.2245);
      final atStart = Obstacle(
        id: 'atStart',
        position: const LatLng(45.54009, 10.22),
        type: step,
      );
      final atStop = Obstacle(
        id: 'atStop',
        position: const LatLng(45.54029, 10.2245),
        type: step,
      );
      final middle = Obstacle(
        id: 'middle',
        position: const LatLng(45.540045, 10.223),
        type: step,
      );
      final all = [atStart, atStop, middle];
      expect(
        RoutingService.selectAvoided(const [start, end], all, limit: 10)
            .map((o) => o.id),
        ['middle', 'atStart', 'atStop'],
      );
      expect(
        RoutingService.selectAvoided(
          const [start, end],
          all,
          limit: 10,
          skipWaypoints: true,
        ).map((o) => o.id),
        ['middle', 'atStop'],
      );
      expect(
        RoutingService.selectAvoided(
          const [start, stop, end],
          all,
          limit: 10,
          skipWaypoints: true,
        ).map((o) => o.id),
        ['middle'],
      );
    });

    test('con una tappa misura dalla linea che passa per la tappa', () {
      // Tappa 2,2 km a nord: A è sul tratto verso la tappa, fuori dal
      // riquadro tra partenza e arrivo; B è sulla retta partenza-arrivo ma
      // a oltre 200 m dal tragitto con la tappa.
      const stop = LatLng(45.56, 10.223);
      final a = Obstacle(
        id: 'A',
        position: const LatLng(45.5595, 10.223),
        type: step,
      );
      final b = Obstacle(
        id: 'B',
        position: const LatLng(45.54, 10.223),
        type: step,
      );
      expect(
        RoutingService.selectAvoided(const [start, end], [a, b], limit: 10)
            .map((o) => o.id),
        ['B'],
      );
      expect(
        RoutingService.selectAvoided(const [start, stop, end], [b, a], limit: 1)
            .map((o) => o.id),
        ['A'],
      );
    });

    test('senza ostacoli che bloccano non c\'è niente da evitare', () {
      expect(
        RoutingService.selectAvoided(const [start, end], const [], limit: 60),
        isEmpty,
      );
    });
  });
}

/// Risposta OSRM minima con un percorso dritto.
final osrmResponse = {
  'code': 'Ok',
  'routes': [
    {
      'distance': 470,
      'duration': 340,
      'geometry': {
        'type': 'LineString',
        'coordinates': [
          [10.2200, 45.5400],
          [10.2260, 45.5400],
        ],
      },
      'legs': [
        {
          'steps': [
            {
              'distance': 470,
              'duration': 340,
              'name': 'Via Branze',
              'maneuver': {
                'type': 'depart',
                'modifier': '',
                'location': [10.2200, 45.5400],
              },
            },
          ],
        },
      ],
    },
  ],
};
