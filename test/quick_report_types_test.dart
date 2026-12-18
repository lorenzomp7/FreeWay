// Tipi proposti nella griglia rapida: solo dati di prova.
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/obstacle.dart';
import 'package:freeway/services/quick_report_types.dart';
import 'package:latlong2/latlong.dart';

const centre = LatLng(45.5, 10.2);

Obstacle at(String type, {double dLat = 0, DateTime? resolvedAt, int n = 0}) =>
    Obstacle(
      id: 'o$n$type',
      position: LatLng(centre.latitude + dLat, centre.longitude),
      type: type,
      resolvedAt: resolvedAt,
    );

List<Obstacle> many(String type, int count, {double dLat = 0, int from = 0}) =>
    [for (var i = 0; i < count; i++) at(type, dLat: dLat, n: from + i)];

void main() {
  test('senza segnalazioni vicine propone i 6 predefiniti', () {
    expect(quickReportTypes(const [], centre), kQuickTypeDefaults);
    expect(kQuickTypeDefaults, hasLength(kQuickTypeCount));
  });

  test('i predefiniti sono tutti nel catalogo', () {
    expect(catalogTypes, containsAll(kQuickTypeDefaults));
  });

  test('i tipi più segnalati entro 1 km vengono per primi', () {
    final docs = [
      ...many('Tornelli non accessibili', 3),
      ...many('Palo o colonna lungo la via pedonale', 2, from: 10),
    ];
    final types = quickReportTypes(docs, centre);
    expect(types.take(2), [
      'Tornelli non accessibili',
      'Palo o colonna lungo la via pedonale',
    ]);
    expect(types, hasLength(6));
    expect(types.toSet(), hasLength(6));
  });

  test('oltre il raggio non contano', () {
    // 0,011 gradi di latitudine sono circa 1,2 km.
    final docs = many('Tornelli non accessibili', 5, dLat: 0.011);
    expect(quickReportTypes(docs, centre), kQuickTypeDefaults);
  });

  test('a parità vale l\'ordine del catalogo', () {
    final docs = [
      at('Palo o colonna lungo la via pedonale', n: 1),
      at('Tornelli non accessibili', n: 2),
    ];
    final types = quickReportTypes(docs, centre, count: 2);
    expect(types, [
      'Tornelli non accessibili',
      'Palo o colonna lungo la via pedonale',
    ]);
  });

  test('testi vecchi fuori catalogo non entrano', () {
    final docs = many('Tipo che non esiste più', 4);
    expect(quickReportTypes(docs, centre), kQuickTypeDefaults);
  });

  test('meno di 6 in zona: completa con i predefiniti senza doppioni', () {
    final docs = [
      ...many('Gradino che rende impossibile il passaggio', 2),
      ...many('Tornelli non accessibili', 1, from: 5),
    ];
    final types = quickReportTypes(docs, centre);
    expect(types.take(2), [
      'Gradino che rende impossibile il passaggio',
      'Tornelli non accessibili',
    ]);
    expect(types, hasLength(6));
    expect(types.toSet(), hasLength(6));
    expect(types[2], kQuickTypeDefaults.first);
  });

  test('conta anche risolte e nascoste', () {
    final docs = [
      for (var i = 0; i < 3; i++)
        at('Tornelli non accessibili', n: i, resolvedAt: DateTime(2026)),
      at('Palo o colonna lungo la via pedonale', n: 9),
    ];
    expect(quickReportTypes(docs, centre).first, 'Tornelli non accessibili');
  });

  test('otherReportTypes dà gli altri 8 nell\'ordine del catalogo', () {
    final quick = quickReportTypes(const [], centre);
    final others = otherReportTypes(quick);
    expect(others, hasLength(8));
    expect(others.toSet().intersection(quick.toSet()), isEmpty);
    expect(
      others,
      [for (final t in catalogTypes) if (!quick.contains(t)) t],
    );
  });
}
