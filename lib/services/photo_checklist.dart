import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/obstacle.dart';

/// Le tre conferme da dare prima di caricare una foto.
enum PhotoCheck {
  showsObstacle("Mostra l'ostacolo o l'ingresso"),
  ownCc0("L'ho scattata io e la pubblico con licenza CC0"),
  noPeople('Non si vedono persone né targhe leggibili');

  const PhotoCheck(this.label);
  final String label;
}

/// Se le conferme sono già state date, sul dispositivo (stesso schema di
/// `MapA11yPrefs`).
class PhotoChecklistPrefs {
  PhotoChecklistPrefs({Future<SharedPreferences> Function()? preferences})
    : _preferences = preferences ?? SharedPreferences.getInstance;

  final Future<SharedPreferences> Function() _preferences;

  static const String acceptedKey = 'freeway.photo_checklist';

  // Senza memoria del browser la scelta vale solo fino alla chiusura.
  static bool? _session;

  @visibleForTesting
  static void resetSession() => _session = null;

  /// Le conferme sono già state date; falso se manca la scelta o non si legge.
  Future<bool> accepted() async {
    try {
      final prefs = await _preferences();
      return prefs.getBool(acceptedKey) ?? _session ?? false;
    } catch (_) {
      return _session ?? false;
    }
  }

  Future<void> setAccepted(bool value) async {
    _session = value;
    try {
      await (await _preferences()).setBool(acceptedKey, value);
    } catch (_) {
      // Senza memoria la scelta vale solo per questa sessione.
    }
  }
}

/// Tutte e tre le conferme date.
bool checklistComplete(Set<PhotoCheck> checked) =>
    checked.length == PhotoCheck.values.length;

/// Testo della licenza nella scheda: solo per le foto sulla VM.
String? photoLicenseText(Obstacle photoDoc) => photoDoc.photoFile == null
    ? null
    : 'Licenza CC0: chiunque può riusare questa foto';

/// Da chiamare prima di aprire fotocamera o galleria: `true` se si può.
typedef ChecklistGate = Future<bool> Function(BuildContext context);
