import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/route_option.dart';
import 'package:freeway/models/travel_mode.dart';
import 'package:freeway/services/geocoding_service.dart';
import 'package:freeway/services/here_service.dart';
import 'package:freeway/services/routing_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

// Dati di prova inventati, nel formato che restituisce il Worker
// (tools/traffic-worker/here.mjs).
const a = LatLng(45.5400, 10.2200);
const b = LatLng(45.5418, 10.2200);

Map<String, Object> workerRoute() => {
  'routes': [
    {
      'points': [
        [45.5400, 10.2200],
        [45.5409, 10.2200],
        [45.5418, 10.2200],
      ],
      'length': 200,
      'duration': 160,
      'stairs': [
        [1, 2],
      ],
      'actions': [
        {'action': 'depart', 'offset': 0, 'street': '', 'length': 100},
        {
          'action': 'turn',
          'direction': 'left',
          'severity': 'light',
          'offset': 1,
          'street': 'Via Roma',
        },
        {'action': 'arrive', 'offset': 2},
      ],
    },
  ],
};

void main() {
  group('percorso a piedi', () {
    test('punti, scale come avviso e tratto, manovre al punto giusto', () {
      final route = HereService.parseRoutes(workerRoute(), firstIndex: 2).single;
      expect(route.index, 2);
      expect(route.provider, 'here');
      expect(route.providerName, 'HERE');
      expect(route.points.length, 3);
      expect(route.distance, 200);
      expect(route.duration, 160);
      final stairs = route.warnings.single;
      expect(stairs.kind, RouteWarningKind.steps);
      expect(stairs.meters, closeTo(100, 1));
      expect(route.terrainSpans.single.kind, TerrainKind.steps);
      expect(route.terrainSpans.single.from, closeTo(100, 1));
      expect(route.steps.map((s) => s.maneuverType), [
        'depart',
        'turn',
        'arrive',
      ]);
      expect(route.steps[1].modifier, 'slight left');
      expect(route.steps[1].instruction, 'turn|slight left|Via Roma');
      expect(route.steps[1].location.latitude, closeTo(45.5409, 1e-6));
      // Come OSRM: in sedia a rotelle non ci sono dati verificati.
      expect(
        RoutingService.dataLevelFor(route),
        RouteDataLevel.unverified,
      );
    });

    test('risposte vuote o strane non rompono nulla', () {
      expect(HereService.parseRoutes(null), isEmpty);
      expect(HereService.parseRoutes({'routes': 'x'}), isEmpty);
      expect(
        HereService.parseRoutes({
          'routes': [
            {
              'points': [
                [45.54, 10.22],
              ],
            },
          ],
        }),
        isEmpty,
      );
    });

    test('manovre di HERE nel formato dell\'app', () {
      expect(HereService.maneuver('turn', 'right', 'heavy'), (
        'turn',
        'sharp right',
      ));
      expect(HereService.maneuver('turn', 'right', 'quite'), ('turn', 'right'));
      expect(HereService.maneuver('roundaboutExit', '', ''), ('roundabout', ''));
      expect(HereService.maneuver('continue', '', ''), ('continue', 'straight'));
    });

    test('manda il token e le tappe al Worker', () async {
      Uri? asked;
      String? auth;
      final service = HereService(
        baseUrl: 'https://traffico.example.workers.dev',
        token: () async => 'token-di-prova',
        client: MockClient((request) async {
          asked = request.url;
          auth = request.headers['Authorization'];
          return http.Response(jsonEncode(workerRoute()), 200);
        }),
      );
      final routes = await service.pedestrianRoutes([
        a,
        const LatLng(45.5409, 10.2201),
        b,
      ]);
      expect(routes, hasLength(1));
      expect(asked!.path, '/here/route');
      expect(asked!.queryParameters['origin'], '45.54000,10.22000');
      expect(asked!.queryParameters['via'], '45.54090,10.22010');
      expect(auth, 'Bearer token-di-prova');
    });

    test('ospite senza account: nessuna richiesta e nessun percorso', () async {
      var calls = 0;
      final service = HereService(
        baseUrl: 'https://traffico.example.workers.dev',
        token: () async => null,
        client: MockClient((_) async {
          calls++;
          return http.Response('{}', 200);
        }),
      );
      expect(await service.pedestrianRoutes([a, b]), isEmpty);
      expect(await service.transitPlan(a, b), isNull);
      expect(await service.search('loggia', a), isEmpty);
      expect(calls, 0);
    });

    test('Worker al tetto o fermo: nessun percorso, nessun errore', () async {
      for (final code in [429, 503, 500]) {
        final service = HereService(
          baseUrl: 'https://traffico.example.workers.dev',
          token: () async => 'token-di-prova',
          client: MockClient((_) async => http.Response('no', code)),
        );
        expect(await service.pedestrianRoutes([a, b]), isEmpty);
      }
    });

    test('il percorso HERE si aggiunge a quelli di sempre', () async {
      final service = RoutingService(
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'code': 'Ok',
              'routes': [
                {
                  'geometry': {
                    'coordinates': [
                      [10.2200, 45.5400],
                      [10.2210, 45.5418],
                    ],
                  },
                  'distance': 230,
                  'duration': 190,
                  'legs': [
                    {'steps': []},
                  ],
                },
              ],
            }),
            200,
          ),
        ),
        orsApiKey: '',
        useValhalla: false,
        extraRoutes: (waypoints, {int firstIndex = 0}) async =>
            HereService.parseRoutes(workerRoute(), firstIndex: firstIndex),
      );
      final routes = await service.getRoutes(
        a,
        b,
        const [],
        mode: TravelMode.walking,
      );
      expect(routes.map((r) => r.provider), contains('here'));
    });
  });

  group('cantieri e chiusure', () {
    final route = [
      for (var i = 0; i <= 10; i++) LatLng(45.5300 + i * 0.0009, 10.2200),
    ];

    test('conta quelli sul percorso, con le chiusure e dove sono', () {
      final incidents = HereService.parseIncidents({
        'incidents': [
          {
            'id': 'vicino',
            'kind': 'cantiere',
            'closed': false,
            'points': [
              [45.5345, 10.2201],
              [45.5346, 10.2202],
            ],
          },
          {
            'id': 'chiusa',
            'kind': 'chiusura',
            'closed': true,
            'points': [
              [45.5381, 10.2200],
            ],
          },
          {
            'id': 'lontano',
            'kind': 'cantiere',
            'points': [
              [45.5345, 10.2300],
            ],
          },
          {'id': 'senza punti', 'points': []},
        ],
      });
      expect(incidents, hasLength(3));
      final warning = HereService.incidentWarning(route, incidents)!;
      expect(warning.kind, RouteWarningKind.roadIncident);
      expect(warning.count, 2);
      expect(warning.detail, '1 chiusura');
      expect(warning.positions.first, lessThan(warning.positions.last));
      expect(warning.isHard, isFalse);
      expect(warning.shortLabel, 'Cantieri');
      expect(warning.label, contains('2 cantieri o chiusure'));
      expect(HereService.incidentWarning(route, const []), isNull);
    });

    test('area intorno ai percorsi, non oltre il limite del Worker', () {
      final bbox = HereService.bboxOf(route)!;
      expect(bbox[0], lessThan(10.22));
      expect(bbox[3], greaterThan(45.539));
      expect(
        HereService.bboxOf([const LatLng(45.0, 10.0), const LatLng(45.5, 10.5)]),
        isNull,
      );
      expect(HereService.bboxOf(const []), isNull);
    });

    test('aggiunge l\'avviso e sostituisce quello vecchio', () async {
      final service = HereService(
        baseUrl: 'https://traffico.example.workers.dev',
        token: () async => 'token-di-prova',
        client: MockClient((request) async {
          expect(request.url.path, '/here/incidents');
          return http.Response(
            jsonEncode({
              'incidents': [
                {
                  'id': 'x',
                  'kind': 'cantiere',
                  'closed': false,
                  'points': [
                    [45.5345, 10.2201],
                  ],
                },
              ],
            }),
            200,
          );
        }),
      );
      final option = RouteOption(
        points: route,
        distance: 1000,
        duration: 700,
        steps: const [],
        index: 0,
      );
      await service.annotateIncidents([option]);
      await service.annotateIncidents([option]);
      expect(
        option.warnings.where((w) => w.kind == RouteWarningKind.roadIncident),
        hasLength(1),
      );
    });
  });

  group('ricerca', () {
    test('luoghi nel formato dei risultati di Photon', () {
      final places = HereService.parsePlaces({
        'places': [
          {
            'name': 'Piazza della Loggia',
            'lat': 45.5397,
            'lon': 10.2197,
            'street': 'Piazza della Loggia',
            'city': 'Brescia',
            'state': 'Lombardia',
            'type': 'place',
          },
          {
            'name': 'Via Roma 5',
            'lat': 45.5,
            'lon': 10.2,
            'street': 'Via Roma 5',
            'city': 'Brescia',
            'type': 'houseNumber',
          },
          {'name': '', 'lat': 1, 'lon': 2},
        ],
      });
      expect(places, hasLength(2));
      expect(places.first['source'], 'here');
      expect(places.first['kind'], PlaceKind.poi.name);
      // Il nome è già la via: non si ripete nell'indirizzo.
      expect((places.first['address'] as Map).containsKey('street'), isFalse);
      expect(places.last['kind'], PlaceKind.address.name);
      expect(formatPlace(places.first).title, 'Piazza della Loggia');
    });
  });
}
