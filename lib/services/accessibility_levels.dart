/// I tre livelli di accessibilità in sedia a rotelle, con una definizione
/// misurabile (soglie come in Wheelmap: un gradino di al massimo 7 cm,
/// cioè 3 pollici).
enum AccessibilityLevel {
  yes(
    'Accessibile',
    'Ingresso senza gradini e tutti gli ambienti raggiungibili senza gradini.',
  ),
  limited(
    'Parzialmente accessibile',
    'Un solo gradino all\'ingresso, alto al massimo 7 cm, e la maggior parte '
        'degli ambienti senza gradini.',
  ),
  no(
    'Non accessibile',
    'Un gradino più alto di 7 cm o più gradini, e nessun ambiente '
        'raggiungibile senza gradini.',
  );

  const AccessibilityLevel(this.label, this.definition);

  /// Nome del livello.
  final String label;

  /// Cosa significa, in modo misurabile.
  final String definition;

  /// Il livello del tag `wheelchair` di OpenStreetMap; `null` se manca o
  /// non è uno dei valori noti.
  static AccessibilityLevel? fromOsm(String? wheelchair) =>
      switch (wheelchair) {
        'yes' || 'designated' => yes,
        'limited' => limited,
        'no' => no,
        _ => null,
      };
}
