import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/route_option.dart';
import 'package:freeway/models/transit.dart';
import 'package:freeway/services/route_issue.dart';
import 'package:freeway/services/route_streets.dart';
import 'package:freeway/services/routing_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

// Casi limite aggiunti dal QA: dati inventati, nessuna rete.
const start = LatLng(45.5400, 10.2200);
const end = LatLng(45.5400, 10.2260);

String orsError(int code, [String message = '']) => jsonEncode({
  'error': {'code': code, 'message': message},
});

const unroutable0 = 'Could not find routable point within a radius of 350.0 '
    'meters of specified coordinate 0: 10.2200 45.5400.';

RouteStep step(String name, double meters) => RouteStep(
  instruction: 'continue|straight|$name',
  location: const LatLng(45.54, 10.22),
  maneuverType: 'continue',
  modifier: 'straight',
  streetName: name,
  distance: meters,
);

RouteOption route(List<RouteStep> steps) => RouteOption(
  points: const [LatLng(45.54, 10.22), LatLng(45.54, 10.226)],
  distance: 470,
  duration: 400,
  steps: steps,
  index: 0,
);

TransitLeg leg(TransitAccess access, {bool walk = false}) => TransitLeg(
  vehicle: walk ? TransitVehicle.walk : TransitVehicle.bus,
  fromName: 'A',
  toName: 'B',
  departure: DateTime(2026, 1, 1, 10),
  arrival: DateTime(2026, 1, 1, 10, 10),
  points: const [LatLng(45.54, 10.22), LatLng(45.55, 10.23)],
  access: access,
);

Future<RouteIssue> issueOf(Future<List<RouteOption>> routes) async {
  try {
    await routes;
  } on RouteIssueException catch (e) {
    return e.issue;
  }
  fail('Doveva fallire con un motivo');
}

void main() {
  test('2010 su una tappa intermedia con quattro punti: stopNotFound', () {
    final issue = orsIssue(
      404,
      orsError(2010, unroutable0.replaceAll('coordinate 0', 'coordinate 2')),
      waypointCount: 4,
    )!;
    expect(issue.kind, RouteIssueKind.stopNotFound);
    expect(issue.action, isNull);
    expect(issue.actionLabel, isNull);
  });

  test('corpo non JSON o senza error: solo lo stato conta', () {
    expect(orsIssue(500, 'oops', waypointCount: 2), isNull);
    expect(orsIssue(404, 'oops', waypointCount: 2)!.kind,
        RouteIssueKind.noRoute);
    expect(orsIssue(404, '[]', waypointCount: 2)!.kind, RouteIssueKind.noRoute);
    expect(orsIssue(429, '{"error": "x"}', waypointCount: 2), isNull);
  });

  test('il primo motivo di ORS vince sui successivi', () async {
    var calls = 0;
    final client = MockClient((request) async {
      if (request.url.host == 'api.openrouteservice.org') {
        calls++;
        return calls == 1
            ? http.Response(orsError(2010, unroutable0), 404)
            : http.Response(orsError(2009, 'no route'), 404);
      }
      if (request.url.host == 'valhalla1.openstreetmap.de') {
        return http.Response('{"error_code": 171}', 400);
      }
      return http.Response('{"code": "NoRoute", "routes": []}', 200);
    });
    final service = RoutingService(
      client: client,
      orsApiKey: 'k',
      valhallaAttributes: false,
    );
    final issue = await issueOf(service.getRoutes(start, end, const []));
    expect(calls, greaterThan(1));
    expect(issue.kind, RouteIssueKind.startNotFound);
  });

  test('ORS 2004 e nessun altro servizio: «troppo lungo» senza km', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'api.openrouteservice.org') {
        return http.Response(orsError(2004, 'too long'), 400);
      }
      if (request.url.host == 'valhalla1.openstreetmap.de') {
        return http.Response('{"error_code": 171}', 400);
      }
      return http.Response('{"code": "NoRoute", "routes": []}', 200);
    });
    final service = RoutingService(
      client: client,
      orsApiKey: 'k',
      valhallaAttributes: false,
    );
    final issue = await issueOf(service.getRoutes(start, end, const []));
    expect(issue.kind, RouteIssueKind.tooFar);
    expect(issue.limitKm, isNull);
    expect(
      issue.message,
      'Il tragitto è troppo lungo per calcolare il percorso: scegli un '
      'arrivo più vicino o dividi il viaggio.',
    );
  });

  test('errore di quota/server di ORS senza altri servizi: nessun percorso',
      () async {
    final client = MockClient((request) async {
      if (request.url.host == 'api.openrouteservice.org') {
        return http.Response(orsError(2003, 'quota'), 429);
      }
      if (request.url.host == 'valhalla1.openstreetmap.de') {
        return http.Response('boom', 500);
      }
      return http.Response('{"code": "NoRoute", "routes": []}', 200);
    });
    final service = RoutingService(
      client: client,
      orsApiKey: 'k',
      valhallaAttributes: false,
    );
    final issue = await issueOf(service.getRoutes(start, end, const []));
    expect(issue.kind, RouteIssueKind.noRoute);
  });

  test('una tappa che porta il totale oltre 300 km: nessuna richiesta',
      () async {
    final client = MockClient((request) async {
      fail('Non doveva chiamare ${request.url}');
    });
    final service = RoutingService(client: client, orsApiKey: 'k');
    // Partenza e arrivo vicini, ma la tappa è a circa 200 km: 2 x 200 > 300.
    const farStop = LatLng(47.34, 10.22);
    final issue = await issueOf(
      service.getRoutes(start, end, const [], via: const [farStop]),
    );
    expect(issue.kind, RouteIssueKind.tooFar);
    expect(issue.limitKm, 300);
  });

  test('transitIssue: accessibile + sconosciuto, solo a piedi', () {
    RouteOption trip(List<TransitLeg> legs) => route(const [])
      ..transitLegs = legs;
    // Un tratto sconosciuto: non «sicuramente accessibile».
    expect(
      transitIssue([
        trip([leg(TransitAccess.accessible), leg(TransitAccess.unknown)]),
      ])!.kind,
      RouteIssueKind.noAccessibleTransit,
    );
    // Solo tratti a piedi: nessun mezzo accessibile.
    expect(
      transitIssue([
        trip([leg(TransitAccess.unknown, walk: true)]),
      ])!.kind,
      RouteIssueKind.noAccessibleTransit,
    );
    // Se c'è anche un viaggio accessibile non si propone niente.
    expect(
      transitIssue([
        trip([leg(TransitAccess.notAccessible)]),
        trip([leg(TransitAccess.accessible)]),
      ]),
      isNull,
    );
  });

  test('via: maiuscole diverse = stessa via; mezzi pubblici nelle altre',
      () {
    final a = route([step('Via Roma', 300), step('Via Dante', 100)]);
    final b = route([step('VIA DANTE', 300), step('via roma', 100)]);
    expect(routeViaText(a, [a, b]), isNull);
    final transit = route(const [])..transitLegs = [leg(TransitAccess.accessible)];
    // Le altre senza passi non tolgono vie: tutte le vie principali valgono.
    expect(routeViaText(a, [a, transit]), 'via Roma e Dante'.replaceFirst(
      'Dante',
      'via Dante',
    ));
  });

  test('via: nome con spazi e prefisso «Via» minuscolo', () {
    final r = route([step('  via  Roma ', 200)]);
    expect(routeViaText(r, [r]), 'via Roma');
  });
}
