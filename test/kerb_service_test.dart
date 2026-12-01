import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/route_option.dart';
import 'package:freeway/models/route_preferences.dart';
import 'package:freeway/services/geo_utils.dart';
import 'package:freeway/services/kerb_service.dart';
import 'package:freeway/services/route_cost.dart';
import 'package:freeway/services/routing_service.dart';
import 'package:freeway/widgets/route_options_sheet.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

/// Attraversamento pedonale di circa 8 m verso est: k1 all'inizio, k2 alla
/// fine.
const k1 = LatLng(45.54, 10.2220);
const k2 = LatLng(45.54, 10.2221);

/// Percorso verso est di circa 310 m che attraversa da k1 a k2.
const eastward = [LatLng(45.54, 10.2200), k1, k2, LatLng(45.54, 10.2240)];

const crossing = OsmCrossing(id: 10, nodeIds: [1, 2], geometry: [k1, k2]);

/// k1 alto 4 cm (kerb:height=0.04), k2 ribassato (3 cm).
const kerbs = [
  OsmKerb(id: 1, position: k1, heightCm: 4),
  OsmKerb(id: 2, position: k2, heightCm: 3),
];

/// Risposta di Overpass con lo stesso attraversamento e i due cordoli.
final overpassResponse = {
  'elements': [
    {
      'type': 'way',
      'id': 10,
      'nodes': [1, 2],
      'geometry': [
        {'lat': k1.latitude, 'lon': k1.longitude},
        {'lat': k2.latitude, 'lon': k2.longitude},
      ],
      'tags': {'highway': 'footway', 'footway': 'crossing'},
    },
    {
      'type': 'node',
      'id': 1,
      'lat': k1.latitude,
      'lon': k1.longitude,
      'tags': {'barrier': 'kerb', 'kerb:height': '0.04'},
    },
    {
      'type': 'node',
      'id': 2,
      'lat': k2.latitude,
      'lon': k2.longitude,
      'tags': {'barrier': 'kerb', 'kerb': 'lowered'},
    },
  ],
};

RouteOption option(List<LatLng> points) => RouteOption(
  points: points,
  distance: 310,
  duration: 300,
  steps: const [],
  index: 0,
);

