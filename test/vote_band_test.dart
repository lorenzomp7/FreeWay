import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/services/position_filter.dart';
import 'package:freeway/services/vote_band.dart';
import 'package:latlong2/latlong.dart';

const LatLng here = LatLng(45.54, 10.22);

/// Il punto [meters] metri a est di [here], misurati come fa l'app
/// (haversine, raggio 6371 km).
LatLng east(double meters) {
  const radius = 6371e3;
  final dLng =
      2 *
      math.asin(
        math.sin(meters / (2 * radius)) /
            math.cos(here.latitude * math.pi / 180),
      );
  return LatLng(here.latitude, here.longitude + dLng * 180 / math.pi);
}

void main() {
  final now = DateTime(2026, 12, 1, 10);

  VoteBand band(double meters, double accuracy, {DateTime? at}) => voteBandFor(
    target: east(meters),
    fix: PositionFix(here, accuracy, at ?? now),
    now: now,
  );

  group('voteBandFor', () {
    test('a 120 m con precisione 20 m si vota sul posto', () {
      expect(band(120, 20), VoteBand.onSite);
    });

    test('a 400 m si vota da remoto', () {
      expect(band(400, 10), VoteBand.remote);
    });

    test('il raggio è 150 m più la precisione, al massimo 200 m', () {
      // 150 + 60 = 210, ridotto a 200.
      expect(band(190, 60), VoteBand.onSite);
      // 150 + 30 = 180.
      expect(band(195, 30), VoteBand.remote);
    });

    test('con precisione 0 il raggio è 150 m', () {
      expect(band(149, 0), VoteBand.onSite);
      expect(band(151, 0), VoteBand.remote);
    });

    test('una posizione troppo imprecisa vale da remoto', () {
      expect(band(50, 250), VoteBand.remote);
    });

    test('una posizione di 3 minuti fa vale da remoto', () {
      expect(
        band(50, 10, at: now.subtract(const Duration(minutes: 3))),
        VoteBand.remote,
      );
      expect(
        band(50, 10, at: now.subtract(const Duration(minutes: 1))),
        VoteBand.onSite,
      );
    });

    test('senza posizione si vota da remoto', () {
      expect(voteBandFor(target: here, now: now), VoteBand.remote);
    });
  });

  test('distanceText arrotonda la distanza', () {
    expect(distanceText(380), 'circa 400 m');
    expect(distanceText(1234), 'circa 1,2 km');
    expect(distanceText(42), 'circa 40 m');
    expect(distanceText(2000), 'circa 2 km');
  });
}
