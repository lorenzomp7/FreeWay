import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/services/geo_utils.dart';
import 'package:latlong2/latlong.dart';

// Tratto dritto verso est di circa 300 m (a 45,54° di latitudine un grado di
// longitudine vale circa 77 900 m).
const a = LatLng(45.54, 10.22);
const b = LatLng(45.54, 10.22385);
const midLng = (10.22 + 10.22385) / 2;

/// Lo stesso tratto con un punto ogni 10 m circa.
final dense = [
  for (var i = 0; i <= 30; i++) LatLng(45.54, 10.22 + i * 0.00385 / 30),
];

void main() {
  group('distanza dal tracciato', () {
    test('un punto a metà del tratto, a 5 m dalla linea', () {
      const p = LatLng(45.540045, midLng);
      // I vertici sono a circa 150 m: conta il tratto, non i vertici.
      expect(haversineDistance(a, p), greaterThan(140));
      expect(distanceToPolyline([a, b], p), closeTo(5, 0.5));
      expect(alongOnPolyline([a, b], p), closeTo(150, 2));
    });

    test('un punto a 40 m dalla linea', () {
      const p = LatLng(45.540362, midLng);
      expect(distanceToPolyline([a, b], p), closeTo(40, 1));
    });

    test('il tracciato densificato dà le stesse misure', () {
      const near = LatLng(45.540045, midLng);
      const far = LatLng(45.540362, midLng);
      expect(
        distanceToPolyline(dense, near),
        closeTo(distanceToPolyline([a, b], near), 0.5),
      );
      expect(
        distanceToPolyline(dense, far),
        closeTo(distanceToPolyline([a, b], far), 0.5),
      );
      expect(alongOnPolyline(dense, near), closeTo(150, 2));
    });

    test('polilinea vuota, con un punto o con due punti uguali', () {
      const p = LatLng(45.540045, midLng);
      expect(distanceToPolyline(const [], p), double.infinity);
      expect(alongOnPolyline(const [], p), isNull);
      expect(PolylineMeasure(const []).nearest(p), isNull);

      final single = PolylineMeasure(const [a]).nearest(p)!;
      expect(single.offset, closeTo(haversineDistance(a, p), 0.001));
      expect(single.along, 0);
      expect(single.segment, 0);

      final same = PolylineMeasure(const [a, a]).nearest(p)!;
      expect(same.offset.isNaN, isFalse);
      expect(same.along.isNaN, isFalse);
      expect(same.along, 0);
      expect(same.offset, closeTo(haversineDistance(a, p), 2));
    });

    test('con una distanza massima scarta i punti lontani', () {
      final measure = PolylineMeasure(const [a, b]);
      expect(
        measure.nearest(const LatLng(45.540362, midLng), maxDistance: 30),
        isNull,
      );
      expect(
        distanceToPolyline(
          const [a, b],
          const LatLng(45.540362, midLng),
          maxDistance: 30,
        ),
        double.infinity,
      );
      final hit = measure.nearest(
        const LatLng(45.540045, midLng),
        maxDistance: 30,
      )!;
      expect(hit.segment, 0);
      expect(hit.offset, closeTo(5, 0.5));
      // Molto lontano: scartato dal riquadro.
      expect(
        measure.nearest(const LatLng(45.60, 10.30), maxDistance: 30),
        isNull,
      );
    });

    test('oltre la fine conta la distanza dall\'ultimo punto', () {
      // Circa 20 m a est di b, sul prolungamento del tratto.
      const p = LatLng(45.54, 10.2241068);
      final hit = PolylineMeasure(const [a, b]).nearest(p)!;
      expect(hit.offset, closeTo(20, 1));
      expect(hit.along, closeTo(300, 2));
      expect(hit.snapped.longitude, closeTo(b.longitude, 1e-9));
    });

    test('un percorso a U che passa due volte vicino: conta il primo', () {
      // Andata verso est, 20 m a nord, ritorno verso ovest: il punto è a
      // 10 m da entrambi i passaggi.
      const c = LatLng(45.54018, 10.22385);
      const d = LatLng(45.54018, 10.22);
      final measure = PolylineMeasure(const [a, b, c, d]);
      final hit = measure.nearest(const LatLng(45.54009, midLng))!;
      expect(hit.segment, 0);
      expect(hit.along, closeTo(150, 2));
      expect(hit.offset, closeTo(10, 0.5));
      expect(measure.length, closeTo(620, 3));
    });
  });

  group('posizioni lungo il tracciato', () {
    test('alongAtIndex dà i metri dalla partenza, con l\'indice limitato', () {
      final measure = PolylineMeasure(dense);
      expect(measure.alongAtIndex(0), 0);
      expect(measure.alongAtIndex(15), closeTo(150, 1));
      expect(measure.alongAtIndex(30), measure.length);
      expect(measure.alongAtIndex(99), measure.length);
      expect(measure.alongAtIndex(-3), 0);
      expect(PolylineMeasure(const []).alongAtIndex(2), 0);
    });

    test('pointAt interpola dentro il tratto', () {
      final measure = PolylineMeasure(const [a, b]);
      final middle = measure.pointAt(150);
      expect(middle.latitude, closeTo(45.54, 1e-9));
      expect(haversineDistance(middle, const LatLng(45.54, midLng)), lessThan(1));
      // Fuori dal percorso: gli estremi.
      expect(measure.pointAt(-5), a);
      expect(measure.pointAt(5000), b);
      // Sul tracciato denso la ricerca binaria trova lo stesso punto.
      expect(
        haversineDistance(PolylineMeasure(dense).pointAt(150), middle),
        lessThan(0.01),
      );
      expect(PolylineMeasure(const [a]).pointAt(40), a);
    });

    test('slice tiene i vertici in mezzo e taglia gli estremi', () {
      final measure = PolylineMeasure(dense);
      final part = measure.slice(95, 125);
      // pointAt(95), i vertici a 100, 110 e 120 m, pointAt(125).
      expect(part, hasLength(5));
      expect(part.first, measure.pointAt(95));
      expect(part[1], dense[10]);
      expect(part[3], dense[12]);
      expect(part.last, measure.pointAt(125));
      // Oltre i limiti: tutto il tracciato.
      final all = measure.slice(-10, 1000);
      expect(all, hasLength(dense.length));
      expect(all.first, dense.first);
      expect(all.last, dense.last);
      expect(PolylineMeasure(const []).slice(0, 10), isEmpty);
    });
  });
}
