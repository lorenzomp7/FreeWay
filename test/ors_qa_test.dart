import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/travel_mode.dart';
import 'package:freeway/services/ors_proxy.dart';
import 'package:freeway/services/routing_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'helpers/ors.dart';
import 'routing_service_test.dart' show end, osrmResponse, start;

/// Casi limite della voce 105 (QA): la catena ORS (server) → Valhalla → OSRM
/// resta intatta quando il server non c'è, non risponde o rifiuta.
void main() {
  final osrm = jsonEncode(osrmResponse);

  test('senza OrsProxy (predefinito): nessuna richiesta a ORS né al server', () async {
    final hosts = <String>[];
    final client = MockClient((request) async {
      hosts.add(request.url.host);
      return http.Response(osrm, 200);
    });
    final service = RoutingService(client: client);
    expect(service.usesWheelchairProfile, isFalse);

    final routes = await service.getRoutes(start, end, []);

    expect(routes, isNotEmpty);
    expect(hosts, isNot(contains('api.openrouteservice.org')));
    expect(hosts, isNot(contains('api.test')));
    expect(hosts.first, 'valhalla1.openstreetmap.de');
  });

  for (final status in [400, 405, 500, 502]) {
    test('il server risponde $status (anche un server vecchio senza /ors): si passa a Valhalla e OSRM', () async {
      final hosts = <String>[];
      final client = MockClient((request) async {
        hosts.add(request.url.host);
        if (request.url.host == 'api.test') return http.Response('Metodo non ammesso', status);
        return http.Response(osrm, 200);
      });
      final service = RoutingService(client: client, ors: testOrs(client));

      final routes = await service.getRoutes(start, end, []);

      expect(routes.single.provider, 'osrm');
      expect(hosts.where((h) => h == 'api.test'), hasLength(1));
      expect(hosts, contains('valhalla1.openstreetmap.de'));
    });
  }

  test('rete giù verso il server (eccezione): Valhalla e OSRM, nessuna eccezione verso chi chiama', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'api.test') throw http.ClientException('rete giù');
      return http.Response(osrm, 200);
    });
    final service = RoutingService(client: client, ors: testOrs(client));

    final routes = await service.getRoutes(start, end, []);

    expect(routes.single.provider, 'osrm');
  });

  test('token che lancia un errore (accesso non disponibile): come un ospite, nessuna richiesta /ors', () async {
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      return http.Response(osrm, 200);
    });
    final ors = OrsProxy(
      baseUrl: testOrsBase,
      backupUrl: '',
      client: client,
      token: () async => throw StateError('Firebase non pronto'),
    );
    final service = RoutingService(client: client, ors: ors);

    final routes = await service.getRoutes(start, end, []);

    expect(requests.where((u) => u.host == 'api.test'), isEmpty);
    expect(routes.single.provider, 'osrm');
  });

  test('a piedi da ospite: nessuna richiesta /ors e OSRM pedonale come prima', () async {
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      return http.Response(osrm, 200);
    });
    final service = RoutingService(client: client, ors: testOrs(client, token: null));

    final routes = await service.getRoutes(
      start,
      end,
      [],
      mode: TravelMode.walking,
    );

    expect(requests.where((u) => u.path.startsWith('/ors')), isEmpty);
    expect(requests.map((u) => u.host), everyElement('routing.openstreetmap.de'));
    expect(routes, isNotEmpty);
  });

  test('con un account il corpo mandato al server è JSON con coordinate [lng, lat] e mai la chiave', () async {
    String? body;
    String? auth;
    final client = MockClient((request) async {
      if (request.url.host == 'api.test') {
        body = request.body;
        auth = request.headers['Authorization'];
        return http.Response('{"error":{"code":2009}}', 404);
      }
      return http.Response(osrm, 200);
    });
    final service = RoutingService(client: client, ors: testOrs(client));

    await service.getRoutes(start, end, []);

    final decoded = jsonDecode(body!) as Map<String, dynamic>;
    expect(decoded['coordinates'].first, [start.longitude, start.latitude]);
    expect(auth, 'Bearer $testOrsToken');
    expect(body, isNot(contains('Authorization')));
  });

  test('OrsProxy: 4xx e 5xx del server tornano al chiamante senza eccezioni', () async {
    for (final status in [401, 403, 404, 429, 503]) {
      final client = MockClient((_) async => http.Response('x', status));
      final response = await testOrs(client).directions('wheelchair', '{}');
      expect(response?.statusCode, status);
    }
  });
}
