import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/route_option.dart';
import 'package:freeway/services/api_endpoints.dart';
import 'package:freeway/services/here_service.dart';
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

/// Risposta del Worker con una strada trafficata in ogni punto chiesto.
http.Response busyPoints(http.Request request) {
  final count = request.url.queryParameters['points']!.split('|').length;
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
}

const vm = 'https://freeway.vm.example';
const render = 'https://freeway.render.example';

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

    test(
      'VM che non risponde: Render si prova dentro il tempo di annotate',
      () async {
        // Con i tempi predefiniti di TrafficService e il risveglio acceso: la
        // VM non risponde mai, Render sì. Prima il tempo di annotate (3 s) era
        // più corto di quello della VM (4 s) e Render non si provava mai.
        var now = DateTime(2026, 12, 6, 10);
        final asked = <String>[];
        final never = Completer<http.Response>();
        final client = MockClient((request) async {
          asked.add('${request.url.origin}${request.url.path}');
          if (request.url.origin == vm) return never.future;
          if (request.url.path == '/health') {
            return http.Response('{"ok":true}', 200);
          }
          return busyPoints(request);
        });
        final endpoints = ApiEndpoints(
          [vm, render],
          // Orologio finto e conferma lunga: il secondo errore arriva con la
          // seconda annotate, e la prova in sottofondo (timer vero di 30 s)
          // non parte: si annulla al secondo colpo.
          confirm: const Duration(seconds: 30),
          wakeTimeout: ApiEndpoints.defaultWakeTimeout,
          clock: () => now,
          probeClient: client,
        );
        final service = TrafficService(
          token: () async => 'token-di-prova',
          endpoints: endpoints,
          client: client,
        );

        // Primo errore della VM: niente Render, i percorsi restano come sono.
        final first = [route()];
        expect(await service.annotate(first, walking: true), isFalse);
        expect(first.first.warnings, isEmpty);
        expect(asked, [vm]);

        // Secondo errore: VM (2 s), risveglio di Render, Render.
        asked.clear();
        now = now.add(const Duration(seconds: 31));
        final routes = [route()];
        final watch = Stopwatch()..start();
        await service.annotate(routes, walking: true);
        expect(asked, [vm, '$render/health', render]);
        expect(routes.first.busyRoadCount, greaterThan(0));
        expect(watch.elapsed, lessThan(TrafficService.defaultAnnotateTimeout));
      },
    );

    test('I tempi predefiniti stanno dentro il totale', () {
      const total = TrafficService.defaultAnnotateTimeout;
      const server = TrafficService.defaultServerTimeout;
      expect(total, const Duration(seconds: 6));
      expect(server, const Duration(seconds: 2));
      // Caso peggiore: VM che non risponde, attesa del risveglio di Render e
      // Render, ognuno col suo tempo massimo: 2 + 1,5 + 2 = 5,5 s.
      expect(server + ApiEndpoints.defaultWakeWait + server, lessThan(total));
      final service = TrafficService();
      expect(service.serverTimeout, server);
      service.dispose();
    });

    test(
      'Stato condiviso con HereService: il secondo errore della VM vale per tutti e due',
      () async {
        // Render risponde sempre 503 (staffetta in attesa): nessuna
        // preferenza e nessuna sveglia, conta solo lo stato della VM.
        final asked = <String>[];
        final client = MockClient((request) async {
          asked.add(request.url.origin);
          if (request.url.origin == vm) {
            throw http.ClientException('Connection refused');
          }
          return http.Response('Riserva in attesa', 503);
        });
        var now = DateTime(2026, 12, 6, 10);
        final endpoints = ApiEndpoints(
          [vm, render],
          clock: () => now,
          probeClient: client,
        );
        final traffic = TrafficService(
          token: () async => 'token-di-prova',
          client: client,
          endpoints: endpoints,
        );
        final here = HereService(
          token: () async => 'token-di-prova',
          client: client,
          endpoints: endpoints,
        );
        expect(traffic.isEnabled, isTrue);
        expect(here.isEnabled, isTrue);

        // Primo errore della VM, dal traffico: niente Render.
        await traffic.annotate([route()], walking: true);
        expect(asked, [vm]);

        // Secondo errore, da HereService dopo i 3 s di conferma: è di fila
        // solo perché lo stato è condiviso (con un'istanza sua sarebbe il
        // primo e Render non si proverebbe).
        asked.clear();
        now = now.add(const Duration(seconds: 4));
        expect(await here.search('loggia', const LatLng(45.54, 10.22)), isEmpty);
        expect(asked, [vm, render]);

        // Il traffico sa che la VM è in pausa: va dritto a Render.
        asked.clear();
        await traffic.annotate([route()], walking: true);
        expect(asked, [render]);
      },
    );
  });
}
