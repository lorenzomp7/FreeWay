import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/route_option.dart';
import 'package:freeway/services/traffic_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

TrafficSample sample({
  int frc = 2,
  double current = 50,
  double free = 50,
  double confidence = 0.9,
  bool closed = false,
  double distance = 5,
}) => TrafficSample(
  position: const LatLng(45.54, 10.22),
  roadClass: frc,
  currentSpeed: current,
  freeFlowSpeed: free,
  confidence: confidence,
  roadClosure: closed,
  distance: distance,
);

/// Percorso dritto di circa 1 km verso nord, con una manovra ogni 200 m.
RouteOption route({
  double duration = 600,
  int obstacles = 0,
  List<RouteWarning> warnings = const [],
  String label = '',
}) {
  final points = [
    for (var i = 0; i <= 10; i++) LatLng(45.5300 + i * 0.0009, 10.2200),
  ];
  return RouteOption(
      points: points,
      distance: 1000,
      duration: duration,
      steps: [
        for (var i = 0; i <= 10; i += 2)
          RouteStep(
            instruction: 'turn|left|',
            location: points[i],
            maneuverType: 'turn',
            modifier: 'left',
          ),
      ],
      index: 0,
    )
    ..obstacleCount = obstacles
    ..blockingCount = obstacles
    ..warnings = warnings
    ..label = label;
}

