import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../services/route_warnings.dart' show SlopeLimits;

/// Pendenza massima che si riesce a fare in sedia a rotelle, in salita o in
/// discesa.
enum MaxIncline {
  three(3, '3%'),
  six(6, '6%'),
  seven(7, '7%'),
  ten(10, '10%'),
  fifteen(15, '15%');

  const MaxIncline(this.percent, this.label);

  final int percent;
  final String label;
}

/// Altezza massima di un cordolo o di un gradino ribassato.
enum MaxKerb {
  three(0.03, '3 cm'),
  six(0.06, '6 cm'),
  ten(0.10, '10 cm');

  const MaxKerb(this.meters, this.label);

  final double meters;
  final String label;
}

/// Larghezza minima di un passaggio: OpenRouteService evita quelli più
/// stretti, dove la larghezza è segnata su OpenStreetMap.
enum MinWidth {
  none(null, 'Nessuna'),
  cm70(0.7, '70 cm'),
  cm80(0.8, '80 cm'),
  cm90(0.9, '90 cm'),
  cm120(1.2, '1,2 m');

  const MinWidth(this.meters, this.label);

  /// `null`: nessun limite.
  final double? meters;
  final String label;
}

/// Velocità personale: corregge i tempi calcolati dal servizio dei percorsi,
/// come il passo usato da Google Maps per le stime a piedi.
enum TravelPace {
  slow('Lenta', 0.75),
  normal('Normale', 1),
  fast('Veloce', 1.25);

  const TravelPace(this.label, this.factor);

  final String label;

  /// Rapporto con la velocità normale: i tempi si dividono per questo.
  final double factor;
}

/// "Opzioni del percorso", come "Route options" di Google Maps ma pensate
/// per la sedia a rotelle.
///
/// I valori predefiniti sono quelli del profilo «carrozzina manuale» di
/// Route4U: salita fino al 7%, discesa fino al 10%, cordoli di 3 cm da
/// salire e da scendere, passaggi larghi almeno 70 cm.
class RoutePreferences {
  const RoutePreferences({
    this.maxUphill = MaxIncline.seven,
    this.maxDownhill = MaxIncline.ten,
    this.maxKerbUp = MaxKerb.three,
    this.maxKerbDown = MaxKerb.three,
    this.minWidth = MinWidth.cm70,
    this.avoidRoughSurfaces = false,
    this.pace = TravelPace.normal,
    this.avoidStepsOnFoot = false,
  });

  /// Pendenza massima in salita e in discesa, nel verso di marcia.
  final MaxIncline maxUphill;
  final MaxIncline maxDownhill;

  /// Cordolo più alto che si riesce a salire e a scendere.
  final MaxKerb maxKerbUp;
  final MaxKerb maxKerbDown;

  /// Larghezza minima dei passaggi (solo in sedia a rotelle).
  final MinWidth minWidth;

  /// Evita ciottoli, ghiaia e sterrato.
  final bool avoidRoughSurfaces;
  final TravelPace pace;

  /// A piedi: niente scale (passeggino, deambulatore, bastone). In sedia a
  /// rotelle le scale si evitano sempre.
  final bool avoidStepsOnFoot;

  static const RoutePreferences defaults = RoutePreferences();

  /// La pendenza più bassa tra salita e discesa: OpenRouteService e Valhalla
  /// hanno un solo limite, che vale nei due versi.
  MaxIncline get strictestIncline =>
      maxUphill.percent <= maxDownhill.percent ? maxUphill : maxDownhill;

  /// Il cordolo più basso tra salita e discesa: OpenRouteService ha un solo
  /// `maximum_sloped_kerb`, senza verso.
  MaxKerb get strictestKerb =>
      maxKerbUp.meters <= maxKerbDown.meters ? maxKerbUp : maxKerbDown;

  /// Limiti di pendenza nel verso di marcia, per gli avvisi sul percorso.
  SlopeLimits get slopeLimits =>
      SlopeLimits(uphill: maxUphill.percent, downhill: maxDownhill.percent);

