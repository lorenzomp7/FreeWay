import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/services/obstacle_cells.dart';
import 'package:latlong2/latlong.dart';

// Gli stessi vettori sono in tools/migrazione-celle/geohash.mjs: lo script di
// migrazione e l'app devono calcolare la stessa cella.
void main() {
  group('geohash', () {
    test('vettori noti', () {
      expect(geohash(57.64911, 10.40744), 'u4pru');
      expect(geohash(57.64911, 10.40744, 11), 'u4pruydqqvj');
      expect(geohash(45.54, 10.22), 'u0p70');
      expect(geohash(45.4642, 9.19), 'u0nd9');
      expect(geohash(41.9028, 12.4964), 'sr2yk');
      expect(geohash(0, 0), 's0000');
      expect(geohash(-33.8688, 151.2093), 'r3gx2');
    });

    test('usa solo l\'alfabeto del geohash e 5 caratteri', () {
      final pattern = RegExp(r'^[0-9b-hjkmnp-z]{5}$');
      for (final (lat, lng) in [
        (90.0, 180.0),
        (-90.0, -180.0),
        (89.99, 179.99),
        (45.0, 9.0),
      ]) {
        expect(geohash(lat, lng), matches(pattern));
      }
    });

    test('valori oltre i bordi si limitano ai bordi', () {
      expect(geohash(120, 200), geohash(90, 180));
      expect(geohash(-120, -200), geohash(-90, -180));
    });
  });

  group('cellBounds e cellCenter', () {
    test('il riquadro contiene il punto', () {
      const point = LatLng(45.54, 10.22);
      final b = cellBounds(geohash(point.latitude, point.longitude));
      expect(b.south, lessThanOrEqualTo(point.latitude));
      expect(b.north, greaterThan(point.latitude));
      expect(b.west, lessThanOrEqualTo(point.longitude));
      expect(b.east, greaterThan(point.longitude));
    });

    test('valori noti', () {
      final b = cellBounds('u4pru');
      expect(b.south, closeTo(57.6123046875, 1e-9));
      expect(b.west, closeTo(10.37109375, 1e-9));
      expect(b.north, closeTo(57.65625, 1e-9));
      expect(b.east, closeTo(10.4150390625, 1e-9));
    });

    test('il centro ricade nella stessa cella', () {
      final center = cellCenter('u0p70');
      expect(geohash(center.latitude, center.longitude), 'u0p70');
    });
  });

  group('cellsInBounds', () {
    test('un riquadro dentro una cella dà quella cella', () {
      final cells = cellsInBounds(45.540, 10.220, 45.541, 10.221);
      expect(cells, ['u0p70']);
    });

    test('copre tutto il riquadro', () {
      const south = 45.50, west = 10.15, north = 45.60, east = 10.30;
      final cells = cellsInBounds(south, west, north, east)!;
      expect(cells.toSet(), hasLength(cells.length));
      // Ogni punto del riquadro cade in una delle celle.
      for (var lat = south; lat <= north; lat += 0.01) {
        for (var lng = west; lng <= east; lng += 0.01) {
          expect(cells, contains(geohash(lat, lng)), reason: '$lat,$lng');
        }
      }
    });

    test('più di 12 celle: null', () {
      expect(cellsInBounds(45.0, 9.0, 46.0, 11.0), isNull);
      // Con un tetto più alto si ottengono.
      expect(cellsInBounds(45.0, 9.0, 46.0, 11.0, max: 2000), isNotNull);
    });

    test('al massimo 12 celle si ottengono', () {
      // Tre righe per quattro colonne di celle (0,0439 gradi l'una).
      final cells = cellsInBounds(45.01, 10.0, 45.12, 10.13);
      expect(cells, isNotNull);
      expect(cells, hasLength(12));
    });

    test('riquadro rovesciato: nessuna cella', () {
      expect(cellsInBounds(46, 10, 45, 9), isEmpty);
    });
  });

  group('cellsAround', () {
    test('la prima è la cella del punto, al massimo 12 senza doppioni', () {
      const center = LatLng(45.54, 10.22);
      final cells = cellsAround(center);
      expect(cells, hasLength(kMaxAreaCells));
      expect(cells.first, geohash(center.latitude, center.longitude));
      expect(cells.toSet(), hasLength(cells.length));
    });

    test('rispetta il tetto e parte dalla cella del punto', () {
      const center = LatLng(45.54, 10.22);
      final cells = cellsAround(center, max: 3);
      expect(cells, hasLength(3));
      expect(cells, cellsAround(center).take(3).toList());
      expect(cells.first, geohash(center.latitude, center.longitude));
    });

    test('ai bordi del mondo non esce dalla griglia', () {
      final cells = cellsAround(const LatLng(90, 180));
      expect(cells, isNotEmpty);
      for (final cell in cells) {
        expect(cell, matches(RegExp(r'^[0-9b-hjkmnp-z]{5}$')));
      }
    });
  });

  group('showsCellCounts', () {
    test('sotto lo zoom minimo si mostrano i conteggi', () {
      final cells = cellsInBounds(45.540, 10.220, 45.541, 10.221);
      expect(showsCellCounts(kCellDetailMinZoom - 0.1, cells), isTrue);
      expect(showsCellCounts(kCellDetailMinZoom, cells), isFalse);
      expect(showsCellCounts(18, cells), isFalse);
    });

    test('con troppe celle si mostrano i conteggi anche da vicino', () {
      expect(showsCellCounts(16, null), isTrue);
    });
  });

  group('cellsAlongPath', () {
    test('un percorso dentro una cella dà quella cella', () {
      final cells = cellsAlongPath([
        const LatLng(45.5400, 10.2200),
        const LatLng(45.5405, 10.2205),
      ]);
      expect(cells, contains('u0p70'));
    });

    test('un percorso lungo il bordo tra due celle le dà entrambe', () {
      // Il bordo est di u0p70 è a 10,2197...: un tratto a pochi metri dal
      // bordo, in verticale, tocca la cella accanto con il corridoio.
      final b = cellBounds('u0p70');
      final path = [
        LatLng(b.south + 0.005, b.east - 0.00005),
        LatLng(b.north - 0.005, b.east - 0.00005),
      ];
      final cells = cellsAlongPath(path);
      expect(cells, contains('u0p70'));
      expect(cells, contains(geohash(b.south + 0.01, b.east + 0.0001)));
      expect(cells.length, 2);
    });

    test('un percorso lungo attraversa tutte le celle intermedie', () {
      // Circa 20 km verso est: i soli estremi non basterebbero.
      const start = LatLng(45.54, 10.00);
      const end = LatLng(45.54, 10.25);
      final cells = cellsAlongPath([start, end]);
      expect(cells.length, greaterThanOrEqualTo(5));
      for (var lng = 10.0; lng <= 10.25; lng += 0.005) {
        expect(cells, contains(geohash(45.54, lng)), reason: '$lng');
      }
    });

    test('le celle escono nell\'ordine in cui il percorso le visita', () {
      final cells = cellsAlongPath([
        const LatLng(45.54, 10.00),
        const LatLng(45.54, 10.25),
      ]).toList();
      expect(cells.first, geohash(45.54, 10.00));
    });

    test('percorso vuoto: nessuna cella', () {
      expect(cellsAlongPath(const []), isEmpty);
    });
  });

  group('diffCells', () {
    test('spostando la vista si aprono solo le celle nuove', () {
      final diff = diffCells({'a', 'b', 'c'}, {'b', 'c', 'd'});
      expect(diff.add, {'d'});
      expect(diff.drop, {'a'});
    });

    test('stessa vista: niente da fare', () {
      final diff = diffCells({'a', 'b'}, {'b', 'a'});
      expect(diff.add, isEmpty);
      expect(diff.drop, isEmpty);
    });

    test('da vuoto: si aprono tutte', () {
      final diff = diffCells(<String>{}, {'a', 'b'});
      expect(diff.add, {'a', 'b'});
      expect(diff.drop, isEmpty);
    });
  });
}
