import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/services/location_service.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

void main() {
  group('currentGpsFix (solo GPS, per i voti)', () {
    const here = LatLng(45.54, 10.22);

    LocationService service(
      LocationPermission permission, {
      Future<({LatLng position, double accuracy})> Function(Duration)? read,
      List<Duration>? calls,
    }) => LocationService(
      checkPermission: () async => permission,
      readGps:
          read ??
          (limit) async {
            calls?.add(limit);
            return (position: here, accuracy: 12.0);
          },
    );

    test('con il permesso restituisce posizione e precisione', () async {
      final calls = <Duration>[];
      final result = await service(
        LocationPermission.whileInUse,
        calls: calls,
      ).currentGpsFix();
      expect(result?.position, here);
      expect(result?.accuracy, 12.0);
      expect(result?.isApproximate, isFalse);
      expect(calls, [kVoteGpsTimeout]);
    });

    test('permesso negato: nessuna lettura e nessuna nuova richiesta', () async {
      for (final permission in [
        LocationPermission.denied,
        LocationPermission.deniedForever,
      ]) {
        final calls = <Duration>[];
        final result = await service(
          permission,
          calls: calls,
        ).currentGpsFix();
        expect(result, isNull);
        expect(calls, isEmpty);
      }
    });

    test('se il GPS non risponde in tempo il risultato è nullo', () async {
      final result = await service(
        LocationPermission.always,
        read: (limit) async {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          return (position: here, accuracy: 5.0);
        },
      ).currentGpsFix(timeLimit: const Duration(milliseconds: 20));
      expect(result, isNull);
    });

    test('un errore del GPS non arriva al chiamante', () async {
      final result = await service(
        LocationPermission.whileInUse,
        read: (_) async => throw StateError('nessun segnale'),
      ).currentGpsFix();
      expect(result, isNull);
    });

    test('una precisione non valida diventa sconosciuta', () async {
      final result = await service(
        LocationPermission.whileInUse,
        read: (_) async => (position: here, accuracy: double.nan),
      ).currentGpsFix();
      expect(result?.position, here);
      expect(result?.accuracy, isNull);
    });
  });
}
