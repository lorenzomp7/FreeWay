import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/mobility_profile.dart';
import 'package:freeway/models/obstacle.dart';
import 'package:freeway/models/route_preferences.dart';
import 'package:freeway/models/travel_mode.dart';
import 'package:freeway/services/mobility_profile_store.dart';
import 'package:freeway/services/obstacle_avoidance.dart';
import 'package:freeway/services/tts_service.dart';
import 'package:freeway/widgets/search_panel.dart';
import 'package:freeway/widgets/voice_settings_sheet.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

Obstacle obstacle(String type, {String id = 'o'}) =>
    Obstacle(id: id, position: const LatLng(45.54, 10.22), type: type);

const step = 'Gradino che rende impossibile il passaggio';
const signage = 'Mancanza di segnaletica adeguata';
const edited = RoutePreferences(maxUphill: MaxIncline.three);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('«Opzioni» modificate: il mezzo resta', () {
    for (final profile in [
      MobilityProfile.walker,
      MobilityProfile.stroller,
      MobilityProfile.lowVision,
    ]) {
      test('da ${profile.label}: a piedi', () {
        final s = MobilitySelection.afterOptionsEdit(
          MobilitySelection([profile]),
          edited,
          mode: TravelMode.walking,
        );
        expect(s.profiles, [MobilityProfile.custom]);
        expect(s.travelMode, TravelMode.walking);
        expect(s.orsProfile, OrsProfile.footWalking);
        expect(s.resolve().maxUphill, MaxIncline.three);
      });
    }

    test('da carrozzina: sedia a rotelle', () {
      final s = MobilitySelection.afterOptionsEdit(
        const MobilitySelection([MobilityProfile.electricWheelchair]),
        edited,
        mode: TravelMode.wheelchair,
      );
      expect(s.travelMode, TravelMode.wheelchair);
    });

    test('da Ipovedente voce completa e avvisi su tutto restano', () {
      final s = MobilitySelection.afterOptionsEdit(
        const MobilitySelection([MobilityProfile.lowVision]),
        edited,
        mode: TravelMode.walking,
      );
      expect(s.voiceMode, VoiceGuidanceMode.full);
      expect(s.alertAllObstacles, isTrue);
      expect(s.briefVoice(VoiceGuidanceMode.brief), isFalse);
    });

    test('con l\'auto attiva vale il mezzo dei profili sostituiti', () {
      final s = MobilitySelection.afterOptionsEdit(
        const MobilitySelection([MobilityProfile.walker]),
        edited,
        mode: TravelMode.car,
      );
      expect(s.travelMode, TravelMode.walking);
    });

    test('dopo il riavvio resta a piedi, con voce e avvisi', () async {
      final s = MobilitySelection.afterOptionsEdit(
        const MobilitySelection([MobilityProfile.lowVision]),
        edited,
        mode: TravelMode.walking,
      );
      await MobilityProfileStore.save(s.profiles, customBase: s.customBase);
      final loaded = await MobilityProfileStore.load();
      final again = MobilitySelection(
        loaded.profiles,
        custom: edited,
        customBase: loaded.customBase,
      );
      expect(again.travelMode, TravelMode.walking);
      expect(again.voiceMode, VoiceGuidanceMode.full);
      expect(again.alertAllObstacles, isTrue);
    });

    test(
      'dati vecchi senza la chiave: Personalizzato in sedia a rotelle',
      () async {
        SharedPreferences.setMockInitialValues({
          'freeway.mobility_profiles.v1': ['custom'],
          'freeway.mobility_profiles.chosen': true,
        });
        final loaded = await MobilityProfileStore.load();
        expect(loaded.customBase, CustomBase.wheelchair);
        expect(
          MobilitySelection(
            loaded.profiles,
            customBase: loaded.customBase,
          ).travelMode,
          TravelMode.wheelchair,
        );
      },
    );

    test('valore salvato rovinato: predefinito', () {
      expect(CustomBase.fromStrings(['x']), CustomBase.wheelchair);
      expect(
        CustomBase.fromStrings(['boh', 'boh', 'boh']),
        CustomBase.wheelchair,
      );
    });

    test('foglio di prima apertura chiuso: non si richiede più', () async {
      // Come in `_loadMobility`: chiuso senza confermare, resta il predefinito
      // e si salva.
      expect((await MobilityProfileStore.load()).showFirstRunSheet, isTrue);
      await MobilityProfileStore.save(MobilityProfileStore.defaultProfiles);
      expect((await MobilityProfileStore.load()).showFirstRunSheet, isFalse);
    });
  });

  group('voce breve o completa', () {
    test('senza profilo che la impone vale «Voce»', () {
      const s = MobilitySelection([MobilityProfile.walker]);
      expect(s.briefVoice(VoiceGuidanceMode.brief), isTrue);
      expect(s.briefVoice(VoiceGuidanceMode.full), isFalse);
    });

    test('Ipovedente primo: sempre completa; secondo: vale «Voce»', () {
      const first = MobilitySelection([
        MobilityProfile.lowVision,
        MobilityProfile.walker,
      ]);
      const second = MobilitySelection([
        MobilityProfile.walker,
        MobilityProfile.lowVision,
      ]);
      expect(first.briefVoice(VoiceGuidanceMode.brief), isFalse);
      expect(second.briefVoice(VoiceGuidanceMode.brief), isTrue);
    });
  });

  group('alertableObstacles', () {
    final all = [obstacle(step, id: 'a'), obstacle(signage, id: 'b')];

    List<String> ids(TravelMode mode, {bool alertAll = false}) => [
      for (final o in alertableObstacles(
        all,
        alertAll: alertAll,
        mode: mode,
        blockingTypes: kDefaultBlockingTypes,
      ))
        o.id,
    ];

    test('sedia a rotelle e auto: solo quelli che bloccano', () {
      expect(ids(TravelMode.wheelchair), ['a']);
      expect(ids(TravelMode.car), ['a']);
    });

    test('a piedi e con i mezzi: tutti', () {
      expect(ids(TravelMode.walking), ['a', 'b']);
      expect(ids(TravelMode.transit), ['a', 'b']);
    });

    test('alertAll (Ipovedente): tutti anche in sedia a rotelle', () {
      expect(ids(TravelMode.wheelchair, alertAll: true), ['a', 'b']);
    });
  });

  group('riepilogo «Opzioni»', () {
    test('profilo predefinito senza modifiche: niente riepilogo', () {
      for (final p in MobilityProfile.values.where(
        (p) => p != MobilityProfile.custom,
      )) {
        expect(MobilitySelection([p]).optionsSummary, isNull, reason: p.name);
      }
      expect(
        const MobilitySelection([
          MobilityProfile.manualWheelchair,
        ]).optionsSummary,
        isNull,
      );
    });

    test('Personalizzato: confronto con i predefiniti', () {
      const s = MobilitySelection([
        MobilityProfile.custom,
      ], custom: RoutePreferences(avoidRoughSurfaces: true));
      expect(s.optionsSummary, 'Opzioni: niente ciottoli');
      expect(
        const MobilitySelection([MobilityProfile.custom]).optionsSummary,
        isNull,
      );
    });
  });

  group('routeUpdateFor', () {
    const base = RoutePreferences();
    test('solo la velocità: nessun nuovo percorso', () {
      expect(
        routeUpdateFor(base, base.copyWith(pace: TravelPace.slow)),
        RouteUpdate.pace,
      );
    });
    test('limiti o mezzo diversi: ricalcola', () {
      expect(
        routeUpdateFor(base, base.copyWith(maxUphill: MaxIncline.three)),
        RouteUpdate.recalculate,
      );
      expect(
        routeUpdateFor(base, base, modeChanged: true),
        RouteUpdate.recalculate,
      );
    });
    test('niente di cambiato', () {
      expect(routeUpdateFor(base, base), RouteUpdate.none);
    });
  });

  group('nota della voce', () {
    Future<void> open(WidgetTester tester, {String? by}) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VoiceSettingsSheet(
            tts: TtsService(),
            initialLanguage: 'it',
            onLanguageChanged: (_) {},
            onMutedChanged: (_) {},
            voiceSetBy: by,
          ),
        ),
      ),
    );

    testWidgets('con Ipovedente primo compare', (tester) async {
      await open(tester, by: 'Ipovedente');
      expect(find.text('Impostata dal profilo Ipovedente'), findsOneWidget);
    });

    testWidgets('senza profilo che la impone non compare', (tester) async {
      await open(tester);
      expect(find.textContaining('Impostata dal profilo'), findsNothing);
    });
  });

  group('barra dei profili: ultimo profilo', () {
    Future<void> pumpBar(WidgetTester tester, {required bool announce}) =>
        tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(supportsAnnounce: announce),
              child: Scaffold(
                body: MobilityProfileBar(
                  selected: const [MobilityProfile.walker],
                  onChanged: (_) => fail('non si può togliere'),
                ),
              ),
            ),
          ),
        );

    testWidgets('web e iOS: annuncio diretto', (tester) async {
      await pumpBar(tester, announce: true);
      await tester.tap(find.text('Deambulatore o bastone'));
      await tester.pump();
      expect(
        tester.takeAnnouncements(),
        contains(isAccessibilityAnnouncement('Serve almeno un profilo')),
      );
    });

    testWidgets('Android: regione live', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpBar(tester, announce: false);
      await tester.tap(find.text('Deambulatore o bastone'));
      await tester.pump();
      expect(
        find.bySemanticsLabel('Serve almeno un profilo'),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('l\'etichetta non ripete «selezionato»', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpBar(tester, announce: true);
      expect(
        find.bySemanticsLabel(RegExp('selezionato')),
        findsNothing,
      );
      expect(
        find.bySemanticsLabel('Deambulatore o bastone, priorità 1'),
        findsOneWidget,
      );
      handle.dispose();
    });
  });
}