void main() {
  group('trafficLevelOf', () {
    test('strada principale veloce: trafficata', () {
      expect(trafficLevelOf(sample(frc: 2, free: 60)), TrafficLevel.busy);
    });

    test('strada principale con coda: traffico intenso', () {
      expect(
        trafficLevelOf(sample(frc: 3, current: 15, free: 40)),
        TrafficLevel.heavy,
      );
    });

    test('strade locali, chiuse, lontane o dati incerti non contano', () {
      expect(trafficLevelOf(sample(frc: 5, current: 5)), TrafficLevel.none);
      expect(trafficLevelOf(sample(closed: true)), TrafficLevel.none);
      expect(trafficLevelOf(sample(distance: 80)), TrafficLevel.none);
      expect(trafficLevelOf(sample(confidence: 0.2)), TrafficLevel.none);
      // Strada principale lenta ma scorrevole (zona 30).
      expect(trafficLevelOf(sample(free: 30, current: 30)), TrafficLevel.none);
    });
  });

  test('i punti da controllare sono le manovre, senza partenza e arrivo', () {
    final r = route();
    final points = trafficSamplePoints(r);
    expect(points, isNotEmpty);
    expect(points.length, lessThanOrEqualTo(6));
    expect(points, isNot(contains(r.points.first)));
    expect(points, isNot(contains(r.points.last)));
  });

  test('l\'avviso conta i punti trafficati e quelli con coda', () {
    expect(busyRoadWarning([sample(frc: 6), null]), isNull);
    final warning = busyRoadWarning([
      sample(free: 60),
      sample(current: 10, free: 50),
      sample(frc: 6),
    ])!;
    expect(warning.kind, RouteWarningKind.busyRoad);
    expect(warning.count, 2);
    expect(warning.isHard, isFalse);
    expect(warning.label, 'Strade trafficate in 2 punti, adesso (1 con coda)');
  });

  group('rankByTraffic', () {
    RouteWarning busy(int n) =>
        RouteWarning(RouteWarningKind.busyRoad, 0, count: n);

    test('preferisce il percorso tranquillo se è poco più lungo', () {
      final fast = route(duration: 600, warnings: [busy(3)])
        ..isRecommended = true;
      final calm = route(duration: 660, warnings: [busy(0)]);
      final routes = [fast, calm];
      expect(rankByTraffic(routes, walking: true), isTrue);
      expect(routes.first, same(calm));
      expect(calm.isRecommended, isTrue);
      expect(calm.label, 'Meno traffico');
      expect(fast.isRecommended, isFalse);
    });

    test('non allunga troppo il tragitto', () {
      final routes = [
        route(duration: 600, warnings: [busy(3)]),
        route(duration: 800),
      ];
      expect(rankByTraffic(routes, walking: true), isFalse);
    });

    test('in sedia a rotelle non sceglie un percorso con più ostacoli', () {
      final routes = [
        route(duration: 600, warnings: [busy(2)]),
        route(duration: 620, obstacles: 1),
      ];
      expect(rankByTraffic(routes, walking: false), isFalse);
    });

    test('in sedia a rotelle non preferisce un percorso non verificato', () {
      final checked = route(duration: 600, warnings: [busy(3)])
        ..dataLevel = RouteDataLevel.complete
        ..isRecommended = true;
      final unchecked = route(duration: 620)
        ..dataLevel = RouteDataLevel.unverified;
      final routes = [checked, unchecked];
      expect(rankByTraffic(routes, walking: false), isFalse);
      expect(routes.first, same(checked));
      expect(checked.isRecommended, isTrue);
    });

    test('in sedia a rotelle non passa davanti uno oltre i tuoi limiti', () {
      final first = route(
        duration: 600,
        warnings: [busy(3), const RouteWarning(RouteWarningKind.steps, 10)],
      )..isRecommended = true;
      final steep = route(
        duration: 620,
        warnings: [
          const RouteWarning(RouteWarningKind.steepUp, 40, limit: '7%'),
        ],
      );
      final routes = [first, steep];
      expect(steep.exceedsLimits, isTrue);
      expect(rankByTraffic(routes, walking: false), isFalse);
      expect(routes.first, same(first));
      // A piedi i limiti della carrozzina non contano.
      expect(rankByTraffic(routes, walking: true), isTrue);
      expect(routes.first, same(steep));
    });

    test('in sedia a rotelle un percorso calmo con lavori non passa davanti',
        () {
      final busyFirst = route(duration: 600, warnings: [busy(3)])
        ..dataLevel = RouteDataLevel.complete
        ..isRecommended = true;
      final works = route(
        duration: 620,
        warnings: const [RouteWarning(RouteWarningKind.construction, 30)],
      )..dataLevel = RouteDataLevel.complete;
      final routes = [busyFirst, works];
      // 600 s + 135 s di traffico contro 620 s + 900 s di lavori + 600 s
      // di tratto peggiore.
      expect(rankByTraffic(routes, walking: false), isFalse);
      expect(routes.first, same(busyFirst));
      // A piedi conta solo il tempo: passa davanti.
      expect(rankByTraffic(routes, walking: true), isTrue);
      expect(routes.first, same(works));
      expect(works.label, 'Meno traffico');
    });

    test('in sedia a rotelle passa davanti se ora costa meno', () {
      final busyFirst = route(duration: 600, warnings: [busy(4)])
        ..dataLevel = RouteDataLevel.complete
        ..isRecommended = true;
      final calm = route(duration: 650)..dataLevel = RouteDataLevel.complete;
      final routes = [busyFirst, calm];
      // 600 + 180 contro 650.
      expect(rankByTraffic(routes, walking: false), isTrue);
      expect(routes.first, same(calm));
      expect(calm.isRecommended, isTrue);
      expect(calm.label, 'Meno traffico');
      expect(busyFirst.label, 'Alternativa');
    });

    test('un percorso non verificato con meno traffico non è consigliato', () {
      final first = route(duration: 600, warnings: [busy(3)])
        ..dataLevel = RouteDataLevel.unverified;
      final calm = route(duration: 620)..dataLevel = RouteDataLevel.unverified;
      final routes = [first, calm];
      expect(rankByTraffic(routes, walking: false), isTrue);
      expect(routes.first, same(calm));
      expect(calm.isRecommended, isFalse);
      expect(calm.label, 'Meno traffico');
    });
  });

  group('TrafficService', () {
    test('senza indirizzo del Worker il traffico è spento', () async {
      final service = TrafficService(baseUrl: '');
      expect(service.isEnabled, isFalse);
      final routes = [route()];
      expect(await service.annotate(routes, walking: true), isFalse);
      expect(routes.first.warnings, isEmpty);
    });

    test('chiede i punti al Worker e aggiunge l\'avviso', () async {
      Uri? asked;
      String? auth;
      final service = TrafficService(
        baseUrl: 'https://traffico.example.workers.dev/flow',
        token: () async => 'token-di-prova',
        client: MockClient((request) async {
          asked = request.url;
          auth = request.headers['Authorization'];
          final count = request.url.queryParameters['points']!
              .split('|')
              .length;
          return http.Response(
            jsonEncode({
              'points': [
                for (var i = 0; i < count; i++)
                  {
                    'lat': 45.54,
                    'lon': 10.22,
                    'frc': 1,
                    'currentSpeed': 20,
                    'freeFlowSpeed': 60,
                    'confidence': 1,
                    'roadClosure': false,
                    'distance': 4,
                  },
              ],
            }),
            200,
          );
        }),
      );
      final routes = [route()];
      await service.annotate(routes, walking: true);
      expect(asked!.host, 'traffico.example.workers.dev');
      expect(auth, 'Bearer token-di-prova');
      expect(routes.first.busyRoadCount, greaterThan(0));
    });

    test('senza account (ospite) non chiede nulla al Worker', () async {
      var calls = 0;
      final service = TrafficService(
        baseUrl: 'https://traffico.example.workers.dev/flow',
        token: () async => null,
        client: MockClient((_) async {
          calls++;
          return http.Response('{}', 200);
        }),
      );
      final routes = [route()];
      expect(await service.annotate(routes, walking: true), isFalse);
      expect(calls, 0);
      expect(routes.first.warnings, isEmpty);
    });

    test('se il Worker non risponde i percorsi restano come sono', () async {
      final service = TrafficService(
        baseUrl: 'https://traffico.example.workers.dev/flow',
        token: () async => 'token-di-prova',
        client: MockClient((_) async => http.Response('errore', 500)),
      );
      final routes = [route(), route(duration: 700)];
      expect(await service.annotate(routes, walking: true), isFalse);
      expect(routes.every((r) => r.warnings.isEmpty), isTrue);
    });
  });
}
