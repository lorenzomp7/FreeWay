import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/mobility_profile.dart';
import 'package:freeway/models/route_preferences.dart';
import 'package:freeway/services/mobility_profile_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('senza dati: carrozzina manuale e foglio di prima apertura', () async {
    final loaded = await MobilityProfileStore.load();
    expect(loaded.profiles, [MobilityProfile.manualWheelchair]);
    expect(loaded.showFirstRunSheet, isTrue);
  });

  test('salva e rilegge i profili nell\'ordine di priorità', () async {
    await MobilityProfileStore.save([
      MobilityProfile.lowVision,
      MobilityProfile.stroller,
    ]);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('freeway.mobility_profiles.v1'), [
      'lowVision',
      'stroller',
    ]);
    final loaded = await MobilityProfileStore.load();
    expect(loaded.profiles, [
      MobilityProfile.lowVision,
      MobilityProfile.stroller,
    ]);
    // Dopo aver scelto, il foglio non si ripresenta.
    expect(loaded.showFirstRunSheet, isFalse);
  });

  test('un nome sconosciuto si ignora', () async {
    SharedPreferences.setMockInitialValues({
      'freeway.mobility_profiles.v1': ['hoverboard', 'walker', 'walker'],
      'freeway.mobility_profiles.chosen': true,
    });
    final loaded = await MobilityProfileStore.load();
    expect(loaded.profiles, [MobilityProfile.walker]);
  });

  test('lista vuota: profilo predefinito', () async {
    SharedPreferences.setMockInitialValues({
      'freeway.mobility_profiles.v1': <String>['boh'],
      'freeway.mobility_profiles.chosen': true,
    });
    final loaded = await MobilityProfileStore.load();
    expect(loaded.profiles, [MobilityProfile.manualWheelchair]);
    expect(loaded.showFirstRunSheet, isFalse);
  });

  test(
    'migrazione: opzioni salvate diverse dai predefiniti -> Personalizzato',
    () async {
      await const RoutePreferences(maxUphill: MaxIncline.three).save();
      final loaded = await MobilityProfileStore.load();
      expect(loaded.profiles, [MobilityProfile.custom]);
      expect(loaded.showFirstRunSheet, isFalse);
      // Alla lettura successiva la scelta è già salvata.
      final again = await MobilityProfileStore.load();
      expect(again.profiles, [MobilityProfile.custom]);
      expect(again.showFirstRunSheet, isFalse);
    },
  );

  test(
    'migrazione: opzioni predefinite -> carrozzina manuale con foglio',
    () async {
      await RoutePreferences.defaults.save();
      final loaded = await MobilityProfileStore.load();
      expect(loaded.profiles, [MobilityProfile.manualWheelchair]);
      expect(loaded.showFirstRunSheet, isTrue);
    },
  );
}
