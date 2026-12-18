import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/obstacle.dart';
import 'package:freeway/models/route_option.dart';
import 'package:freeway/models/route_preferences.dart';
import 'package:freeway/models/travel_mode.dart';
import 'package:freeway/services/routing_service.dart';
import 'package:freeway/widgets/route_details_sheets.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

const start = LatLng(45.5400, 10.2200);
const end = LatLng(45.5400, 10.2260);

Map<String, dynamic> orsResponse(double distance) => {
  'type': 'FeatureCollection',
  'features': [
    {
      'type': 'Feature',
      'geometry': {
        'type': 'LineString',
        'coordinates': [
          [10.2200, 45.5400],
          [10.2260, 45.5400],
        ],
      },
      'properties': {
        'summary': {'distance': distance, 'duration': 600},
        'segments': [
          {
            'distance': distance,
            'duration': 600,
            'steps': [
              {
                'distance': distance,
                'duration': 600,
                'type': 11,
                'instruction': 'Head east',
                'name': 'Via Branze',
                'way_points': [0, 1],
              },
              {
                'distance': 0,
                'duration': 0,
                'type': 10,
                'instruction': 'Arrive',
                'name': '-',
                'way_points': [1, 1],
              },
            ],
          },
        ],
      },
    },
  ],
};

const strict = RoutePreferences(
  maxUphill: MaxIncline.three,
  maxDownhill: MaxIncline.three,
  maxKerbUp: MaxKerb.three,
  maxKerbDown: MaxKerb.three,
  minWidth: MinWidth.cm90,
  avoidRoughSurfaces: true,
);

/// Apre il pannello delle opzioni e restituisce le scelte dopo [actions].
Future<RoutePreferences?> pickPreferences(
  WidgetTester tester,
  RoutePreferences initial,
  Future<void> Function() actions, {
  bool wheelchair = true,
  bool walking = false,
}) async {
  RoutePreferences? chosen;
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => chosen = await showRoutePreferencesSheet(
            context,
            initial,
            showWheelchairOptions: wheelchair,
            showWalkingOptions: walking,
          ),
          child: const Text('apri'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('apri'));
  await tester.pumpAndSettle();
  await actions();
  await tester.tap(find.text('Applica'));
  await tester.pumpAndSettle();
  return chosen;
}

