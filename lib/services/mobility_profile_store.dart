import 'package:shared_preferences/shared_preferences.dart';

import '../models/mobility_profile.dart';
import '../models/route_preferences.dart';

/// Profili di mobilità scelti e se serve il foglio di prima apertura.
class StoredMobility {
  const StoredMobility(
    this.profiles, {
    required this.showFirstRunSheet,
    this.customBase = CustomBase.wheelchair,
  });

  final List<MobilityProfile> profiles;

  /// Mezzo, voce e avvisi di «Personalizzato».
  final CustomBase customBase;
  final bool showFirstRunSheet;
}

/// Salvataggio dei profili di mobilità scelti, nell'ordine di priorità.
class MobilityProfileStore {
  /// Lista ordinata dei nomi dei profili.
  static const String storageKey = 'freeway.mobility_profiles.v1';

  /// `true` dopo la prima scelta (o dopo la migrazione delle «Opzioni»).
  static const String chosenKey = 'freeway.mobility_profiles.chosen';

  /// Mezzo, voce e avvisi di «Personalizzato»; se manca è la sedia a rotelle,
  /// come prima di questa chiave.
  static const String customBaseKey = 'freeway.mobility_profiles.custom_base';

  static const List<MobilityProfile> defaultProfiles = [
    MobilityProfile.manualWheelchair,
  ];

  static Future<StoredMobility> load({
    Future<SharedPreferences> Function()? preferences,
    Future<RoutePreferences> Function()? loadOptions,
  }) async {
    try {
      final prefs = await (preferences ?? SharedPreferences.getInstance)();
      final raw = prefs.getStringList(storageKey);
      if (raw != null) {
        // Nomi sconosciuti e ripetuti si scartano; vuota = predefinito.
        final profiles = <MobilityProfile>[];
        for (final name in raw) {
          for (final profile in MobilityProfile.values) {
            if (profile.name == name && !profiles.contains(profile)) {
              profiles.add(profile);
            }
          }
        }
        return StoredMobility(
          profiles.isEmpty ? defaultProfiles : profiles,
          showFirstRunSheet: prefs.getBool(chosenKey) != true,
          customBase: CustomBase.fromStrings(
            prefs.getStringList(customBaseKey),
          ),
        );
      }
      // Prima volta con i profili: chi aveva già cambiato le «Opzioni» le
      // ritrova come «Personalizzato», senza foglio.
      final options =
          await (loadOptions ??
              () => RoutePreferences.load(preferences: () async => prefs))();
      final changed =
          !(options.sameRestrictions(RoutePreferences.defaults) &&
              options.pace == RoutePreferences.defaults.pace);
      if (changed) {
        await save(const [
          MobilityProfile.custom,
        ], preferences: () async => prefs);
        return const StoredMobility([
          MobilityProfile.custom,
        ], showFirstRunSheet: false);
      }
      return const StoredMobility(defaultProfiles, showFirstRunSheet: true);
    } catch (_) {
      return const StoredMobility(defaultProfiles, showFirstRunSheet: true);
    }
  }

  static Future<void> save(
    List<MobilityProfile> profiles, {
    CustomBase customBase = CustomBase.wheelchair,
    Future<SharedPreferences> Function()? preferences,
  }) async {
    try {
      final prefs = await (preferences ?? SharedPreferences.getInstance)();
      await prefs.setStringList(storageKey, [for (final p in profiles) p.name]);
      await prefs.setStringList(customBaseKey, customBase.toStrings());
      await prefs.setBool(chosenKey, true);
    } catch (_) {
      // La scelta vale comunque fino alla chiusura.
    }
  }
}
