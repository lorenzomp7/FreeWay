import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

class LocationResult {
  const LocationResult({
    this.position,
    this.error,
    this.isApproximate = false,
    this.accuracy,
  });

  final LatLng? position;
  final String? error;

  /// `true` quando la posizione arriva dalla geolocalizzazione via IP.
  final bool isApproximate;

  /// Raggio di incertezza in metri, se noto.
  final double? accuracy;
}

/// Incertezza indicativa di una posizione stimata dall'indirizzo IP.
const double kIpLocationAccuracy = 5000;

/// Messaggi mostrati quando la posizione non si trova, come "Can't find your
/// location" di Google Maps: diversi se manca il permesso o il segnale.
const String kLocationPermissionMessage =
    "Impossibile rilevare la posizione. Tocca l'icona del lucchetto 🔒 "
    "nella barra dell'indirizzo del browser e consenti la \"Posizione\".";
const String kLocationSignalMessage =
    'Non trovo la tua posizione. Prova ad andare all\'aperto o vicino a una '
    'finestra, poi tocca di nuovo il pulsante della posizione.';

/// Quanto si aspetta il GPS prima di un voto (punto 32): oltre, il voto
/// vale «da remoto».
const Duration kVoteGpsTimeout = Duration(seconds: 4);

/// Legge lo stato del permesso di posizione.
typedef PermissionChecker = Future<LocationPermission> Function();

/// Legge una posizione GPS entro [timeLimit]: punto e precisione in metri.
typedef GpsReader =
    Future<({LatLng position, double accuracy})> Function(Duration timeLimit);

Future<({LatLng position, double accuracy})> _readGeolocator(
  Duration timeLimit,
) async {
  final position = await Geolocator.getCurrentPosition(
    locationSettings: LocationSettings(
      accuracy: LocationAccuracy.high,
      timeLimit: timeLimit,
    ),
  );
  return (
    position: LatLng(position.latitude, position.longitude),
    accuracy: position.accuracy,
  );
}

/// Rileva la posizione con il GPS del browser e, se non disponibile,
/// ripiega su una stima basata sull'indirizzo IP.
class LocationService {
  /// [checkPermission] e [readGps] servono ai test: di norma usano
  /// Geolocator.
  LocationService({PermissionChecker? checkPermission, GpsReader? readGps})
    : _checkPermission = checkPermission ?? Geolocator.checkPermission,
      _readGps = readGps ?? _readGeolocator;

  final PermissionChecker _checkPermission;
  final GpsReader _readGps;

  /// Solo GPS, per decidere se un voto è «sul posto» (punto 32): niente
  /// stima dall'indirizzo IP e nessuna nuova richiesta di permesso se è già
  /// negato (o negato per sempre). `null` se il GPS non risponde entro
  /// [timeLimit] o non si può usare: allora il voto vale «da remoto».
  Future<LocationResult?> currentGpsFix({
    Duration timeLimit = kVoteGpsTimeout,
  }) async {
    try {
      final permission = await _checkPermission();
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return null;
      }
      final fix = await _readGps(timeLimit).timeout(timeLimit);
      return LocationResult(
        position: fix.position,
        accuracy: fix.accuracy.isFinite && fix.accuracy >= 0
            ? fix.accuracy
            : null,
      );
    } catch (e) {
      debugPrint('GPS for vote unavailable: $e');
      return null;
    }
  }

  Future<LocationResult> getCurrentLocation() async {
    var permissionDenied = false;
    try {
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.unableToDetermine) {
        permission = await Geolocator.requestPermission();
      }
      if (permission != LocationPermission.denied &&
          permission != LocationPermission.deniedForever) {
        final position = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium,
            timeLimit: Duration(seconds: 7),
          ),
        );
        return LocationResult(
          position: LatLng(position.latitude, position.longitude),
          accuracy: position.accuracy.isFinite ? position.accuracy : null,
        );
      }
      permissionDenied = true;
    } on PermissionDeniedException catch (e) {
      // Sul web il rifiuto arriva come eccezione, non come permesso negato.
      permissionDenied = true;
      debugPrint('GPS permission denied: $e');
    } catch (e) {
      debugPrint('GPS geolocation failed: $e');
    }

    try {
      final response = await http
          .get(Uri.parse('https://ipwho.is/'))
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        if (data['success'] == true) {
          final lat = (data['latitude'] as num?)?.toDouble();
          final lng = (data['longitude'] as num?)?.toDouble();
          if (lat != null && lng != null) {
            return LocationResult(
              position: LatLng(lat, lng),
              isApproximate: true,
              accuracy: kIpLocationAccuracy,
            );
          }
        }
      }
    } catch (e) {
      debugPrint('ipwho.is fallback failed: $e');
    }

    try {
      final response = await http
          .get(Uri.parse('https://ipapi.co/json/'))
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final lat = (data['latitude'] as num?)?.toDouble();
        final lng = (data['longitude'] as num?)?.toDouble();
        if (lat != null && lng != null) {
          return LocationResult(
            position: LatLng(lat, lng),
            isApproximate: true,
            accuracy: kIpLocationAccuracy,
          );
        }
      }
    } catch (e) {
      debugPrint('ipapi.co fallback failed: $e');
    }

    return LocationResult(
      error: permissionDenied
          ? kLocationPermissionMessage
          : kLocationSignalMessage,
    );
  }
}
