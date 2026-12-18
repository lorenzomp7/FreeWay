import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/route_option.dart';
import 'package:freeway/models/transit.dart';
import 'package:freeway/services/route_streets.dart';
import 'package:latlong2/latlong.dart';

// Percorsi di prova: nessun dato reale.
RouteStep step(String name, double meters) => RouteStep(
  instruction: 'continue|straight|$name',
  location: const LatLng(45.54, 10.22),
  maneuverType: 'continue',
  modifier: 'straight',
  streetName: name,
  distance: meters,
);

RouteOption route(List<RouteStep> steps) => RouteOption(
  points: const [LatLng(45.54, 10.22), LatLng(45.54, 10.226)],
  distance: 470,
  duration: 400,
  steps: steps,
  index: 0,
);

void main() {
  test('due alternative che differiscono per una via mostrano vie diverse', () {
    final a = route([step('Via Roma', 300), step('Via Dante', 100)]);
    final b = route([step('Via Verdi', 300), step('Via Dante', 100)]);
    final all = [a, b];
    expect(routeViaText(a, all), 'via Roma');
    expect(routeViaText(b, all), 'via Verdi');
  });

  test('le vie senza nome sono ignorate', () {
    final r = route([
      step('', 500),
      step('-', 400),
      step('Via Roma', 50),
    ]);
    final streets = mainStreets(r);
    expect(streets.map((s) => s.name), ['Via Roma']);
    expect(routeViaText(r, [r]), 'via Roma');
    expect(routeViaText(route([step('', 10), step('-', 10)]), const []), isNull);
  });

  test('percorso su una sola via: «via X»', () {
    final r = route([step('Via Roma', 200), step('Via Roma', 270)]);
    expect(routeViaText(r, [r]), 'via Roma');
  });

  test('passi consecutivi della stessa via si sommano', () {
    final r = route([
      step('Via Roma', 100),
      step('-', 5),
      step('via roma ', 120),
      step('Via Dante', 150),
    ]);
    final streets = mainStreets(r);
    expect(streets.map((s) => s.name), ['Via Roma', 'Via Dante']);
    expect(streets.first.meters, 220);
  });

  test('tiene le 4 vie più lunghe e le rimette nell\'ordine di percorrenza', () {
    final r = route([
      step('Via A', 50),
      step('Via B', 300),
      step('Via C', 10),
      step('Via D', 200),
      step('Via E', 100),
      step('Via F', 400),
    ]);
    expect(mainStreets(r).map((s) => s.name), [
      'Via B',
      'Via D',
      'Via E',
      'Via F',
    ]);
    expect(mainStreets(r, keep: 2).map((s) => s.name), ['Via B', 'Via F']);
  });

  test('nessuna via solo sua: nessun testo; mezzi pubblici: nessun testo', () {
    final a = route([step('Via Roma', 300)]);
    final b = route([step('Via Roma', 280), step('Via Dante', 100)]);
    expect(routeViaText(a, [a, b]), isNull);
    final transit = route([step('Via Rara', 300)])
      ..transitLegs = [
        TransitLeg(
          vehicle: TransitVehicle.bus,
          fromName: 'A',
          toName: 'B',
          departure: DateTime(2026, 1, 1, 10),
          arrival: DateTime(2026, 1, 1, 10, 10),
          points: const [LatLng(45.54, 10.22), LatLng(45.55, 10.23)],
        ),
      ];
    expect(routeViaText(transit, [transit]), isNull);
  });

  test('formato: «Via Roma» → «via Roma»; «Corso Italia» → «via Corso Italia»',
      () {
    final roma = route([step('Via Roma', 300)]);
    final corso = route([step('Corso Italia', 300)]);
    expect(routeViaText(roma, [roma, corso]), 'via Roma');
    expect(routeViaText(corso, [roma, corso]), 'via Corso Italia');
  });

  test('due vie proprie: la più lunga e la seconda, in ordine di percorrenza',
      () {
    final a = route([
      step('Via Roma', 300),
      step('Corso Italia', 200),
      step('Via Piccola', 20),
    ]);
    final b = route([step('Via Verdi', 400)]);
    expect(routeViaText(a, [a, b]), 'via Roma e Corso Italia');
    final c = route([
      step('Corso Italia', 300),
      step('Via Roma', 200),
    ]);
    expect(routeViaText(c, [c, b]), 'via Corso Italia e via Roma');
  });
}