void main() {
  test('kerbHeightCm legge altezza e tipo di cordolo', () {
    expect(kerbHeightCm({'kerb': 'lowered'}), 3);
    expect(kerbHeightCm({'kerb': 'flush'}), 0);
    expect(kerbHeightCm({'kerb': 'raised'}), 15);
    expect(kerbHeightCm({'kerb:height': '4 cm'}), 4);
    expect(kerbHeightCm({'kerb:height': '0.04'}), 4);
    expect(kerbHeightCm({'kerb:height': '0,04 m'}), 4);
    expect(kerbHeightCm({'kerb:height': '4'}), 4);
    expect(kerbHeightCm({'kerb:height': '40 mm'}), 4);
    // kerb:height ha la precedenza sul tipo.
    expect(kerbHeightCm({'kerb': 'lowered', 'kerb:height': '0.06'}), 6);
    expect(kerbHeightCm({'sloped_curb': 'yes'}), 3);
    expect(kerbHeightCm({'sloped_curb': 'no'}), 15);
    expect(kerbHeightCm({'curb': 'flush'}), 0);
    expect(kerbHeightCm({'kerb:height': 'alto'}), isNull);
    expect(kerbHeightCm({'barrier': 'kerb'}), isNull);
    expect(kerbHeightCm({}), isNull);
  });

  test('la query chiede attraversamenti e cordoli lungo il percorso', () {
    final query = KerbService.buildQuery([eastward]);
    expect(query, contains('way["footway"="crossing"]'));
    expect(query, contains('kerb:height'));
    // barrier=kerb senza altezza né tipo non dice nulla: non si chiede.
    expect(query, isNot(contains('barrier')));
    expect(query, contains('around:20,45.540000,10.220000,'));
    expect(query, startsWith('[out:json][timeout:5];'));
    expect(query, endsWith('out body geom;'));
    // Un percorso senza punti non entra nella query.
    expect(KerbService.buildQuery([const []]), isNot(contains('around')));
  });

  test('queryPoints toglie i punti vicini e tiene l\'arrivo', () {
    // k2 è a 8 m da k1: si salta.
    expect(KerbService.queryPoints(eastward), [
      eastward[0],
      k1,
      eastward[3],
    ]);
    // Oltre 100 vertici un rettilineo si riduce ai due estremi.
    final long = [
      for (var i = 0; i < 300; i++) LatLng(45.54, 10.22 + i * 0.0002),
    ];
    expect(KerbService.queryPoints(long), [long.first, long.last]);
  });

  test('oltre 100 vertici la linea si semplifica e tiene le curve', () {
    // 150 punti verso est e 150 verso nord, uno ogni 15 m circa.
    const corner = LatLng(45.54, 10.22 + 149 * 0.0002);
    final route = [
      for (var i = 0; i < 150; i++) LatLng(45.54, 10.22 + i * 0.0002),
      for (var j = 1; j <= 150; j++)
        LatLng(45.54 + j * 0.00015, corner.longitude),
    ];
    final points = KerbService.queryPoints(route);
    expect(points, hasLength(3));
    expect(points[1].latitude, closeTo(corner.latitude, 1e-9));
    expect(points[1].longitude, closeTo(corner.longitude, 1e-9));
    // Ogni vertice resta entro 5 m dalla linea semplificata.
    final simple = PolylineMeasure(points);
    for (final point in route) {
      expect(simple.nearest(point)!.offset, lessThanOrEqualTo(5));
    }
    // Una linea con poche curve piccole resta com'è entro la tolleranza.
    expect(
      KerbService.simplifyLine(const [
        LatLng(45.54, 10.22),
        LatLng(45.54002, 10.221),
        LatLng(45.54, 10.222),
      ], 5),
      hasLength(2),
    );
  });

  test('parse legge cordoli e attraversamenti di Overpass', () {
    final (parsedKerbs, crossings) = KerbService.parse(
      jsonDecode(jsonEncode(overpassResponse)) as Map<String, dynamic>,
    );
    expect(parsedKerbs.map((k) => k.id), [1, 2]);
    expect(parsedKerbs.map((k) => k.heightCm), [4, 3]);
    expect(parsedKerbs.first.position, k1);
    expect(crossings.single.id, 10);
    expect(crossings.single.nodeIds, [1, 2]);
    expect(crossings.single.geometry, [k1, k2]);
    final (none, noCrossings) = KerbService.parse({'elements': 'boh'});
    expect(none, isEmpty);
    expect(noCrossings, isEmpty);
  });

  group('cordoli nel verso di marcia', () {
    test('un cordolo di 4 cm in discesa viene segnalato', () {
      final found = kerbsOnRoute(eastward, kerbs, const [crossing]);
      expect(found.map((k) => k.direction), [
        KerbDirection.down,
        KerbDirection.up,
      ]);
      expect(found.first.along, closeTo(155.8, 1));
      final warning = kerbWarning(
        found,
        up: MaxKerb.three,
        down: MaxKerb.three,
      )!;
      expect(warning.kind, RouteWarningKind.highKerb);
      expect(warning.count, 1);
      expect(warning.isHard, isTrue);
      expect(warning.overLimit, isTrue);
      expect(warning.shortLabel, 'Cordolo alto');
      expect(
        warning.label,
        'Cordolo da scendere di 4 cm (il tuo limite è 3 cm)',
      );
    });

    test('con 6 cm in discesa lo stesso cordolo va bene', () {
      final found = kerbsOnRoute(eastward, kerbs, const [crossing]);
      expect(
        kerbWarning(found, up: MaxKerb.three, down: MaxKerb.six),
        isNull,
      );
    });

    test('nel verso opposto lo stesso cordolo si sale', () {
      final westward = eastward.reversed.toList();
      final found = kerbsOnRoute(westward, kerbs, const [crossing]);
      expect(found.map((k) => k.direction), [
        KerbDirection.down,
        KerbDirection.up,
      ]);
      expect(found.last.heightCm, 4);
      expect(
        kerbWarning(found, up: MaxKerb.three, down: MaxKerb.three)!.label,
        'Cordolo da salire di 4 cm (il tuo limite è 3 cm)',
      );
    });

    test('un marciapiede che non attraversa non conta i cordoli', () {
      // Da sud a nord passando su k1: k2 resta a 8 m dal percorso.
      const sidewalk = [LatLng(45.5395, 10.2220), LatLng(45.5405, 10.2220)];
      expect(kerbsOnRoute(sidewalk, kerbs, const [crossing]), isEmpty);
    });

    test('un giro dell\'isolato da un estremo all\'altro non attraversa', () {
      // Attraversamento di circa 16 m: il punto medio è a 8 m dal percorso.
      const k3 = LatLng(45.54, 10.2222);
      const wide = OsmCrossing(id: 11, nodeIds: [1, 3], geometry: [k1, k3]);
      const wideKerbs = [
        OsmKerb(id: 1, position: k1, heightCm: 4),
        OsmKerb(id: 3, position: k3, heightCm: 4),
      ];
      const aroundTheBlock = [
        k1,
        LatLng(45.5410, 10.2220),
        LatLng(45.5410, 10.2222),
        k3,
      ];
      expect(kerbsOnRoute(aroundTheBlock, wideKerbs, const [wide]), isEmpty);
      // Attraversandolo davvero, invece, i cordoli contano.
      expect(
        kerbsOnRoute(const [k1, k3], wideKerbs, const [wide]),
        hasLength(2),
      );
    });

    test('un cordolo isolato vicino al percorso ha verso sconosciuto', () {
      const isolated = OsmKerb(
        id: 3,
        position: LatLng(45.54001, 10.2230),
        heightCm: 4,
      );
      const far = OsmKerb(
        id: 4,
        position: LatLng(45.54003, 10.2235),
        heightCm: 8,
      );
      final found = kerbsOnRoute(eastward, const [isolated, far], const []);
      expect(found.single.direction, KerbDirection.unknown);
      expect(
        kerbWarning(found, up: MaxKerb.three, down: MaxKerb.six)!.label,
        'Cordolo di 4 cm (il tuo limite è 3 cm)',
      );
    });

    test('un\'altezza dedotta dal tipo dice «non ribassato»', () {
      expect(kerbHeightMeasured({'kerb': 'raised'}), isFalse);
      expect(kerbHeightMeasured({'kerb:height': '0.15'}), isTrue);
      final (parsed, _) = KerbService.parse({
        'elements': [
          {
            'type': 'node',
            'id': 5,
            'lat': k1.latitude,
            'lon': k1.longitude,
            'tags': {'kerb': 'raised'},
          },
        ],
      });
      expect(parsed.single.heightCm, 15);
      expect(parsed.single.measured, isFalse);
      const raised = KerbOnRoute(
        position: k1,
        along: 10,
        heightCm: 15,
        direction: KerbDirection.down,
        measured: false,
      );
      expect(
        kerbWarning(const [raised], up: MaxKerb.three, down: MaxKerb.three)!
            .label,
        'Cordolo da scendere non ribassato (il tuo limite è 3 cm)',
      );
      expect(
        kerbWarning(
          const [
            raised,
            KerbOnRoute(
              position: k2,
              along: 20,
              heightCm: 4,
              direction: KerbDirection.up,
            ),
          ],
          up: MaxKerb.three,
          down: MaxKerb.three,
        )!.label,
        '2 cordoli oltre i tuoi limiti (anche non ribassati)',
      );
    });

    test('più cordoli oltre i limiti in un solo avviso', () {
      final warning = kerbWarning(
        const [
          KerbOnRoute(
            position: k1,
            along: 10,
            heightCm: 4,
            direction: KerbDirection.down,
          ),
          KerbOnRoute(
            position: k2,
            along: 20,
            heightCm: 6,
            direction: KerbDirection.up,
          ),
        ],
        up: MaxKerb.three,
        down: MaxKerb.three,
      )!;
      expect(warning.count, 2);
      expect(warning.label, '2 cordoli oltre i tuoi limiti (fino a 6 cm)');
      // Senza spostamento le posizioni sono quelle del tratto controllato.
      expect(warning.positions, [10, 20]);
    });

    test('le posizioni sono solo dei cordoli oltre i limiti, spostate', () {
      final warning = kerbWarning(
        const [
          KerbOnRoute(
            position: k1,
            along: 10,
            heightCm: 4,
            direction: KerbDirection.down,
          ),
          KerbOnRoute(
            position: k2,
            along: 20,
            heightCm: 2,
            direction: KerbDirection.up,
          ),
        ],
        up: MaxKerb.three,
        down: MaxKerb.three,
        offset: 100,
      )!;
      expect(warning.count, 1);
      expect(warning.positions, [110]);
    });
  });

  group('annotate', () {
    test('aggiunge l\'avviso dopo le pendenze e toglie punti', () async {
      final requests = <http.Request>[];
      final service = KerbService(
        client: MockClient((request) async {
          requests.add(request);
          return http.Response(jsonEncode(overpassResponse), 200);
        }),
      );
      final route = option(eastward)
        ..dataLevel = RouteDataLevel.complete
        ..warnings = const [
          RouteWarning(RouteWarningKind.steepUp, 40, limit: '7%'),
          RouteWarning(RouteWarningKind.roughSurface, 30),
        ];
      final unverified = option(eastward)
        ..dataLevel = RouteDataLevel.unverified;

      final changed = await service.annotate([
        route,
        unverified,
      ], RoutePreferences.defaults);

      expect(changed, isTrue);
      expect(requests.single.url.host, 'overpass-api.de');
      expect(requests.single.bodyFields['data'], contains('crossing'));
      expect(route.warnings.map((w) => w.kind), [
        RouteWarningKind.steepUp,
        RouteWarningKind.highKerb,
        RouteWarningKind.roughSurface,
      ]);
      // Il cordolo k1 ha la sua posizione: è sul vertice d'inizio
      // dell'attraversamento e cade nel pezzo k1-k2 (circa 8 m), che vale
      // 10. Salita oltre i limiti (40 m a 20) e fondo sconnesso (30 m a 60)
      // non hanno posizione e abbassano la media per i loro metri:
      // 100 − (7,8 × 90 + 40 × 80 + 30 × 40) / 311,5 = 83,6 → 84.
      expect(route.accessibilityScore, 84);
      expect(route.accessibility!.worst, 10);
      expect(route.accessibility!.stretch!.reason, StretchReason.kerb);
      expect(unverified.warnings.single.kind, RouteWarningKind.highKerb);
      expect(unverified.accessibilityScore, isNull);

      // Un secondo calcolo non raddoppia l'avviso.
      await service.annotate([route], RoutePreferences.defaults);
      expect(
        route.warnings.where((w) => w.kind == RouteWarningKind.highKerb),
        hasLength(1),
      );
    });

    test('il primo percorso con un cordolo oltre i limiti non è più '
        '«Consigliato», senza riordinare', () async {
      final service = KerbService(
        client: MockClient(
          (_) async => http.Response(jsonEncode(overpassResponse), 200),
        ),
      );
      final first = option(eastward)..dataLevel = RouteDataLevel.complete;
      final second = RouteOption(
        points: const [LatLng(45.545, 10.2200), LatLng(45.545, 10.2240)],
        distance: 330,
        duration: 320,
        steps: const [],
        index: 1,
      )..dataLevel = RouteDataLevel.complete;
      final routes = [first, second];
      RoutingService.labelWheelchairRoutes(routes);
      expect(first.label, 'Consigliato');
      expect(first.isRecommended, isTrue);

      await service.annotate(routes, RoutePreferences.defaults);

      expect(routes, [first, second]);
      expect(first.exceedsLimits, isTrue);
      expect(first.isRecommended, isFalse);
      expect(first.label, 'Oltre i limiti');
      expect(second.isRecommended, isFalse);
      expect(second.label, 'Alternativa 2');
    });

    test('le altre etichette restano: «Meno traffico» non si perde',
        () async {
      final service = KerbService(
        client: MockClient(
          (_) async => http.Response(jsonEncode(overpassResponse), 200),
        ),
      );
      // Il traffico ha messo davanti un percorso senza cordoli.
      final calm = RouteOption(
        points: const [LatLng(45.545, 10.2200), LatLng(45.545, 10.2240)],
        distance: 330,
        duration: 320,
        steps: const [],
        index: 1,
      )
        ..dataLevel = RouteDataLevel.complete
        ..isRecommended = true
        ..label = 'Meno traffico';
      final busy = option(eastward)
        ..dataLevel = RouteDataLevel.complete
        ..label = 'Alternativa';
      final routes = [calm, busy];

      await service.annotate(routes, RoutePreferences.defaults);

      expect(busy.exceedsLimits, isTrue);
      expect(busy.isRecommended, isFalse);
      expect(busy.label, 'Alternativa');
      expect(calm.isRecommended, isTrue);
      expect(calm.label, 'Meno traffico');
    });

    test('relabel tocca solo i percorsi entrati o usciti dai limiti', () {
      RouteOption labelled(String label, {bool over = false}) =>
          option(eastward)
            ..dataLevel = RouteDataLevel.complete
            ..label = label
            ..isRecommended = label == 'Consigliato'
            ..warnings = [
              if (over)
                const RouteWarning(
                  RouteWarningKind.highKerb,
                  0,
                  count: 1,
                  limit: '3 cm',
                ),
            ];
      // Il primo è tornato nei limiti, il secondo li supera da prima.
      final back = labelled('Oltre i limiti');
      final still = labelled('Più corto', over: true);
      KerbService.relabel([back, still], [true, true]);
      expect(back.label, 'Consigliato');
      expect(back.isRecommended, isTrue);
      expect(still.label, 'Più corto');

      // Se gli altri hanno ostacoli che non si superano torna «Evita
      // ostacoli», come nelle etichette di RoutingService.
      final avoiding = labelled('Oltre i limiti');
      final blocked = labelled('Alternativa 2')..blockingCount = 1;
      KerbService.relabel([avoiding, blocked], [true, false]);
      expect(avoiding.label, 'Evita ostacoli');
      expect(avoiding.isRecommended, isTrue);

      // Un percorso non verificato non diventa mai «Oltre i limiti».
      final unchecked = labelled('Da verificare', over: true)
        ..dataLevel = RouteDataLevel.unverified;
      KerbService.relabel([unchecked], [false]);
      expect(unchecked.label, 'Da verificare');
      expect(unchecked.isRecommended, isFalse);
    });

    test('copyWarnings passa gli avvisi alle copie riordinate e rietichetta',
        () {
      // I percorsi annotati sono in un ordine; quelli mostrati (copie con
      // un'altra velocità) nell'altro.
      final over = option(eastward)..dataLevel = RouteDataLevel.complete;
      final other = RouteOption(
        points: const [LatLng(45.545, 10.2200), LatLng(45.545, 10.2240)],
        distance: 330,
        duration: 320,
        steps: const [],
        index: 1,
      )..dataLevel = RouteDataLevel.complete;
      final shownOver = over.withPace(0.75)
        ..label = 'Consigliato'
        ..isRecommended = true;
      final shownOther = other.withPace(0.75)..label = 'Alternativa 2';
      final shown = [shownOver, shownOther];
      // Overpass ha trovato un cordolo oltre i limiti sul primo mostrato.
      over.warnings = const [
        RouteWarning(
          RouteWarningKind.highKerb,
          0,
          count: 1,
          limit: '3 cm',
          positions: [156],
        ),
      ];

      expect(KerbService.copyWarnings(shown, [other, over]), isTrue);

      expect(shown, [shownOver, shownOther]);
      expect(shownOver.warnings, same(over.warnings));
      expect(shownOver.exceedsLimits, isTrue);
      expect(shownOver.isRecommended, isFalse);
      expect(shownOver.label, 'Oltre i limiti');
      expect(shownOther.label, 'Alternativa 2');
      expect(shownOther.warnings, isEmpty);

      // Percorsi diversi: niente da copiare.
      final stranger = option(const [LatLng(45.55, 10.22), LatLng(45.55, 10.23)]);
      expect(KerbService.copyWarnings([stranger], [over]), isFalse);
      expect(stranger.warnings, isEmpty);
      expect(KerbService.copyWarnings(shown, [over]), isFalse);
    });

    test('in auto conta solo il tratto dopo il parcheggio', () async {
      final service = KerbService(
        client: MockClient(
          (_) async => http.Response(jsonEncode(overpassResponse), 200),
        ),
      );
      // Il tratto in auto passa sull'attraversamento, quello a piedi no.
      final car = option([
        eastward.first,
        eastward.last,
        const LatLng(45.541, 10.2240),
        const LatLng(45.542, 10.2240),
      ])..driveEndIndex = 1;
      expect(KerbService.walkPoints(car), hasLength(2));
      await service.annotate([car], RoutePreferences.defaults);
      expect(car.warnings, isEmpty);
    });

    test('in auto le posizioni contano anche il tratto in macchina', () async {
      final service = KerbService(
        client: MockClient(
          (_) async => http.Response(jsonEncode(overpassResponse), 200),
        ),
      );
      // Circa 111 m in auto verso nord fino all'inizio di [eastward].
      const driveStart = LatLng(45.539, 10.2200);
      final car = option([
        driveStart,
        const LatLng(45.5395, 10.2200),
        ...eastward,
      ])..driveEndIndex = 1;
      final offset = KerbService.walkOffset(car);
      expect(
        offset,
        closeTo(haversineDistance(driveStart, eastward.first), 0.01),
      );
      expect(KerbService.walkOffset(option(eastward)), 0);

      await service.annotate([car], RoutePreferences.defaults);

      final warning = car.warnings.single;
      expect(warning.kind, RouteWarningKind.highKerb);
      // k1 (4 cm da scendere) è a circa 156 m dall'inizio del tratto a piedi.
      expect(
        warning.positions.single,
        closeTo(offset + haversineDistance(eastward.first, k1), 0.5),
      );
    });

    test('se Overpass non risponde i percorsi restano come sono', () async {
      final failing = KerbService(
        client: MockClient((_) async => http.Response('errore', 500)),
      );
      final route = option(eastward)
        ..warnings = const [RouteWarning(RouteWarningKind.steps, 10)];
      expect(
        await failing.annotate([route], RoutePreferences.defaults),
        isFalse,
      );
      expect(route.warnings.single.kind, RouteWarningKind.steps);

      final slow = KerbService(
        client: MockClient((_) => Completer<http.Response>().future),
      );
      expect(
        await slow.annotate(
          [route],
          RoutePreferences.defaults,
          timeout: const Duration(milliseconds: 20),
        ),
        isFalse,
      );
      expect(route.warnings.single.kind, RouteWarningKind.steps);
    });
  });

  testWidgets('l\'avviso lungo sul cordolo va a capo su un telefono stretto', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: RouteWarningsList(
            warnings: [
              RouteWarning(
                RouteWarningKind.highKerb,
                0,
                count: 1,
                detail: 'da scendere di 4 cm',
                limit: '3 cm',
              ),
              RouteWarning(RouteWarningKind.steepUp, 120, limit: '7%'),
            ],
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(
      find.text('Cordolo da scendere di 4 cm (il tuo limite è 3 cm)'),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.height_rounded), findsOneWidget);
  });
}