  /// OpenRouteService accetta per `maximum_incline` solo 3, 6, 10 e 15:
  /// il valore più grande che non supera [percent] (7 → 6), almeno 3.
  static int orsIncline(int percent) {
    var result = 3;
    for (final allowed in const [3, 6, 10, 15]) {
      if (allowed <= percent) result = allowed;
    }
    return result;
  }

  /// I limiti della sedia a rotelle sono quelli predefiniti: serve solo al
  /// riepilogo, i limiti si mandano sempre.
  bool get hasDefaultRestrictions => sameWheelchairRestrictions(defaults);

  /// Stessi limiti per la sedia a rotelle (pendenze, cordoli, larghezza,
  /// fondo).
  bool sameWheelchairRestrictions(RoutePreferences other) =>
      maxUphill == other.maxUphill &&
      maxDownhill == other.maxDownhill &&
      maxKerbUp == other.maxKerbUp &&
      maxKerbDown == other.maxKerbDown &&
      minWidth == other.minWidth &&
      avoidRoughSurfaces == other.avoidRoughSurfaces;

  /// Cambiano il percorso (non solo i tempi).
  bool sameRestrictions(RoutePreferences other) =>
      sameWheelchairRestrictions(other) &&
      avoidStepsOnFoot == other.avoidStepsOnFoot;

  RoutePreferences copyWith({
    MaxIncline? maxUphill,
    MaxIncline? maxDownhill,
    MaxKerb? maxKerbUp,
    MaxKerb? maxKerbDown,
    MinWidth? minWidth,
    bool? avoidRoughSurfaces,
    TravelPace? pace,
    bool? avoidStepsOnFoot,
  }) => RoutePreferences(
    maxUphill: maxUphill ?? this.maxUphill,
    maxDownhill: maxDownhill ?? this.maxDownhill,
    maxKerbUp: maxKerbUp ?? this.maxKerbUp,
    maxKerbDown: maxKerbDown ?? this.maxKerbDown,
    minWidth: minWidth ?? this.minWidth,
    avoidRoughSurfaces: avoidRoughSurfaces ?? this.avoidRoughSurfaces,
    pace: pace ?? this.pace,
    avoidStepsOnFoot: avoidStepsOnFoot ?? this.avoidStepsOnFoot,
  );

  /// Limiti del profilo carrozzina di OpenRouteService
  /// (`options.profile_params.restrictions`). La pendenza è la più bassa
  /// tra salita e discesa (il verso di marcia lo controlla l'app con i dati
  /// `steepness`), il cordolo il più basso (i cordoli nel verso di marcia li
  /// segnala `KerbService`).
  Map<String, Object> get orsRestrictions => {
    'maximum_incline': orsIncline(strictestIncline.percent),
    'maximum_sloped_kerb': strictestKerb.meters,
    if (minWidth.meters case final double width) 'minimum_width': width,
    if (avoidRoughSurfaces) ...{
      'surface_type': 'paving_stones',
      'smoothness_type': 'good',
    },
  };

  /// Riassunto breve delle scelte per la sedia a rotelle diverse da quelle
  /// predefinite.
  String get summary => [
    if (maxUphill != defaults.maxUphill) 'salita max ${maxUphill.label}',
    if (maxDownhill != defaults.maxDownhill)
      'discesa max ${maxDownhill.label}',
    if (maxKerbUp != defaults.maxKerbUp)
      'cordolo da salire max ${maxKerbUp.label}',
    if (maxKerbDown != defaults.maxKerbDown)
      'cordolo da scendere max ${maxKerbDown.label}',
    if (minWidth != defaults.minWidth)
      minWidth == MinWidth.none
          ? 'senza larghezza minima'
          : 'larghezza min ${minWidth.label}',
    if (avoidRoughSurfaces) 'niente ciottoli',
    if (pace != TravelPace.normal) 'velocità ${pace.label.toLowerCase()}',
  ].join(' · ');

