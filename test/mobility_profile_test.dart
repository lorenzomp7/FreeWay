import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/mobility_profile.dart';
import 'package:freeway/models/obstacle.dart';
import 'package:freeway/models/route_option.dart';
import 'package:freeway/models/route_preferences.dart';
import 'package:freeway/models/travel_mode.dart';
import 'package:freeway/services/routing_service.dart';
import 'package:freeway/services/tts_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

const start = LatLng(45.5400, 10.2200);
const end = LatLng(45.5400, 10.2260);

Map<String, dynamic> orsResponse({List<List<int>>? steepness}) => {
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
        'summary': {'distance': 500, 'duration': 600},
        if (steepness != null)
          'extras': {
            'steepness': {'values': steepness},
          },
        'segments': [
          {
            'distance': 500,
            'duration': 600,
            'steps': [
              {
                'distance': 500,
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

/// Richiesta fatta a OpenRouteService: indirizzo e corpo.
class Sent {
  Sent(this.uri, this.body);
  final Uri uri;
  final Map<String, dynamic> body;

  Map get options => body['options'] as Map;
  Map? get restrictions =>
      (options['profile_params'] as Map?)?['restrictions'] as Map?;
}

Future<List<Sent>> sendFor(
  MobilityProfile profile, {
  List<List<int>>? steepness,
  void Function(List<RouteOption>)? onRoutes,
}) async {
  final sent = <Sent>[];
  final service = RoutingService(
    orsApiKey: 'test-key',
    client: MockClient((request) async {
      sent.add(Sent(request.url, jsonDecode(request.body)));
      return http.Response(jsonEncode(orsResponse(steepness: steepness)), 200);
    }),
  );
  final selection = MobilitySelection([profile]);
  final routes = await service.getRoutes(
    start,
    end,
    [],
    mode: selection.travelMode,
    preferences: selection.resolve(),
  );
  onRoutes?.call(routes);
  return sent;
}

void main() {
  group('i profili', () {
    test('nomi e valori', () {
      expect(MobilityProfile.values.map((p) => p.label), [
        'Carrozzina manuale',
        'Carrozzina elettrica',
        'Deambulatore o bastone',
        'Passeggino',
        'Ipovedente',
        'Personalizzato',
      ]);
      expect(MobilityProfile.custom.limits, isNull);
      final manual = MobilityProfile.manualWheelchair.limits!;
      expect(manual.maxUphill, MaxIncline.seven);
      expect(manual.maxDownhill, MaxIncline.ten);
      expect(manual.maxKerbUp, MaxKerb.three);
      expect(manual.avoidRoughSurfaces, isTrue);
      final electric = MobilityProfile.electricWheelchair.limits!;
      expect(electric.maxUphill, MaxIncline.ten);
      expect(electric.maxKerbDown, MaxKerb.six);
      expect(electric.avoidRoughSurfaces, isFalse);
      final walker = MobilityProfile.walker.limits!;
      expect(walker.maxKerbUp, MaxKerb.ten);
      expect(walker.pace, TravelPace.slow);
      expect(walker.avoidRoughSurfaces, isTrue);
      final stroller = MobilityProfile.stroller.limits!;
      expect(stroller.maxUphill, MaxIncline.ten);
      expect(stroller.maxDownhill, MaxIncline.fifteen);
      final low = MobilityProfile.lowVision.limits!;
      expect(low.maxUphill, MaxIncline.fifteen);
      expect(low.maxKerbUp, MaxKerb.ten);
      for (final p in MobilityProfile.values.where((p) => p.limits != null)) {
        expect(p.limits!.blockingTypes, kDefaultBlockingTypes);
      }
    });

    test('ORS e voce', () {
      expect(
        MobilityProfile.manualWheelchair.orsProfile,
        OrsProfile.wheelchair,
      );
      expect(
        MobilityProfile.electricWheelchair.orsProfile,
        OrsProfile.wheelchair,
      );
      expect(MobilityProfile.custom.orsProfile, OrsProfile.wheelchair);
      expect(MobilityProfile.walker.orsProfile, OrsProfile.footWalking);
      expect(MobilityProfile.stroller.orsProfile, OrsProfile.footWalking);
      expect(MobilityProfile.lowVision.orsProfile, OrsProfile.footWalking);
      expect(MobilityProfile.lowVision.voiceMode, VoiceGuidanceMode.full);
      expect(MobilityProfile.lowVision.alertAllObstacles, isTrue);
      for (final p in MobilityProfile.values.where(
        (p) => p != MobilityProfile.lowVision,
      )) {
        expect(p.alertAllObstacles, isFalse, reason: p.name);
      }
    });
  });

  group('richieste a OpenRouteService per i 6 profili', () {
    for (final (profile, incline, kerb) in [
      (MobilityProfile.manualWheelchair, 6, 0.03),
      (MobilityProfile.electricWheelchair, 10, 0.06),
      // Personalizzato parte dai predefiniti dell'app.
      (MobilityProfile.custom, 6, 0.03),
    ]) {
      test('${profile.label}: /wheelchair con i limiti', () async {
        final sent = await sendFor(profile);
        final request = sent.first;
        expect(request.uri.path, endsWith('/directions/wheelchair/geojson'));
        expect(request.options['avoid_features'], ['steps']);
        expect(request.restrictions!['maximum_incline'], incline);
        expect(request.restrictions!['maximum_sloped_kerb'], kerb);
      });
    }

    for (final profile in [
      MobilityProfile.walker,
      MobilityProfile.stroller,
      MobilityProfile.lowVision,
    ]) {
      test(
        '${profile.label}: /foot-walking senza scale e senza limiti',
        () async {
          final sent = await sendFor(profile);
          final request = sent.single;
          expect(
            request.uri.path,
            endsWith('/directions/foot-walking/geojson'),
          );
          expect(request.options['avoid_features'], ['steps']);
          expect(request.options.containsKey('profile_params'), isFalse);
        },
      );
    }

    test('a piedi gli avvisi di pendenza usano i limiti del profilo', () async {
      // 7-10% in salita: per il passeggino (salita fino al 10%) non è ripida.
      final steep = [
        [0, 1, 3],
      ];
      late List<RouteOption> stroller;
      await sendFor(
        MobilityProfile.stroller,
        steepness: steep,
        onRoutes: (r) => stroller = r,
      );
      expect(
        stroller.single.warnings.map((w) => w.kind),
        isNot(contains(RouteWarningKind.steepUp)),
      );

      // Con i limiti del profilo carrozzina manuale (salita 7%) lo è.
      final service = RoutingService(
        orsApiKey: 'test-key',
        client: MockClient(
          (request) async =>
              http.Response(jsonEncode(orsResponse(steepness: steep)), 200),
        ),
      );
      final strict = await service.getRoutes(
        start,
        end,
        [],
        mode: TravelMode.walking,
        preferences: MobilityProfile.manualWheelchair.limits!,
      );
      expect(
        strict.single.warnings.map((w) => w.kind),
        contains(RouteWarningKind.steepUp),
      );
    });
  });

  group('più profili con priorità', () {
    test('ipovedente + carrozzina manuale', () {
      const selection = MobilitySelection([
        MobilityProfile.lowVision,
        MobilityProfile.manualWheelchair,
      ]);
      final prefs = selection.resolve();
      expect(prefs.maxUphill, MaxIncline.seven);
      expect(prefs.maxDownhill, MaxIncline.ten);
      expect(prefs.maxKerbUp, MaxKerb.three);
      expect(prefs.maxKerbDown, MaxKerb.three);
      expect(prefs.avoidStepsOnFoot, isTrue);
      expect(selection.orsProfile, OrsProfile.wheelchair);
      expect(selection.travelMode, TravelMode.wheelchair);
      expect(selection.voiceMode, VoiceGuidanceMode.full);
      expect(selection.alertAllObstacles, isTrue);
      expect(selection.primary, MobilityProfile.lowVision);
    });

    test('voce e avvisi vengono solo dal primo profilo', () {
      const selection = MobilitySelection([
        MobilityProfile.manualWheelchair,
        MobilityProfile.lowVision,
      ]);
      expect(selection.primary, MobilityProfile.manualWheelchair);
      expect(selection.alertAllObstacles, isFalse);
    });

    test('ipovedente + passeggino: salita 10 e foot-walking con scale', () {
      const selection = MobilitySelection([
        MobilityProfile.lowVision,
        MobilityProfile.stroller,
      ]);
      final prefs = selection.resolve();
      expect(prefs.maxUphill, MaxIncline.ten);
      expect(prefs.maxDownhill, MaxIncline.fifteen);
      expect(prefs.avoidStepsOnFoot, isTrue);
      expect(selection.orsProfile, OrsProfile.footWalking);
      expect(selection.travelMode, TravelMode.walking);
    });

    test('larghezza massima, fondo in OR, velocità più lenta', () {
      const selection = MobilitySelection([
        MobilityProfile.walker,
        MobilityProfile.electricWheelchair,
      ], custom: RoutePreferences(minWidth: MinWidth.cm90));
      final prefs = selection.resolve();
      expect(prefs.pace, TravelPace.slow);
      expect(prefs.avoidRoughSurfaces, isTrue);
      expect(prefs.maxKerbUp, MaxKerb.six);
      expect(prefs.minWidth, MinWidth.cm70);

      const withCustom = MobilitySelection(
        [MobilityProfile.electricWheelchair, MobilityProfile.custom],
        custom: RoutePreferences(
          minWidth: MinWidth.cm90,
          maxUphill: MaxIncline.three,
        ),
      );
      expect(withCustom.resolve().minWidth, MinWidth.cm90);
      expect(withCustom.resolve().maxUphill, MaxIncline.three);
    });

    test('i tipi bloccanti si uniscono', () {
      const selection = MobilitySelection([
        MobilityProfile.manualWheelchair,
        MobilityProfile.custom,
      ], custom: RoutePreferences(blockingTypes: {'Tratto con sassi/ghiaia'}));
      expect(selection.resolve().blockingTypes, {
        ...kDefaultBlockingTypes,
        'Tratto con sassi/ghiaia',
      });
    });

    test('un solo profilo vale com\'è', () {
      const selection = MobilitySelection([MobilityProfile.manualWheelchair]);
      expect(
        selection.resolve().sameRestrictions(
          MobilityProfile.manualWheelchair.limits!,
        ),
        isTrue,
      );
      expect(selection.resolve().pace, TravelPace.normal);
    });

    test('la riga dei vincoli mostra i valori reali', () {
      const manual = MobilitySelection([MobilityProfile.manualWheelchair]);
      expect(
        manual.constraintLine,
        'Salita max 7% · discesa max 10% · cordolo max 3 cm · evita fondo '
        'sconnesso',
      );
      const stroller = MobilitySelection([MobilityProfile.stroller]);
      expect(
        stroller.constraintLine,
        'Salita max 10% · discesa max 15% · cordolo max 6 cm · evita scale',
      );
    });
  });
}
