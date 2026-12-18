import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/services/accessibility_levels.dart';

void main() {
  test('ogni livello mostra la sua definizione', () {
    expect(AccessibilityLevel.yes.definition, contains('senza gradini'));
    expect(AccessibilityLevel.yes.definition, contains('tutti gli ambienti'));
    expect(AccessibilityLevel.limited.definition, contains('7 cm'));
    expect(AccessibilityLevel.limited.definition, contains('maggior parte'));
    expect(AccessibilityLevel.no.definition, contains('più gradini'));
    expect(AccessibilityLevel.yes.label, 'Accessibile');
    expect(AccessibilityLevel.limited.label, 'Parzialmente accessibile');
    expect(AccessibilityLevel.no.label, 'Non accessibile');
  });

  test('i valori di OpenStreetMap diventano un livello', () {
    expect(AccessibilityLevel.fromOsm('yes'), AccessibilityLevel.yes);
    expect(AccessibilityLevel.fromOsm('designated'), AccessibilityLevel.yes);
    expect(AccessibilityLevel.fromOsm('limited'), AccessibilityLevel.limited);
    expect(AccessibilityLevel.fromOsm('no'), AccessibilityLevel.no);
    expect(AccessibilityLevel.fromOsm(null), isNull);
    expect(AccessibilityLevel.fromOsm('unknown'), isNull);
  });
}
