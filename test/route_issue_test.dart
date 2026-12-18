import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/place_accessibility.dart';
import 'package:freeway/models/route_option.dart';
import 'package:freeway/models/transit.dart';
import 'package:freeway/models/travel_mode.dart';
import 'package:freeway/services/along_route_service.dart';
import 'package:freeway/services/route_issue.dart';
import 'package:freeway/services/routing_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

// Punti e risposte di prova: nessun dato reale.
const start = LatLng(45.5400, 10.2200);
const end = LatLng(45.5400, 10.2260);

String orsError(int code, [String message = '']) => jsonEncode({
  'error': {'code': code, 'message': message},
});

String unroutable(int index) =>
    'Could not find routable point within a radius of 350.0 meters of '
    'specified coordinate $index: 10.2200 45.5400.';

Map<String, dynamic> valhallaTrip() => {
  'legs': [
    {
      'shape': RoutingService.encodePolyline(const [
        start,
        LatLng(45.5405, 10.223),
        end,
      ], 6),
      'summary': {'length': 0.47, 'time': 420.0},
      'maneuvers': [
        {
          'type': 1,
          'length': 0.47,
          'time': 420.0,
          'begin_shape_index': 0,
          'end_shape_index': 2,
        },
        {
          'type': 4,
          'length': 0.0,
          'time': 0.0,
          'begin_shape_index': 2,
          'end_shape_index': 2,
        },
      ],
    },
  ],
  'summary': {'length': 0.47, 'time': 420.0},
  'status': 0,
};

TransitLeg leg(TransitAccess access, {bool walk = false}) => TransitLeg(
  vehicle: walk ? TransitVehicle.walk : TransitVehicle.bus,
  fromName: 'A',
  toName: 'B',
  departure: DateTime(2026, 1, 1, 10),
  arrival: DateTime(2026, 1, 1, 10, 10),
  points: const [LatLng(45.54, 10.22), LatLng(45.55, 10.23)],
  access: access,
);

RouteOption trip(List<TransitLeg> legs) =>
    RouteOption(
        points: const [LatLng(45.54, 10.22), LatLng(45.55, 10.23)],
        distance: 1000,
        duration: 600,
        steps: const [],
        index: 0,
      )
      ..transitLegs = legs;

Future<RouteIssue> issueOf(Future<List<RouteOption>> routes) async {
  try {
    await routes;
  } on RouteIssueException catch (e) {
    return e.issue;
  }
  fail('Doveva fallire con un motivo');
}