/// Il testo [text] dentro il gruppo di scelte con la chiave [key].
Finder choice(String key, String text) =>
    find.descendant(of: find.byKey(Key(key)), matching: find.text(text));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('i limiti scelti arrivano al profilo carrozzina', () async {
    final bodies = <Map<String, dynamic>>[];
    final service = RoutingService(
      orsApiKey: 'test-key',
      valhallaAttributes: false,
      client: MockClient((request) async {
        bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response(jsonEncode(orsResponse(500)), 200);
      }),
    );
    final routes = await service.getRoutes(start, end, [], preferences: strict);

    final options = bodies.single['options'] as Map;
    expect(options['avoid_features'], ['steps']);
    final restrictions = options['profile_params']['restrictions'] as Map;
    expect(restrictions['maximum_incline'], 3);
    expect(restrictions['maximum_sloped_kerb'], 0.03);
    expect(restrictions['minimum_width'], 0.9);
    expect(restrictions['smoothness_type'], 'good');
    expect(routes.single.ignoresPreferences, isFalse);
  });

  test('i predefiniti sono quelli della carrozzina manuale', () async {
    const defaults = RoutePreferences.defaults;
    expect(defaults.maxUphill, MaxIncline.seven);
    expect(defaults.maxDownhill, MaxIncline.ten);
    expect(defaults.maxKerbUp, MaxKerb.three);
    expect(defaults.maxKerbDown, MaxKerb.three);
    expect(defaults.minWidth, MinWidth.cm70);
    expect(defaults.avoidRoughSurfaces, isFalse);
    expect(defaults.avoidStepsOnFoot, isFalse);
    expect(defaults.summary, isEmpty);

    // In sedia a rotelle i limiti si mandano sempre, scale escluse.
    final bodies = <Map<String, dynamic>>[];
    final service = RoutingService(
      orsApiKey: 'test-key',
      valhallaAttributes: false,
      client: MockClient((request) async {
        bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response(jsonEncode(orsResponse(500)), 200);
      }),
    );
    await service.getRoutes(start, end, []);
    expect(bodies.single['options'], {
      'avoid_features': ['steps'],
      'profile_params': {
        'restrictions': {
          'maximum_incline': 6,
          'maximum_sloped_kerb': 0.03,
          'minimum_width': 0.7,
        },
      },
    });
  });

  test('il riepilogo elenca solo le scelte diverse dal profilo', () {
    expect(
      const RoutePreferences(
        maxDownhill: MaxIncline.six,
        maxKerbUp: MaxKerb.six,
        minWidth: MinWidth.none,
        pace: TravelPace.slow,
      ).summary,
      'discesa max 6% · cordolo da salire max 6 cm · senza larghezza minima '
      '· velocità lenta',
    );
    expect(
      const RoutePreferences(maxKerbDown: MaxKerb.ten).summary,
      'cordolo da scendere max 10 cm',
    );
  });

  group('orsRestrictions', () {
    test('OpenRouteService riceve la pendenza più bassa, per difetto', () {
      expect(RoutePreferences.orsIncline(3), 3);
      expect(RoutePreferences.orsIncline(6), 6);
      expect(RoutePreferences.orsIncline(7), 6);
      expect(RoutePreferences.orsIncline(10), 10);
      expect(RoutePreferences.orsIncline(15), 15);
      expect(RoutePreferences.orsIncline(2), 3);
      const prefs = RoutePreferences(
        maxUphill: MaxIncline.ten,
        maxDownhill: MaxIncline.seven,
      );
      expect(prefs.strictestIncline, MaxIncline.seven);
      expect(prefs.orsRestrictions['maximum_incline'], 6);
      expect(
        const RoutePreferences(
          maxUphill: MaxIncline.fifteen,
          maxDownhill: MaxIncline.ten,
        ).orsRestrictions['maximum_incline'],
        10,
      );
    });

    test('la larghezza minima si manda solo se scelta', () {
      expect(
        const RoutePreferences(minWidth: MinWidth.none).orsRestrictions,
        isNot(contains('minimum_width')),
      );
      expect(
        const RoutePreferences(
          minWidth: MinWidth.cm120,
        ).orsRestrictions['minimum_width'],
        1.2,
      );
    });

    test('OpenRouteService riceve il cordolo più basso', () {
      expect(
        const RoutePreferences(
          maxKerbUp: MaxKerb.three,
          maxKerbDown: MaxKerb.six,
        ).orsRestrictions['maximum_sloped_kerb'],
        0.03,
      );
      const prefs = RoutePreferences(
        maxKerbUp: MaxKerb.ten,
        maxKerbDown: MaxKerb.six,
      );
      expect(prefs.strictestKerb, MaxKerb.six);
      expect(prefs.orsRestrictions['maximum_sloped_kerb'], 0.06);
    });

    test('i limiti nel verso di marcia restano separati', () {
      const prefs = RoutePreferences(
        maxUphill: MaxIncline.seven,
        maxDownhill: MaxIncline.ten,
      );
      expect(prefs.slopeLimits.uphill, 7);
      expect(prefs.slopeLimits.downhill, 10);
    });
  });

  test(
    'se nessun percorso rispetta i limiti si ripiega e lo si dice',
    () async {
      final bodies = <Map<String, dynamic>>[];
      final service = RoutingService(
        orsApiKey: 'test-key',
        valhallaAttributes: false,
        client: MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          bodies.add(body);
          // OpenRouteService risponde 404 "Route could not be found".
          if (body['options']?['profile_params'] != null) {
            return http.Response('{"error":{"code":2009}}', 404);
          }
          return http.Response(jsonEncode(orsResponse(500)), 200);
        }),
      );
      final routes = await service.getRoutes(
        start,
        end,
        [],
        preferences: strict,
      );
      expect(routes.single.ignoresPreferences, isTrue);
      // Il ripiego toglie i limiti, non le scale.
      expect(bodies, hasLength(2));
      expect(bodies.last['options'], {
        'avoid_features': ['steps'],
      });
    },
  );

  test('la velocità personale corregge i tempi, non le distanze', () async {
    final service = RoutingService(
      orsApiKey: 'test-key',
      valhallaAttributes: false,
      client: MockClient(
        (_) async => http.Response(jsonEncode(orsResponse(500)), 200),
      ),
    );
    final slow = await service.getRoutes(
      start,
      end,
      [],
      mode: TravelMode.walking,
      preferences: const RoutePreferences(pace: TravelPace.slow),
    );
    expect(slow.single.distance, 500);
    expect(slow.single.duration, 800);
    expect(slow.single.steps.first.duration, 800);
    expect(slow.single.withPace(0.5).duration, 1600);
  });

  group('salvataggio', () {
    test('le opzioni restano sul dispositivo', () async {
      final saved = strict.copyWith(
        maxDownhill: MaxIncline.ten,
        pace: TravelPace.fast,
        avoidStepsOnFoot: true,
      );
      await saved.save();
      final loaded = await RoutePreferences.load();
      expect(loaded.maxUphill, MaxIncline.three);
      expect(loaded.maxDownhill, MaxIncline.ten);
      expect(loaded.maxKerbUp, MaxKerb.three);
      expect(loaded.maxKerbDown, MaxKerb.three);
      expect(loaded.minWidth, MinWidth.cm90);
      expect(loaded.avoidRoughSurfaces, isTrue);
      expect(loaded.pace, TravelPace.fast);
      expect(loaded.avoidStepsOnFoot, isTrue);
      expect(loaded.sameRestrictions(saved), isTrue);
      expect(RoutePreferences.defaults.hasDefaultRestrictions, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(RoutePreferences.storageKey), isNotNull);
    });

    test('le scelte delle versioni precedenti si convertono', () async {
      SharedPreferences.setMockInitialValues({
        RoutePreferences.legacyStorageKey: ['three', 'ten', 'true', 'fast'],
      });
      final loaded = await RoutePreferences.load();
      expect(loaded.maxUphill, MaxIncline.three);
      expect(loaded.maxDownhill, MaxIncline.three);
      expect(loaded.maxKerbUp, MaxKerb.ten);
      expect(loaded.maxKerbDown, MaxKerb.ten);
      expect(loaded.minWidth, MinWidth.cm70);
      expect(loaded.avoidRoughSurfaces, isTrue);
      expect(loaded.pace, TravelPace.fast);
      expect(loaded.avoidStepsOnFoot, isFalse);

      // Dopo il primo salvataggio resta solo il formato nuovo.
      await loaded.save();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(RoutePreferences.legacyStorageKey), isFalse);
      expect(
        (await RoutePreferences.load()).sameRestrictions(loaded),
        isTrue,
      );
    });

    test('i vecchi predefiniti diventano il profilo carrozzina manuale',
        () async {
      SharedPreferences.setMockInitialValues({
        RoutePreferences.legacyStorageKey: ['six', 'six', 'false', 'normal'],
      });
      final loaded = await RoutePreferences.load();
      expect(loaded.sameRestrictions(RoutePreferences.defaults), isTrue);
      expect(loaded.maxUphill, MaxIncline.seven);
      expect(loaded.maxDownhill, MaxIncline.ten);
      expect(loaded.maxKerbUp, MaxKerb.three);
      expect(loaded.maxKerbDown, MaxKerb.three);
      expect(loaded.pace, TravelPace.normal);
    });

    test('un salvataggio rovinato dà le opzioni predefinite', () async {
      SharedPreferences.setMockInitialValues({
        RoutePreferences.storageKey: '{"uphill": "three", ',
      });
      final broken = await RoutePreferences.load();
      expect(broken.sameRestrictions(RoutePreferences.defaults), isTrue);

      // Il JSON rovinato non fa perdere l'elenco degli ostacoli, che sta in
      // chiavi a parte.
      const potholes = 'Buche o pavimentazione accidentata';
      const step = 'Gradino che rende impossibile il passaggio';
      SharedPreferences.setMockInitialValues({
        RoutePreferences.storageKey: '{rotto',
        'freeway.route_preferences.avoid_added': [potholes],
        'freeway.route_preferences.avoid_removed': [step],
      });
      final keptList = await RoutePreferences.load();
      expect(
        keptList.blockingTypes,
        {...kDefaultBlockingTypes, potholes}..remove(step),
      );
      const defaults = RoutePreferences.defaults;
      expect(keptList.maxUphill, defaults.maxUphill);
      expect(keptList.maxDownhill, defaults.maxDownhill);
      expect(keptList.maxKerbUp, defaults.maxKerbUp);
      expect(keptList.maxKerbDown, defaults.maxKerbDown);
      expect(keptList.minWidth, defaults.minWidth);
      expect(keptList.avoidRoughSurfaces, defaults.avoidRoughSurfaces);
      expect(keptList.pace, defaults.pace);
      expect(keptList.avoidStepsOnFoot, defaults.avoidStepsOnFoot);
      expect(keptList.hasDefaultRestrictions, isTrue);

      // Un campo mancante o sconosciuto prende il valore predefinito.
      SharedPreferences.setMockInitialValues({
        RoutePreferences.storageKey: '{"uphill": "ten", "downhill": "boh"}',
      });
      final partial = await RoutePreferences.load();
      expect(partial.maxUphill, MaxIncline.ten);
      expect(partial.maxDownhill, RoutePreferences.defaults.maxDownhill);
      expect(partial.pace, TravelPace.normal);
    });
  });

  group('ostacoli che non posso superare', () {
    const potholes = 'Buche o pavimentazione accidentata';
    const step = 'Gradino che rende impossibile il passaggio';

    test('di base sono i tipi che bloccano', () {
      expect(RoutePreferences.defaults.blockingTypes, kDefaultBlockingTypes);
      expect(RoutePreferences.defaults.hasDefaultBlocking, isTrue);
      expect(RoutePreferences.defaults.summary, isEmpty);
    });

    test('si salvano e si rileggono come differenza dal predefinito',
        () async {
      final chosen = strict.copyWith(
        blockingTypes: {...kDefaultBlockingTypes, potholes}..remove(step),
      );
      await chosen.save();
      final stored = await SharedPreferences.getInstance();
      // L'elenco sta in chiavi a parte, fuori dal JSON delle altre scelte.
      expect(stored.getString(RoutePreferences.storageKey), isNotNull);
      expect(
        stored.getString(RoutePreferences.storageKey),
        isNot(contains(potholes)),
      );
      expect(stored.containsKey(RoutePreferences.legacyStorageKey), isFalse);
      expect(stored.getStringList('freeway.route_preferences.avoid_added'), [
        potholes,
      ]);
      expect(stored.getStringList('freeway.route_preferences.avoid_removed'), [
        step,
      ]);
      final loaded = await RoutePreferences.load();
      expect(loaded.blockingTypes, chosen.blockingTypes);
      expect(loaded.maxUphill, MaxIncline.three);
      expect(loaded.sameRestrictions(chosen), isTrue);
    });

    test('con le sole opzioni vecchie l\'elenco è quello predefinito',
        () async {
      SharedPreferences.setMockInitialValues({
        'freeway.route_preferences': ['three', 'six', 'false', 'slow'],
      });
      final loaded = await RoutePreferences.load();
      expect(loaded.maxUphill, MaxIncline.three);
      expect(loaded.maxDownhill, MaxIncline.three);
      expect(loaded.pace, TravelPace.slow);
      expect(loaded.blockingTypes, kDefaultBlockingTypes);
    });

    test('le opzioni vecchie si convertono e l\'elenco resta', () async {
      SharedPreferences.setMockInitialValues({
        RoutePreferences.legacyStorageKey: ['three', 'ten', 'true', 'fast'],
        'freeway.route_preferences.avoid_added': [potholes],
        'freeway.route_preferences.avoid_removed': [step],
      });
      final expected = {...kDefaultBlockingTypes, potholes}..remove(step);
      final loaded = await RoutePreferences.load();
      expect(loaded.maxUphill, MaxIncline.three);
      expect(loaded.maxDownhill, MaxIncline.three);
      expect(loaded.maxKerbUp, MaxKerb.ten);
      expect(loaded.maxKerbDown, MaxKerb.ten);
      expect(loaded.avoidRoughSurfaces, isTrue);
      expect(loaded.pace, TravelPace.fast);
      expect(loaded.blockingTypes, expected);

      await loaded.save();
      final stored = await SharedPreferences.getInstance();
      expect(stored.containsKey(RoutePreferences.legacyStorageKey), isFalse);
      final reloaded = await RoutePreferences.load();
      expect(reloaded.blockingTypes, expected);
      expect(reloaded.sameRestrictions(loaded), isTrue);
    });

    test('un tipo che l\'app non conosce più si ignora', () async {
      SharedPreferences.setMockInitialValues({
        'freeway.route_preferences.avoid_added': ['Tipo inventato', potholes],
      });
      final loaded = await RoutePreferences.load();
      expect(loaded.blockingTypes, {...kDefaultBlockingTypes, potholes});
    });

    test('tolti tutti, l\'elenco resta vuoto', () async {
      await const RoutePreferences(blockingTypes: <String>{}).save();
      final loaded = await RoutePreferences.load();
      expect(loaded.blockingTypes, isEmpty);
      expect(loaded.hasDefaultBlocking, isFalse);
    });

    test('un elenco diverso cambia il percorso ma non i limiti di ORS', () {
      final more = RoutePreferences.defaults.copyWith(
        blockingTypes: {...kDefaultBlockingTypes, potholes},
      );
      expect(more.sameRestrictions(RoutePreferences.defaults), isFalse);
      expect(more.hasDefaultRestrictions, isTrue);
      expect(more.hasDefaultBlocking, isFalse);
      expect(more.summary, 'evita 7 tipi di ostacolo');
      expect(
        RoutePreferences.defaults
            .copyWith(blockingTypes: {...kDefaultBlockingTypes})
            .sameRestrictions(RoutePreferences.defaults),
        isTrue,
      );
    });

    testWidgets('si scelgono dal pannello delle opzioni', (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      RoutePreferences? chosen;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => chosen = await showRoutePreferencesSheet(
                context,
                RoutePreferences.defaults,
              ),
              child: const Text('apri'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('apri'));
      await tester.pumpAndSettle();
      expect(find.text('6 tipi su 14'), findsOneWidget);
      await tester.tap(find.text('Ostacoli che non posso superare'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Solo questi tipi diventano zone da evitare'),
        findsOneWidget,
      );
      expect(find.byType(CheckboxListTile), findsNWidgets(14));
      await tester.tap(find.text(potholes));
      await tester.pump();
      await tester.tap(find.text('Fatto'));
      await tester.pumpAndSettle();
      expect(find.text('7 tipi su 14'), findsOneWidget);
      await tester.tap(find.text('Applica'));
      await tester.pumpAndSettle();
      expect(chosen?.blockingTypes, {...kDefaultBlockingTypes, potholes});
      expect(tester.takeException(), isNull);
    });

    testWidgets('«Predefiniti» rimette l\'elenco di base', (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Set<String>? chosen;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  chosen = await showBlockingTypesSheet(context, const {}),
              child: const Text('apri'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('apri'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Predefiniti'));
      await tester.pump();
      await tester.tap(find.text('Fatto'));
      await tester.pumpAndSettle();
      expect(chosen, kDefaultBlockingTypes);
    });
  });

  testWidgets('il pannello delle opzioni restituisce le scelte', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final chosen = await pickPreferences(
      tester,
      RoutePreferences.defaults,
      () async {
        await tester.tap(choice('maxUphill', '3%'));
        await tester.tap(choice('maxDownhill', '15%'));
        await tester.tap(choice('maxKerbDown', '6 cm'));
        await tester.tap(choice('minWidth', '80 cm'));
        await tester.tap(find.text('Evita ciottoli, ghiaia e sterrato'));
        await tester.tap(find.text('Lenta'));
        await tester.pump();
      },
    );
    expect(chosen?.maxUphill, MaxIncline.three);
    expect(chosen?.maxDownhill, MaxIncline.fifteen);
    expect(chosen?.maxKerbUp, MaxKerb.three);
    expect(chosen?.maxKerbDown, MaxKerb.six);
    expect(chosen?.minWidth, MinWidth.cm80);
    expect(chosen?.avoidRoughSurfaces, isTrue);
    expect(chosen?.pace, TravelPace.slow);
    expect(find.text('Evita scale'), findsNothing);
  });

  testWidgets('a piedi il pannello propone «Evita scale»', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final chosen = await pickPreferences(
      tester,
      RoutePreferences.defaults,
      () async {
        expect(find.byKey(const Key('maxUphill')), findsNothing);
        await tester.tap(find.text('Evita scale'));
        await tester.pump();
      },
      wheelchair: false,
      walking: true,
    );
    expect(chosen?.avoidStepsOnFoot, isTrue);
    expect(chosen?.sameWheelchairRestrictions(RoutePreferences.defaults),
        isTrue);
  });

  testWidgets('su un telefono stretto (360×800) il pannello sta nello '
      'schermo', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final (wheelchair, walking) in [(true, false), (false, true)]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RoutePreferencesSheet(
              initial: RoutePreferences.defaults,
              showWheelchairOptions: wheelchair,
              showWalkingOptions: walking,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      if (wheelchair) {
        // Cinque valori per riga vanno a capo: nessuno esce dallo schermo.
        for (final key in [
          'maxUphill',
          'maxDownhill',
          'maxKerbUp',
          'maxKerbDown',
          'minWidth',
        ]) {
          final box = tester.getRect(find.byKey(Key(key)));
          expect(box.left, greaterThanOrEqualTo(0));
          expect(box.right, lessThanOrEqualTo(360));
        }
      }
    }
  });

  testWidgets('l\'elenco delle indicazioni legge ogni passo', (tester) async {
    final route = RouteOption(
      points: const [start, end],
      distance: 500,
      duration: 600,
      index: 0,
      steps: [
        RouteStep(
          instruction: 'depart||Via Mazzini',
          location: start,
          maneuverType: 'depart',
          modifier: '',
          distance: 200,
        ),
        RouteStep(
          instruction: 'turn|left|Via Musei',
          location: start,
          maneuverType: 'turn',
          modifier: 'left',
          distance: 300,
        ),
        RouteStep(
          instruction: 'arrive||',
          location: end,
          maneuverType: 'arrive',
          modifier: '',
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: RouteStepsList(route: route)),
      ),
    );
    expect(
      find.bySemanticsLabel(
        RegExp(r'^Passo 1 di 3: .*Via Mazzini, poi per 200 m$'),
      ),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp(r'^Passo 2 di 3: .*Via Musei')),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel(RegExp(r'^Passo 3 di 3: ')), findsOneWidget);
  });
}
