import 'package:shared_preferences/shared_preferences.dart';

/// Preferenze di accessibilità della mappa, sul dispositivo: le frecce per
/// spostarla e «Uso un lettore di schermo».
class MapA11yPrefs {
  MapA11yPrefs({Future<SharedPreferences> Function()? preferences})
    : _preferences = preferences ?? SharedPreferences.getInstance;

  final Future<SharedPreferences> Function() _preferences;

  static const String arrowsKey = 'freeway.map_arrows';
  static const String screenReaderKey = 'freeway.screen_reader';

  /// Le scelte salvate; spente se mancano o non si leggono.
  Future<({bool arrows, bool screenReader})> load() async {
    try {
      final prefs = await _preferences();
      return (
        arrows: prefs.getBool(arrowsKey) ?? false,
        screenReader: prefs.getBool(screenReaderKey) ?? false,
      );
    } catch (_) {
      return (arrows: false, screenReader: false);
    }
  }

  Future<void> setArrows(bool value) => _set(arrowsKey, value);

  Future<void> setScreenReader(bool value) => _set(screenReaderKey, value);

  Future<void> _set(String key, bool value) async {
    try {
      await (await _preferences()).setBool(key, value);
    } catch (_) {
      // Senza memoria del browser la scelta vale solo fino alla chiusura.
    }
  }
}

/// Cosa fa la mappa per chi usa un lettore di schermo o non può trascinarla.
///
/// Sul web [accessibleNavigation] è sempre vero in FreeWay (main.dart attiva
/// la semantica per i lettori di schermo) e non si sa se un lettore c'è
/// davvero: per questo conta la preferenza «Uso un lettore di schermo».
/// Su Android e iOS [accessibleNavigation] è vero solo con TalkBack o
/// VoiceOver attivi.
class MapA11yPolicy {
  const MapA11yPolicy({
    required this.isWeb,
    required this.accessibleNavigation,
    required this.screenReaderPref,
    required this.arrowsPref,
    required this.navigating,
  });

  final bool isWeb;
  final bool accessibleNavigation;
  final bool screenReaderPref;
  final bool arrowsPref;
  final bool navigating;

  /// Annunci quando la mappa si ferma, sceglie un punto o trova i percorsi.
  /// In navigazione parla già la guida vocale.
  bool get announceMapChanges => accessibleNavigation && !navigating;

  /// Probabilmente c'è un lettore di schermo in ascolto.
  bool get screenReaderLikely =>
      (!isWeb && accessibleNavigation) || screenReaderPref;

  /// Chiedere a Nominatim il nome della via al centro: solo se qualcuno
  /// ascolta, per restare entro una richiesta al secondo.
  bool get lookUpStreetNames => announceMapChanges && screenReaderLikely;

  /// Frecce per spostare la mappa: da sole con il lettore di schermo,
  /// altrimenti con l'interruttore «Frecce sulla mappa».
  bool get showPanArrows => !navigating && (arrowsPref || screenReaderLikely);
}