  /// Le scelte in JSON, con i nomi degli enum.
  Map<String, Object> toJson() => {
    'uphill': maxUphill.name,
    'downhill': maxDownhill.name,
    'kerbUp': maxKerbUp.name,
    'kerbDown': maxKerbDown.name,
    'minWidth': minWidth.name,
    'rough': avoidRoughSurfaces,
    'pace': pace.name,
    'avoidSteps': avoidStepsOnFoot,
  };

  /// Un campo mancante o sconosciuto prende il valore predefinito.
  static RoutePreferences fromJson(Map<String, dynamic> json) {
    bool flag(Object? value, bool fallback) =>
        value is bool ? value : fallback;
    return RoutePreferences(
      maxUphill: _byName(MaxIncline.values, json['uphill']) ??
          defaults.maxUphill,
      maxDownhill: _byName(MaxIncline.values, json['downhill']) ??
          defaults.maxDownhill,
      maxKerbUp: _byName(MaxKerb.values, json['kerbUp']) ??
          defaults.maxKerbUp,
      maxKerbDown: _byName(MaxKerb.values, json['kerbDown']) ??
          defaults.maxKerbDown,
      minWidth: _byName(MinWidth.values, json['minWidth']) ??
          defaults.minWidth,
      avoidRoughSurfaces: flag(json['rough'], defaults.avoidRoughSurfaces),
      pace: _byName(TravelPace.values, json['pace']) ?? defaults.pace,
      avoidStepsOnFoot: flag(json['avoidSteps'], defaults.avoidStepsOnFoot),
    );
  }

  /// Le scelte salvate dalle versioni precedenti: pendenza, cordoli, fondo e
  /// velocità. I vecchi predefiniti (6%, 6 cm) diventano il profilo
  /// carrozzina manuale; un valore scelto vale in salita e in discesa.
  /// Larghezza minima e scale prendono i valori predefiniti.
  static RoutePreferences _fromLegacy(List<String> raw) {
    final incline = _byName(MaxIncline.values, raw[0]);
    final kerb = _byName(MaxKerb.values, raw[1]);
    final chosenIncline = incline == MaxIncline.six ? null : incline;
    final chosenKerb = kerb == MaxKerb.six ? null : kerb;
    return defaults.copyWith(
      maxUphill: chosenIncline,
      maxDownhill: chosenIncline,
      maxKerbUp: chosenKerb,
      maxKerbDown: chosenKerb,
      avoidRoughSurfaces: raw[2] == 'true',
      pace: _byName(TravelPace.values, raw[3]),
    );
  }

  static T? _byName<T extends Enum>(List<T> values, Object? name) {
    for (final value in values) {
      if (value.name == name) return value;
    }
    return null;
  }

  /// Chiave del salvataggio, in JSON.
  static const String storageKey = 'freeway.route_preferences.v2';

  /// Chiave delle versioni precedenti: lista di quattro testi (pendenza,
  /// cordoli, fondo, velocità).
  static const String legacyStorageKey = 'freeway.route_preferences';

  static Future<RoutePreferences> load({
    Future<SharedPreferences> Function()? preferences,
  }) async {
    try {
      final prefs = await (preferences ?? SharedPreferences.getInstance)();
      final raw = prefs.getString(storageKey);
      if (raw != null) {
        final data = jsonDecode(raw);
        return data is Map<String, dynamic> ? fromJson(data) : defaults;
      }
      final legacy = prefs.getStringList(legacyStorageKey);
      if (legacy != null && legacy.length == 4) return _fromLegacy(legacy);
      return defaults;
    } catch (_) {
      return defaults;
    }
  }

  Future<void> save({Future<SharedPreferences> Function()? preferences}) async {
    try {
      final prefs = await (preferences ?? SharedPreferences.getInstance)();
      await prefs.setString(storageKey, jsonEncode(toJson()));
      await prefs.remove(legacyStorageKey);
    } catch (_) {
      // Le scelte valgono comunque fino alla chiusura.
    }
  }
}
