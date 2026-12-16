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

/// Ciò che «Personalizzato» eredita dal profilo che sostituisce: il mezzo
/// (sedia a rotelle o a piedi) e, per «Ipovedente», voce completa e avvisi su
/// tutti gli ostacoli.
class CustomBase {
  const CustomBase({
    this.orsProfile = OrsProfile.wheelchair,
    this.voiceMode,
    this.alertAllObstacles = false,
  });

  /// Come prima dei profili: «Personalizzato» è in sedia a rotelle.
  static const CustomBase wheelchair = CustomBase();

  final OrsProfile orsProfile;
  final VoiceGuidanceMode? voiceMode;
  final bool alertAllObstacles;

  @override
  bool operator ==(Object other) =>
      other is CustomBase &&
      other.orsProfile == orsProfile &&
      other.voiceMode == voiceMode &&
      other.alertAllObstacles == alertAllObstacles;

  @override
  int get hashCode => Object.hash(orsProfile, voiceMode, alertAllObstacles);

  /// Per il salvataggio: mezzo, voce (vuota se libera), avvisi.
  List<String> toStrings() => [
    orsProfile.name,
    voiceMode?.name ?? '',
    alertAllObstacles.toString(),
  ];

  /// Un valore mancante o strano prende quello predefinito.
  static CustomBase fromStrings(List<String>? raw) {
    if (raw == null || raw.length < 3) return wheelchair;
    OrsProfile ors = OrsProfile.wheelchair;
    for (final p in OrsProfile.values) {
      if (p.name == raw[0]) ors = p;
    }
    VoiceGuidanceMode? voice;
    for (final v in VoiceGuidanceMode.values) {
      if (v.name == raw[1]) voice = v;
    }
    return CustomBase(
      orsProfile: ors,
      voiceMode: voice,
      alertAllObstacles: raw[2] == 'true',
    );
  }
}

/// I profili scelti, in ordine di priorità, e le «Opzioni» del profilo
/// [MobilityProfile.custom].
class MobilitySelection {
  const MobilitySelection(
    this.profiles, {
    this.custom = RoutePreferences.defaults,
    this.customBase = CustomBase.wheelchair,
  });

  /// Le «Opzioni» modificate al posto di [current]: i profili diventano il
  /// solo «Personalizzato», che resta nello stesso mezzo (a piedi o in sedia a
  /// rotelle) e, per «Ipovedente», con voce e avvisi di prima. Il mezzo è
  /// quello attivo ([mode]) se è a piedi o in sedia a rotelle, altrimenti
  /// quello dei profili sostituiti.
  factory MobilitySelection.afterOptionsEdit(
    MobilitySelection current,
    RoutePreferences chosen, {
    required TravelMode mode,
  }) {
    final ors = switch (mode) {
      TravelMode.walking => OrsProfile.footWalking,
      TravelMode.wheelchair => OrsProfile.wheelchair,
      _ => current.orsProfile,
    };
    return MobilitySelection(
      const [MobilityProfile.custom],
      custom: chosen,
      customBase: CustomBase(
        orsProfile: ors,
        voiceMode: current.voiceMode,
        alertAllObstacles: current.alertAllObstacles,
      ),
    );
  }

  /// Mai vuota: il primo ha la priorità.
  final List<MobilityProfile> profiles;
  final RoutePreferences custom;

  /// Mezzo, voce e avvisi di «Personalizzato».
  final CustomBase customBase;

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
      profiles.any((p) => _orsOf(p) == OrsProfile.wheelchair)
      ? OrsProfile.wheelchair
      : profiles.isEmpty
      ? _orsOf(primary)
      : OrsProfile.footWalking;

  OrsProfile _orsOf(MobilityProfile profile) =>
      profile == MobilityProfile.custom
      ? customBase.orsProfile
      : profile.orsProfile;

  /// Il mezzo che segue i profili: sedia a rotelle o a piedi.
  TravelMode get travelMode => orsProfile == OrsProfile.wheelchair
      ? TravelMode.wheelchair
      : TravelMode.walking;

  /// Voce e avvisi valgono solo per il primo profilo.
  VoiceGuidanceMode? get voiceMode => primary == MobilityProfile.custom
      ? customBase.voiceMode
      : primary.voiceMode;
  bool get alertAllObstacles => primary == MobilityProfile.custom
      ? customBase.alertAllObstacles
      : primary.alertAllObstacles;

  /// Le indicazioni a voce sono brevi: la voce imposta dal primo profilo, se
  /// c'è, altrimenti la scelta fatta in «Voce» ([setting]).
  bool briefVoice(VoiceGuidanceMode setting) =>
      (voiceMode ?? setting) == VoiceGuidanceMode.brief;

  /// Le «Opzioni» diverse da quelle dei profili scelti, per il riepilogo;
  /// `null` se non c'è nulla di cambiato. Con «Personalizzato» il confronto è
  /// con i limiti predefiniti.
  String? get optionsSummary {
    final base = profiles.contains(MobilityProfile.custom)
        ? RoutePreferences.defaults
        : resolve();
    final text = resolve().summaryAgainst(base);
    return text.isEmpty ? null : 'Opzioni: $text';
  }

  /// I limiti in una riga, per chi sceglie i profili: i nomi in ordine di
  /// priorità, poi i limiti (discesa e scale solo quando applicabili).
  String get constraintLine {
    final prefs = resolve();
    final names = (profiles.isEmpty ? [primary] : profiles).map((p) => p.label);
    return [
      names.join(' + '),
      'salita ≤ ${prefs.maxUphill.label}',
      if (prefs.maxDownhill != RoutePreferences.defaults.maxDownhill)
        'discesa ≤ ${prefs.maxDownhill.label}',
      if (prefs.maxKerbUp == prefs.maxKerbDown)
        'cordolo ≤ ${prefs.maxKerbUp.label}'
      else ...[
        'cordolo da salire ≤ ${prefs.maxKerbUp.label}',
        'cordolo da scendere ≤ ${prefs.maxKerbDown.label}',
      ],
      if (prefs.avoidStepsOnFoot) 'evita scale',
      if (prefs.avoidRoughSurfaces) 'evita pavé',
    ].join(' · ');
  }
}

/// Che cosa fare del percorso quando cambiano i limiti.
enum RouteUpdate { none, pace, recalculate }

/// Il percorso va ricalcolato se cambiano i limiti o il mezzo ([modeChanged]);
/// se cambia solo la velocità bastano nuovi tempi (`RoutingService.withPaceRanked`).
RouteUpdate routeUpdateFor(
  RoutePreferences before,
  RoutePreferences after, {
  bool modeChanged = false,
}) {
  if (modeChanged || !after.sameRestrictions(before)) {
    return RouteUpdate.recalculate;
  }
  return after.pace != before.pace ? RouteUpdate.pace : RouteUpdate.none;
}
