import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/mobility_profile.dart';
import 'package:freeway/models/route_preferences.dart';
import 'package:freeway/models/travel_mode.dart';
import 'package:freeway/services/mobility_profile_store.dart';
import 'package:freeway/widgets/mobility_profile_sheet.dart';
import 'package:freeway/widgets/search_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('MobilitySelection: casi limite', () {
    test('lista vuota: ricade sulla carrozzina manuale, senza eccezioni', () {
      const empty = MobilitySelection([]);
      expect(empty.primary, MobilityProfile.manualWheelchair);
      expect(empty.travelMode, TravelMode.wheelchair);
      expect(empty.voiceMode, isNull);
      expect(empty.alertAllObstacles, isFalse);
      expect(
        empty.resolve().sameRestrictions(
          MobilityProfile.manualWheelchair.limits!,
        ),
        isTrue,
      );
      expect(empty.constraintLine, isNotEmpty);
    });

    test('solo profili a piedi: foot-walking e mezzo a piedi', () {
      const s = MobilitySelection([
        MobilityProfile.walker,
        MobilityProfile.stroller,
      ]);
      expect(s.orsProfile, OrsProfile.footWalking);
      expect(s.travelMode, TravelMode.walking);
      // Il deambulatore impone la velocità lenta anche in seconda posizione.
      expect(s.resolve().pace, TravelPace.slow);
    });

    test('«Personalizzato» da solo usa le Opzioni, in sedia a rotelle', () {
      const s = MobilitySelection([
        MobilityProfile.custom,
      ], custom: RoutePreferences(maxUphill: MaxIncline.three));
      expect(s.resolve().maxUphill, MaxIncline.three);
      expect(s.travelMode, TravelMode.wheelchair);
      expect(s.constraintLine, startsWith('Personalizzato · salita ≤ 3%'));
    });

    test('la priorità non cambia i limiti, solo voce e avvisi', () {
      const a = MobilitySelection([
        MobilityProfile.lowVision,
        MobilityProfile.walker,
      ]);
      const b = MobilitySelection([
        MobilityProfile.walker,
        MobilityProfile.lowVision,
      ]);
      expect(a.resolve().sameRestrictions(b.resolve()), isTrue);
      expect(a.alertAllObstacles, isTrue);
      expect(b.alertAllObstacles, isFalse);
      expect(b.voiceMode, isNull);
    });

    test('cordoli diversi su e giù: la riga li distingue', () {
      const s = MobilitySelection(
        [MobilityProfile.custom],
        custom: RoutePreferences(
          maxKerbUp: MaxKerb.three,
          maxKerbDown: MaxKerb.six,
        ),
      );
      expect(s.constraintLine, contains('cordolo da salire ≤'));
      expect(s.constraintLine, contains('cordolo da scendere ≤'));
    });
  });

  group('MobilityProfileStore: dati strani', () {
    test(
      'valore salvato di tipo sbagliato: predefinito, nessuna eccezione',
      () async {
        SharedPreferences.setMockInitialValues({
          'freeway.mobility_profiles.v1': 'walker',
        });
        final loaded = await MobilityProfileStore.load();
        expect(loaded.profiles, [MobilityProfile.manualWheelchair]);
        expect(loaded.showFirstRunSheet, isTrue);
      },
    );

    test(
      'profili salvati ma «chosen» assente: il foglio si ripresenta',
      () async {
        SharedPreferences.setMockInitialValues({
          'freeway.mobility_profiles.v1': ['stroller'],
        });
        final loaded = await MobilityProfileStore.load();
        expect(loaded.profiles, [MobilityProfile.stroller]);
        expect(loaded.showFirstRunSheet, isTrue);
      },
    );

    test('l\'ordine salvato si conserva con 6 profili', () async {
      final all = MobilityProfile.values.reversed.toList();
      await MobilityProfileStore.save(all);
      final loaded = await MobilityProfileStore.load();
      expect(loaded.profiles, all);
    });

    test(
      'migrazione: solo la velocità cambiata conta come modificata',
      () async {
        await const RoutePreferences(pace: TravelPace.slow).save();
        final loaded = await MobilityProfileStore.load();
        expect(loaded.profiles, [MobilityProfile.custom]);
        expect(loaded.showFirstRunSheet, isFalse);
      },
    );

    test(
      'lettura delle Opzioni che fallisce: predefinito con foglio',
      () async {
        SharedPreferences.setMockInitialValues({});
        final loaded = await MobilityProfileStore.load(
          loadOptions: () async => throw StateError('rotto'),
        );
        expect(loaded.profiles, [MobilityProfile.manualWheelchair]);
        expect(loaded.showFirstRunSheet, isTrue);
      },
    );
  });

  group('barra e foglio dei profili', () {
    testWidgets('l\'ultimo profilo non si può togliere', (tester) async {
      final calls = <List<MobilityProfile>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MobilityProfileBar(
              selected: const [MobilityProfile.walker],
              onChanged: calls.add,
            ),
          ),
        ),
      );
      await tester.tap(find.text('Deambulatore o bastone'));
      await tester.pump();
      expect(calls, isEmpty);
    });

    testWidgets('togliendo il primo, il secondo passa in priorità', (
      tester,
    ) async {
      final calls = <List<MobilityProfile>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MobilityProfileBar(
              selected: const [
                MobilityProfile.lowVision,
                MobilityProfile.stroller,
              ],
              onChanged: calls.add,
            ),
          ),
        ),
      );
      await tester.tap(find.text('Ipovedente'));
      await tester.pump();
      expect(calls.single, [MobilityProfile.stroller]);
    });

    testWidgets('schermo stretto e testo grande: nessun overflow', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 640),
              textScaler: TextScaler.linear(2),
            ),
            child: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    MobilityProfileBar(
                      selected: MobilityProfile.values,
                      onChanged: (_) {},
                    ),
                    MobilityConstraintLine(
                      selection: const MobilitySelection(
                        MobilityProfile.values,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('il foglio: Conferma restituisce la scelta', (tester) async {
      List<MobilityProfile>? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await showMobilityProfileSheet(
                context,
                const [MobilityProfile.manualWheelchair],
              ),
              child: const Text('apri'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('apri'));
      await tester.pumpAndSettle();
      expect(find.text('Come ti sposti?'), findsOneWidget);
      await tester.tap(find.text('Ipovedente'));
      await tester.pump();
      await tester.tap(find.text('Conferma'));
      await tester.pumpAndSettle();
      expect(result, [
        MobilityProfile.manualWheelchair,
        MobilityProfile.lowVision,
      ]);
    });

    testWidgets('il foglio chiuso senza confermare restituisce null', (
      tester,
    ) async {
      var called = false;
      List<MobilityProfile>? result = const [];
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showMobilityProfileSheet(context, const [
                  MobilityProfile.manualWheelchair,
                ]);
                called = true;
              },
              child: const Text('apri'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('apri'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(called, isTrue);
      expect(result, isNull);
    });
  });
}
