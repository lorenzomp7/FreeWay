import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/services/camera_motion.dart';
import 'package:freeway/services/geo_utils.dart';
import 'package:latlong2/latlong.dart';

void main() {
  // Luoghi di prova: due piazze vicine a Brescia e un punto lontano.
  const loggia = LatLng(45.5396, 10.2187);
  const vittoria = LatLng(45.5381, 10.2200);
  const roma = LatLng(41.9028, 12.4964);

  void expectStep(CameraStep actual, CameraStep expected) {
    expect(actual.center.latitude, closeTo(expected.center.latitude, 1e-9));
    expect(actual.center.longitude, closeTo(expected.center.longitude, 1e-9));
    expect(actual.zoom, closeTo(expected.zoom, 1e-9));
  }

  group('interpolateCamera', () {
    const from = CameraStep(loggia, 13);
    const to = CameraStep(vittoria, 17);

    test('agli estremi restituisce partenza e arrivo', () {
      expectStep(interpolateCamera(from, to, 0), from);
      expectStep(interpolateCamera(from, to, 1), to);
      // Le curve con rimbalzo possono uscire da 0..1.
      expectStep(interpolateCamera(from, to, -0.2), from);
      expectStep(interpolateCamera(from, to, 1.3), to);
    });

    test('a metà lo zoom è a metà e il centro è tra i due punti', () {
      final mid = interpolateCamera(from, to, 0.5);
      expect(mid.zoom, closeTo(15, 1e-9));
      expect(mid.center.longitude, closeTo((10.2187 + 10.2200) / 2, 1e-9));
      expect(mid.center.latitude, lessThan(loggia.latitude));
      expect(mid.center.latitude, greaterThan(vittoria.latitude));
    });

    test('sull\'equatore il centro si muove in linea retta', () {
      const a = CameraStep(LatLng(0, 10), 5);
      const b = CameraStep(LatLng(0, 20), 5);
      final quarter = interpolateCamera(a, b, 0.25);
      expect(quarter.center.latitude, closeTo(0, 1e-9));
      expect(quarter.center.longitude, closeTo(12.5, 1e-9));
    });

    test('attraverso l\'antimeridiano passa dalla strada più corta', () {
      const a = CameraStep(LatLng(0, 179), 5);
      const b = CameraStep(LatLng(0, -179), 5);
      final mid = interpolateCamera(a, b, 0.5);
      expect(mid.center.longitude.abs(), closeTo(180, 1e-6));
    });
  });

  group('shouldAnimateCamera', () {
    test('anima uno spostamento vicino', () {
      expect(
        shouldAnimateCamera(
          const CameraStep(loggia, 16),
          const CameraStep(vittoria, 17),
          390,
          844,
        ),
        isTrue,
      );
    });

    test('anima un cambio di zoom sul posto (pulsanti + e -)', () {
      expect(
        shouldAnimateCamera(
          const CameraStep(loggia, 15),
          const CameraStep(loggia, 16),
          390,
          844,
        ),
        isTrue,
      );
    });

    test('salta direttamente verso una meta lontana', () {
      expect(
        shouldAnimateCamera(
          const CameraStep(loggia, 17),
          const CameraStep(roma, 17),
          1280,
          800,
        ),
        isFalse,
      );
    });

    test('non anima se la mappa è già lì o se lo schermo non ha misure', () {
      const here = CameraStep(loggia, 17);
      expect(shouldAnimateCamera(here, here, 390, 844), isFalse);
      expect(
        shouldAnimateCamera(here, const CameraStep(vittoria, 17), 0, 0),
        isFalse,
      );
    });
  });

  group('interpolateRotation', () {
    test('gira dalla parte più corta', () {
      expect(interpolateRotation(350, 10, 0.5), closeTo(360, 1e-9));
      expect(interpolateRotation(10, 350, 0.5), closeTo(0, 1e-9));
      expect(interpolateRotation(-90, 0, 0.5), closeTo(-45, 1e-9));
    });

    test('agli estremi restituisce partenza e arrivo', () {
      expect(interpolateRotation(120, 0, 0), 120);
      // Arrivo equivalente a 0 (360°), dalla parte più corta.
      expect(interpolateRotation(300, 0, 1) % 360, closeTo(0, 1e-9));
      expect(interpolateRotation(300, 0, 1), closeTo(360, 1e-9));
    });
  });

  test('isRotated: il nord in alto ammette mezzo grado', () {
    expect(isRotated(0), isFalse);
    expect(isRotated(0.3), isFalse);
    expect(isRotated(-0.3), isFalse);
    expect(isRotated(360), isFalse);
    expect(isRotated(12), isTrue);
    expect(isRotated(-90), isTrue);
  });

  group('panCenter', () {
    test('verso nord sposta di un quinto dell\'altezza dello schermo', () {
      // Equatore, zoom 10, schermo 400 x 800: 160 px verso nord.
      final to = panCenter(const LatLng(0, 0), 10, PanDirection.north, 400, 800);
      expect(to.latitude, closeTo(0.2197, 1e-3));
      expect(to.longitude, closeTo(0, 1e-9));
    });

    test('verso est sposta di un quinto della larghezza', () {
      final to = panCenter(const LatLng(0, 10), 10, PanDirection.east, 400, 800);
      expect(to.longitude, closeTo(10.1099, 1e-3));
      expect(to.latitude, closeTo(0, 1e-9));
    });

    test('a Brescia, zoom 16 su un telefono, nord sono circa 282 m', () {
      final to = panCenter(loggia, 16, PanDirection.north, 390, 844);
      final meters = haversineDistance(loggia, to);
      expect(meters, closeTo(282, 3));
      expect(to.longitude, closeTo(loggia.longitude, 1e-9));
      expect(to.latitude, greaterThan(loggia.latitude));
    });

    test('nord e poi sud, est e poi ovest tornano al punto di partenza', () {
      final north = panCenter(loggia, 16, PanDirection.north, 390, 844);
      final back = panCenter(north, 16, PanDirection.south, 390, 844);
      expect(back.latitude, closeTo(loggia.latitude, 1e-9));
      expect(back.longitude, closeTo(loggia.longitude, 1e-9));
      final east = panCenter(loggia, 16, PanDirection.east, 390, 844);
      final west = panCenter(east, 16, PanDirection.west, 390, 844);
      expect(west.latitude, closeTo(loggia.latitude, 1e-9));
      expect(west.longitude, closeTo(loggia.longitude, 1e-9));
    });

    test('attraverso l\'antimeridiano la longitudine si avvolge', () {
      final to = panCenter(
        const LatLng(0, 179.99),
        3,
        PanDirection.east,
        400,
        800,
      );
      expect(to.longitude, greaterThanOrEqualTo(-180));
      expect(to.longitude, lessThan(180));
      expect(to.longitude, closeTo(-165.9475, 1e-3));
    });

    test('al bordo nord della mappa non va oltre', () {
      final near = panCenter(
        const LatLng(85.05, 0),
        10,
        PanDirection.north,
        400,
        800,
      );
      expect(near.latitude.isNaN, isFalse);
      expect(near.latitude, lessThanOrEqualTo(85.0512));
      // Già al bordo: il centro non cambia più.
      const edge = LatLng(85.05112878, 0);
      final still = panCenter(edge, 10, PanDirection.north, 400, 800);
      expect(still.latitude, closeTo(edge.latitude, 1e-6));
    });

    test('senza misure dello schermo il centro resta dov\'è', () {
      final to = panCenter(loggia, 16, PanDirection.west, 0, 0);
      expect(to, loggia);
    });

    test('le direzioni hanno il nome italiano', () {
      expect(PanDirection.values.map((d) => d.label), [
        'nord',
        'sud',
        'est',
        'ovest',
      ]);
    });
  });

  test('zoomInAllowed e zoomOutAllowed: pulsanti spenti ai limiti', () {
    expect(zoomInAllowed(18, 19), isTrue);
    expect(zoomInAllowed(18.995, 19), isFalse);
    expect(zoomInAllowed(19, 19), isFalse);
    expect(zoomOutAllowed(4, 3), isTrue);
    expect(zoomOutAllowed(3.005, 3), isFalse);
    expect(zoomOutAllowed(3, 3), isFalse);
    // A metà strada entrambi attivi.
    expect(zoomInAllowed(13, 19) && zoomOutAllowed(13, 3), isTrue);
  });

  group('zoomAfterScale', () {
    test('scala 2 = un livello in più, 0,5 = uno in meno', () {
      expect(zoomAfterScale(14, 2, 3, 19), closeTo(15, 1e-9));
      expect(zoomAfterScale(14, 0.5, 3, 19), closeTo(13, 1e-9));
      expect(zoomAfterScale(14, 1, 3, 19), closeTo(14, 1e-9));
    });

    test('resta tra lo zoom minimo e massimo e ignora scale non valide', () {
      expect(zoomAfterScale(18.8, 4, 3, 19), 19);
      expect(zoomAfterScale(3.2, 0.25, 3, 19), 3);
      expect(zoomAfterScale(14, 0, 3, 19), 14);
      expect(zoomAfterScale(14, double.nan, 3, 19), 14);
    });
  });
}
