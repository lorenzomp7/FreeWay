import 'package:flutter/material.dart';

import '../services/tts_service.dart' show VoiceGuidanceMode;
import 'route_preferences.dart';
import 'travel_mode.dart';

/// Profilo di OpenRouteService usato per il percorso.
enum OrsProfile { wheelchair, footWalking }

/// «Come ti sposti»: ogni profilo porta con sé i limiti di pendenza e
/// cordolo, il fondo da evitare, la velocità e il profilo di
/// OpenRouteService. Si possono scegliere più profili: vedi
/// [MobilitySelection].
enum MobilityProfile {
  manualWheelchair(
    'Carrozzina manuale',
    Icons.accessible_rounded,
    RoutePreferences(avoidRoughSurfaces: true),
    OrsProfile.wheelchair,
  ),
  electricWheelchair(
    'Carrozzina elettrica',
    Icons.accessible_forward_rounded,
    RoutePreferences(
      maxUphill: MaxIncline.ten,
      maxKerbUp: MaxKerb.six,
      maxKerbDown: MaxKerb.six,
    ),
    OrsProfile.wheelchair,
  ),
  walker(
    'Deambulatore o bastone',
    Icons.elderly_rounded,
    RoutePreferences(
      maxUphill: MaxIncline.ten,
      maxKerbUp: MaxKerb.ten,
      maxKerbDown: MaxKerb.ten,
      avoidRoughSurfaces: true,
      pace: TravelPace.slow,
      avoidStepsOnFoot: true,
    ),
    OrsProfile.footWalking,
  ),
  stroller(
    'Passeggino',
    Icons.child_friendly_rounded,
    RoutePreferences(
      maxUphill: MaxIncline.ten,
      maxDownhill: MaxIncline.fifteen,
      maxKerbUp: MaxKerb.six,
      maxKerbDown: MaxKerb.six,
      avoidStepsOnFoot: true,
    ),
    OrsProfile.footWalking,
  ),
  lowVision(
    'Ipovedente',
    Icons.visibility_off_rounded,
    RoutePreferences(
      maxUphill: MaxIncline.fifteen,
      maxDownhill: MaxIncline.fifteen,
      maxKerbUp: MaxKerb.ten,
      maxKerbDown: MaxKerb.ten,
      avoidStepsOnFoot: true,
    ),
    OrsProfile.footWalking,
    voiceMode: VoiceGuidanceMode.full,
    alertAllObstacles: true,
  ),

  /// Le «Opzioni del percorso» scelte dall'utente: nessun limite proprio.
  custom('Personalizzato', Icons.tune_rounded, null, OrsProfile.wheelchair);

  const MobilityProfile(
    this.label,
    this.icon,
    this.limits,
    this.orsProfile, {
    this.voiceMode,
    this.alertAllObstacles = false,
  });

  final String label;
  final IconData icon;

  /// Limiti del profilo; `null` per [custom], che usa le «Opzioni».
  final RoutePreferences? limits;
  final OrsProfile orsProfile;

  /// Voce delle indicazioni imposta dal profilo; `null`: vale la scelta fatta
  /// in «Voce».
  final VoiceGuidanceMode? voiceMode;

  /// Avvisa in navigazione di tutti gli ostacoli, non solo di quelli che
  /// l'utente non può superare.
  final bool alertAllObstacles;
}

/// I profili scelti, in ordine di priorità, e le «Opzioni» del profilo
/// [MobilityProfile.custom].
class MobilitySelection {
  const MobilitySelection(
    this.profiles, {
    this.custom = RoutePreferences.defaults,
  });

  /// Mai vuota: il primo ha la priorità.
  final List<MobilityProfile> profiles;
  final RoutePreferences custom;

  MobilityProfile get primary =>
      profiles.isEmpty ? MobilityProfile.manualWheelchair : profiles.first;

  RoutePreferences _limitsOf(MobilityProfile profile) =>
      profile == MobilityProfile.custom ? custom : profile.limits!;

  /// I limiti da usare con più profili: il più prudente tra i profili
  /// (pendenze e cordoli più bassi, larghezza più alta, fondo e scale
  /// evitati se li evita uno solo, velocità più lenta, ostacoli bloccanti
  /// uniti).
  RoutePreferences resolve() {
    final all = [
      for (final profile
          in profiles.isEmpty
              ? const [MobilityProfile.manualWheelchair]
              : profiles)
        _limitsOf(profile),
    ];
    var result = all.first;
    for (final next in all.skip(1)) {
      result = RoutePreferences(
        maxUphill: next.maxUphill.percent < result.maxUphill.percent
            ? next.maxUphill
            : result.maxUphill,
        maxDownhill: next.maxDownhill.percent < result.maxDownhill.percent
            ? next.maxDownhill
            : result.maxDownhill,
        maxKerbUp: next.maxKerbUp.meters < result.maxKerbUp.meters
            ? next.maxKerbUp
            : result.maxKerbUp,
        maxKerbDown: next.maxKerbDown.meters < result.maxKerbDown.meters
            ? next.maxKerbDown
            : result.maxKerbDown,
        // `MinWidth.none` è il primo: la larghezza più alta ha l'indice
        // maggiore.
        minWidth: next.minWidth.index > result.minWidth.index
            ? next.minWidth
            : result.minWidth,
        avoidRoughSurfaces:
            result.avoidRoughSurfaces || next.avoidRoughSurfaces,
        pace: next.pace.factor < result.pace.factor ? next.pace : result.pace,
        avoidStepsOnFoot: result.avoidStepsOnFoot || next.avoidStepsOnFoot,
        blockingTypes: {...result.blockingTypes, ...next.blockingTypes},
      );
    }
    return result;
  }

  /// La carrozzina vince sui profili a piedi.
  OrsProfile get orsProfile =>
      profiles.any((p) => p.orsProfile == OrsProfile.wheelchair)
      ? OrsProfile.wheelchair
      : profiles.isEmpty
      ? primary.orsProfile
      : OrsProfile.footWalking;

  /// Il mezzo che segue i profili: sedia a rotelle o a piedi.
  TravelMode get travelMode => orsProfile == OrsProfile.wheelchair
      ? TravelMode.wheelchair
      : TravelMode.walking;

  /// Voce e avvisi valgono solo per il primo profilo.
  VoiceGuidanceMode? get voiceMode => primary.voiceMode;
  bool get alertAllObstacles => primary.alertAllObstacles;

  /// I limiti in una riga, per chi sceglie i profili.
  String get constraintLine {
    final prefs = resolve();
    return [
      'Salita max ${prefs.maxUphill.label}',
      'discesa max ${prefs.maxDownhill.label}',
      if (prefs.maxKerbUp == prefs.maxKerbDown)
        'cordolo max ${prefs.maxKerbUp.label}'
      else ...[
        'cordolo da salire max ${prefs.maxKerbUp.label}',
        'cordolo da scendere max ${prefs.maxKerbDown.label}',
      ],
      if (prefs.avoidStepsOnFoot) 'evita scale',
      if (prefs.avoidRoughSurfaces) 'evita fondo sconnesso',
    ].join(' · ');
  }
}