void main() {
  group('orsIssue', () {
    test('2010 con la coordinata 0: partenza non trovata', () {
      final issue = orsIssue(
        404,
        orsError(2010, unroutable(0)),
        waypointCount: 2,
      );
      expect(issue!.kind, RouteIssueKind.startNotFound);
    });

    test('2010 con l\'ultima coordinata: arrivo; intermedia: tappa; 0 e 1: '
        'partenza', () {
      expect(
        orsIssue(404, orsError(2010, unroutable(1)), waypointCount: 2)!.kind,
        RouteIssueKind.endNotFound,
      );
      expect(
        orsIssue(404, orsError(2010, unroutable(1)), waypointCount: 3)!.kind,
        RouteIssueKind.stopNotFound,
      );
      expect(
        orsIssue(
          404,
          orsError(2010, '${unroutable(0)}; ${unroutable(1)}'),
          waypointCount: 2,
        )!.kind,
        RouteIssueKind.startNotFound,
      );
      // Senza indici: con due punti la partenza, con più punti «nessun
      // percorso».
      expect(
        orsIssue(404, orsError(2010), waypointCount: 2)!.kind,
        RouteIssueKind.startNotFound,
      );
      expect(
        orsIssue(404, orsError(2010), waypointCount: 3)!.kind,
        RouteIssueKind.noRoute,
      );
    });

    test('2009 e 404 senza corpo: nessun percorso; 2004: oltre il limite',
        () {
      expect(
        orsIssue(404, orsError(2009), waypointCount: 2)!.kind,
        RouteIssueKind.noRoute,
      );
      expect(
        orsIssue(404, '', waypointCount: 2)!.kind,
        RouteIssueKind.noRoute,
      );
      final far = orsIssue(400, orsError(2004), waypointCount: 2)!;
      expect(far.kind, RouteIssueKind.tooFar);
      expect(far.limitKm, isNull);
    });

    test('403, 500 e 2003 non sono motivi da mostrare', () {
      expect(orsIssue(403, '', waypointCount: 2), isNull);
      expect(orsIssue(500, 'errore', waypointCount: 2), isNull);
      expect(orsIssue(403, orsError(2003), waypointCount: 2), isNull);
    });

    test('isOrsNoRoute resta com\'era', () {
      expect(RoutingService.isOrsNoRoute(404, ''), isTrue);
      expect(RoutingService.isOrsNoRoute(400, orsError(2010)), isTrue);
      expect(RoutingService.isOrsNoRoute(400, orsError(2009)), isTrue);
      expect(RoutingService.isOrsNoRoute(403, orsError(2003)), isFalse);
    });
  });

  group('catena di servizi', () {
    test('partenza in un parco: ORS 2010 sulla coordinata 0, Valhalla e OSRM '
        'senza percorso → startNotFound con «Sposta la partenza»', () async {
      final client = MockClient((request) async {
        if (request.url.host == 'api.openrouteservice.org') {
          return http.Response(orsError(2010, unroutable(0)), 404);
        }
        if (request.url.host == 'valhalla1.openstreetmap.de') {
          return http.Response('{"error_code": 171}', 400);
        }
        return http.Response('{"code": "NoRoute", "routes": []}', 200);
      });
      final service = RoutingService(
        client: client,
        orsApiKey: 'test-key',
        valhallaAttributes: false,
      );
      final issue = await issueOf(service.getRoutes(start, end, const []));
      expect(issue.kind, RouteIssueKind.startNotFound);
      expect(issue.actionLabel, 'Sposta la partenza');
      expect(issue.action, RouteIssueAction.moveStart);
    });

    test('dopo un 2010 di ORS, se Valhalla trova un percorso si mostra quello',
        () async {
      final client = MockClient((request) async {
        if (request.url.host == 'api.openrouteservice.org') {
          return http.Response(orsError(2010, unroutable(0)), 404);
        }
        if (request.url.host == 'valhalla1.openstreetmap.de') {
          return http.Response(jsonEncode({'trip': valhallaTrip()}), 200);
        }
        fail('Non doveva chiamare ${request.url.host}');
      });
      final service = RoutingService(
        client: client,
        orsApiKey: 'test-key',
        valhallaAttributes: false,
      );
      final routes = await service.getRoutes(start, end, const []);
      expect(routes.single.provider, 'valhalla');
    });

    test('tragitto di 400 km in sedia a rotelle: tooFar (300 km) senza '
        'nessuna richiesta', () async {
      final client = MockClient((request) async {
        fail('Non doveva chiamare ${request.url}');
      });
      final service = RoutingService(client: client, orsApiKey: 'test-key');
      // Circa 400 km a nord.
      const far = LatLng(49.14, 10.22);
      final issue = await issueOf(service.getRoutes(start, far, const []));
      expect(issue.kind, RouteIssueKind.tooFar);
      expect(issue.limitKm, 300);
      expect(issue.message, contains('300 km'));
      expect(issue.action, isNull);
    });
  });

  group('distanza', () {
    // Un grado di latitudine è circa 111,195 km.
    LatLng north(double km) => LatLng(45.0 + km / 111.195, 10.0);
    const origin = LatLng(45.0, 10.0);

    test('limite: 299,9 km passa, 300,1 km no', () {
      expect(crowFlyMeters([origin, north(299.9)]), lessThan(300000));
      expect(crowFlyMeters([origin, north(300.1)]), greaterThan(300000));
      expect(orsLimitKm(TravelMode.wheelchair), 300);
    });

    test('a piedi il limite è 6.000 km', () async {
      expect(orsLimitKm(TravelMode.walking), 6000);
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        return http.Response('', 500);
      });
      final service = RoutingService(client: client, orsApiKey: '');
      // 400 km a piedi non è oltre il limite: la richiesta parte.
      try {
        await service.getRoutes(
          origin,
          north(400),
          const [],
          mode: TravelMode.walking,
        );
      } on RouteIssueException catch (e) {
        expect(e.issue.kind, isNot(RouteIssueKind.tooFar));
      } catch (_) {
        // Altri errori di rete: qui conta solo che la richiesta sia partita.
      }
      expect(requests, greaterThan(0));
    });

    test('con le tappe si somma ogni tratto', () {
      final one = crowFlyMeters([origin, north(200)]);
      final two = crowFlyMeters([origin, north(200), origin]);
      expect(two, closeTo(one * 2, 1));
    });
  });

  group('pulsante del messaggio', () {
    const entrance = PlaceEntrance(position: LatLng(45.5401, 10.22));

    ({void Function()? callback, List<String> log}) build(
      RouteIssue issue, {
      List<PlaceEntrance> entrances = const [],
      bool canAddStop = true,
      LatLng? end = const LatLng(45.54, 10.22),
    }) {
      final log = <String>[];
      final callback = issueActionCallback(
        issue,
        end: end,
        entrances: entrances,
        canAddStop: canAddStop,
        moveStart: () => log.add('start'),
        chooseEntrance: (e) => log.add('entrance ${e.position.latitude}'),
        addStop: () => log.add('stop'),
        setMode: (m) => log.add('mode ${m.name}'),
      );
      return (callback: callback, log: log);
    }

    test('«Solo a piedi» passa alla sedia a rotelle', () {
      final r = build(const RouteIssue(RouteIssueKind.noAccessibleTransit));
      r.callback!();
      expect(r.log, ['mode ${TravelMode.wheelchair.name}']);
    });

    test('«Aggiungi una tappa» è nascosto se non si può aggiungere', () {
      const issue = RouteIssue(RouteIssueKind.noRoute);
      expect(build(issue, canAddStop: false).callback, isNull);
      final r = build(issue);
      r.callback!();
      expect(r.log, ['stop']);
    });

    test('«Usa l\'ingresso più vicino» manca senza ingressi o senza arrivo', () {
      const issue = RouteIssue(RouteIssueKind.endNotFound);
      expect(build(issue).callback, isNull);
      expect(build(issue, entrances: const [entrance], end: null).callback,
          isNull);
      final r = build(issue, entrances: const [entrance]);
      r.callback!();
      expect(r.log, ['entrance 45.5401']);
    });

    test('«Sposta la partenza» sceglie la partenza', () {
      final r = build(const RouteIssue(RouteIssueKind.startNotFound));
      r.callback!();
      expect(r.log, ['start']);
    });
  });

  test('messaggi e pulsanti esatti per ogni tipo', () {
    const start = RouteIssue(RouteIssueKind.startNotFound);
    expect(
      start.message,
      'La partenza è troppo lontana da una strada o da un marciapiede: non '
      'trovo un percorso da lì. Spostala su un marciapiede vicino.',
    );
    expect(start.actionLabel, 'Sposta la partenza');
    const arrival = RouteIssue(RouteIssueKind.endNotFound);
    expect(
      arrival.message,
      'L\'arrivo è troppo lontano da una strada o da un marciapiede: non '
      'trovo un percorso fino a lì. Mettilo sull\'ingresso.',
    );
    expect(arrival.actionLabel, 'Usa l\'ingresso più vicino');
    const stop = RouteIssue(RouteIssueKind.stopNotFound);
    expect(
      stop.message,
      'Una tappa è troppo lontana da una strada o da un marciapiede: toglila '
      'o spostala.',
    );
    expect(stop.actionLabel, isNull);
    const none = RouteIssue(RouteIssueKind.noRoute);
    expect(
      none.message,
      'Non c\'è un percorso tra questi punti con le tue opzioni. Prova ad '
      'aggiungere una tappa per passare da un\'altra parte.',
    );
    expect(none.actionLabel, 'Aggiungi una tappa');
    expect(
      const RouteIssue(RouteIssueKind.tooFar, limitKm: 6000).message,
      'Il tragitto supera i 6.000 km in linea d\'aria, il limite per '
      'calcolare il percorso: scegli un arrivo più vicino o dividi il '
      'viaggio.',
    );
    expect(
      const RouteIssue(RouteIssueKind.tooFar, limitKm: 300).message,
      contains('supera i 300 km'),
    );
    const far = RouteIssue(RouteIssueKind.tooFar);
    expect(
      far.message,
      'Il tragitto è troppo lungo per calcolare il percorso: scegli un '
      'arrivo più vicino o dividi il viaggio.',
    );
    expect(far.actionLabel, isNull);
    const transit = RouteIssue(RouteIssueKind.noTransit);
    expect(
      transit.message,
      'Nessun collegamento con i mezzi pubblici trovato. Transitous non '
      'copre ancora tutte le aziende di trasporto (a Brescia per ora solo i '
      'treni).',
    );
    expect(transit.actionLabel, 'Solo a piedi');
    const noAccess = RouteIssue(RouteIssueKind.noAccessibleTransit);
    expect(
      noAccess.message,
      'Nessun collegamento con mezzi sicuramente accessibili in sedia a '
      'rotelle. Puoi fare tutto il tragitto senza mezzi.',
    );
    expect(noAccess.actionLabel, 'Solo a piedi');
    expect(
      const RouteIssueException(RouteIssue(RouteIssueKind.noRoute)).toString(),
      'Nessun percorso trovato',
    );
  });

  test('transitIssue: nessun viaggio, solo non accessibili, uno accessibile',
      () {
    final none = transitIssue(const []);
    expect(none!.kind, RouteIssueKind.noTransit);
    expect(none.actionLabel, 'Solo a piedi');

    final unknown = trip([leg(TransitAccess.unknown)]);
    final blocked = trip([leg(TransitAccess.notAccessible)]);
    final noAccess = transitIssue([unknown, blocked]);
    expect(noAccess!.kind, RouteIssueKind.noAccessibleTransit);
    expect(noAccess.actionLabel, 'Solo a piedi');

    final good = trip([
      leg(TransitAccess.unknown, walk: true),
      leg(TransitAccess.accessible),
    ]);
    expect(transitIssue([unknown, good]), isNull);
  });

  test('nearestEntrance: il più vicino all\'arrivo, esclusi i non accessibili',
      () {
    const point = LatLng(45.54, 10.22);
    const near = PlaceEntrance(
      position: LatLng(45.54005, 10.22),
      wheelchair: 'no',
    );
    const mid = PlaceEntrance(position: LatLng(45.5401, 10.22));
    const far = PlaceEntrance(
      position: LatLng(45.5410, 10.22),
      wheelchair: 'yes',
    );
    expect(nearestEntrance(const [far, near, mid], point), mid);
    expect(nearestEntrance(const [near], point), isNull);
    expect(nearestEntrance(const [], point), isNull);
  });

  group('tappa scelta sulla mappa', () {
    const from = LatLng(45.54, 10.22);
    AlongRoutePlace stopAt(double lon) => stopFromMap(LatLng(45.54, lon), from);

    test('si inserisce in ordine di distanza e non oltre il massimo di tappe',
        () {
      final far = stopAt(10.224);
      final near = stopAt(10.221);
      final mid = stopAt(10.222);
      final first = insertStop(const [], far, max: 3)!;
      final second = insertStop(first, near, max: 3)!;
      expect(second, [near, far]);
      final third = insertStop(second, mid, max: 3)!;
      expect(third, [near, mid, far]);
      expect(insertStop(third, stopAt(10.225), max: 3), isNull);
      // La stessa posizione non si aggiunge due volte.
      expect(insertStop(first, far, max: 3), isNull);
    });

    test('ha la categoria «Tappa» e la distanza in linea d\'aria', () {
      final stop = stopAt(10.221);
      expect(stop.category, AlongRouteCategory.stop);
      expect(stop.name, 'Tappa sulla mappa');
      expect(stop.metersFromStart, closeTo(78, 2));
    });

    test('se non si aggiunge, il messaggio dice perché', () {
      final far = stopAt(10.224);
      final full = [stopAt(10.221), stopAt(10.222), far];
      expect(
        stopNotAddedMessage(full, stopAt(10.225), max: 3),
        'Hai già 3 tappe: toglierne una per aggiungerne un\'altra.',
      );
      expect(
        stopNotAddedMessage([far], far, max: 3),
        'C\'è già una tappa in questo punto.',
      );
    });

    test('se il percorso con la tappa non si trova, la tappa si toglie', () {
      final a = stopAt(10.221);
      final b = stopAt(10.224);
      expect(removeStopAt([a, b], b.position), [a]);
      expect(removeStopAt([a], b.position), [a]);
      expect(removeStopAt(const [], b.position), isEmpty);
      expect(
        kStopRemovedMessage,
        'Con quella tappa il percorso non si trova: l\'ho tolta. '
        'Prova a sceglierla in un altro punto.',
      );
    });

    test('una tappa non cerca su Overpass', () async {
      final client = MockClient((request) async {
        fail('Non doveva chiamare ${request.url}');
      });
      final service = AlongRouteService(client: client);
      final result = await service.search(AlongRouteCategory.stop, const [
        from,
        LatLng(45.54, 10.23),
      ]);
      expect(result, isEmpty);
    });
  });
}
