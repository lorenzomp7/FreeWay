import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

/// Distanza in metri tra due coordinate (formula dell'haversine).
double haversineDistance(LatLng a, LatLng b) {
  const toRad = math.pi / 180;
  final dLat = (b.latitude - a.latitude) * toRad / 2;
  final dLng = (b.longitude - a.longitude) * toRad / 2;
  final h = math.sin(dLat) * math.sin(dLat) +
      math.cos(a.latitude * toRad) *
          math.cos(b.latitude * toRad) *
          math.sin(dLng) *
          math.sin(dLng);
  return 6371e3 * (2 * math.atan2(math.sqrt(h), math.sqrt(1 - h)));
}

/// Dove cade un punto rispetto a una polilinea: il tratto più vicino, non il
/// vertice più vicino.
class PolylineHit {
  const PolylineHit({
    required this.offset,
    required this.along,
    required this.segment,
    required this.snapped,
  });

  /// Metri tra il punto e il tratto più vicino.
  final double offset;

  /// Metri lungo la polilinea dalla partenza al punto proiettato.
  final double along;

  /// Indice `i` del tratto `points[i]` → `points[i + 1]` (0 con un solo
  /// punto).
  final int segment;

  /// Punto della polilinea più vicino.
  final LatLng snapped;
}

/// Misure su una polilinea: distanza di un punto dai tratti (non dai soli
/// vertici) e metri dalla partenza.
///
/// I servizi di percorso danno pochi vertici sui rettilinei, anche uno ogni
/// 100-200 m: un ostacolo a metà di un tratto, a 5 m dalla linea, dista
/// molto da entrambi i vertici. Va creata una volta per percorso e riusata
/// per tutti i punti da misurare.
class PolylineMeasure {
  PolylineMeasure(this.points) : _cumulative = _cumulate(points) {
    for (final p in points) {
      if (p.latitude < _minLat) _minLat = p.latitude;
      if (p.latitude > _maxLat) _maxLat = p.latitude;
      if (p.longitude < _minLng) _minLng = p.longitude;
      if (p.longitude > _maxLng) _maxLng = p.longitude;
    }
  }

  final List<LatLng> points;
  final List<double> _cumulative;
  double _minLat = double.infinity;
  double _maxLat = -double.infinity;
  double _minLng = double.infinity;
  double _maxLng = -double.infinity;

  /// Lunghezza in metri (somma delle distanze tra i vertici).
  double get length => _cumulative.isEmpty ? 0 : _cumulative.last;

  /// Metri dalla partenza al vertice [i], con [i] limitato agli indici
  /// validi (0 con una polilinea vuota). Serve a trasformare gli indici dei
  /// servizi di percorso (`extras` di OpenRouteService, manovre di Valhalla)
  /// in posizioni lungo il percorso.
  double alongAtIndex(int i) {
    if (_cumulative.isEmpty) return 0;
    return _cumulative[i.clamp(0, _cumulative.length - 1)];
  }

  /// Il punto della polilinea a [along] metri dalla partenza, limitato
  /// all'intervallo [0, length]: ricerca binaria del tratto e interpolazione
  /// lineare al suo interno. Con un solo punto restituisce quel punto; una
  /// polilinea vuota non ha punti (errore in debug, (0, 0) altrimenti).
  LatLng pointAt(double along) {
    assert(points.isNotEmpty, 'pointAt su una polilinea vuota');
    if (points.isEmpty) return const LatLng(0, 0);
    if (points.length == 1 || along <= 0) return points.first;
    if (along >= length) return points.last;
    // L'ultimo vertice con distanza dalla partenza ≤ along.
    var low = 0;
    var high = _cumulative.length - 1;
    while (low < high) {
      final middle = (low + high + 1) ~/ 2;
      if (_cumulative[middle] <= along) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    final i = math.min(low, points.length - 2);
    final segment = _cumulative[i + 1] - _cumulative[i];
    final t = segment <= 0 ? 0.0 : ((along - _cumulative[i]) / segment);
    final a = points[i], b = points[i + 1];
    return LatLng(
      a.latitude + (b.latitude - a.latitude) * t,
      a.longitude + (b.longitude - a.longitude) * t,
    );
  }

  /// Il pezzo di polilinea tra [from] e [to] metri dalla partenza (limitati
  /// a [0, length]): il punto iniziale, i vertici in mezzo e il punto
  /// finale. Vuoto se la polilinea è vuota.
  List<LatLng> slice(double from, double to) {
    if (points.isEmpty) return const [];
    var start = from.clamp(0.0, length);
    var end = to.clamp(0.0, length);
    if (end < start) (start, end) = (end, start);
    return [
      pointAt(start),
      for (var i = 0; i < points.length; i++)
        if (_cumulative[i] > start && _cumulative[i] < end) points[i],
      pointAt(end),
    ];
  }

  static List<double> _cumulate(List<LatLng> points) {
    final result = <double>[];
    var total = 0.0;
    for (var i = 0; i < points.length; i++) {
      if (i > 0) total += haversineDistance(points[i - 1], points[i]);
      result.add(total);
    }
    return result;
  }

  /// Il punto della polilinea più vicino a [p], oppure `null` se la
  /// polilinea è vuota o nessun tratto è entro [maxDistance] metri.
  ///
  /// A parità di distanza (entro 1 cm) vince il tratto che viene prima: su
  /// un percorso che passa due volte nello stesso punto conta il primo
  /// passaggio.
  PolylineHit? nearest(LatLng p, {double maxDistance = double.infinity}) {
    if (points.isEmpty) return null;
    if (points.length == 1) {
      final d = haversineDistance(points.first, p);
      if (d > maxDistance) return null;
      return PolylineHit(
        offset: d,
        along: 0,
        segment: 0,
        snapped: points.first,
      );
    }

    // Prefiltro a riquadro: con una distanza massima si scartano subito i
    // punti lontani dall'intera polilinea e poi i tratti lontani.
    final filter = maxDistance.isFinite;
    var dLat = 0.0;
    var dLng = 0.0;
    if (filter) {
      final margin = maxDistance * 1.1;
      final maxAbsLat = math.min(
        math.max(_minLat.abs(), _maxLat.abs()),
        89.0,
      );
      dLat = margin / 110540;
      dLng = margin / (111320 * math.cos(maxAbsLat * math.pi / 180));
      if (p.latitude < _minLat - dLat ||
          p.latitude > _maxLat + dLat ||
          p.longitude < _minLng - dLng ||
          p.longitude > _maxLng + dLng) {
        return null;
      }
    }

    var bestSegment = -1;
    var bestOffset = double.infinity;
    var bestT = 0.0;
    for (var i = 0; i < points.length - 1; i++) {
      final a = points[i], b = points[i + 1];
      if (filter) {
        final south = math.min(a.latitude, b.latitude) - dLat;
        final north = math.max(a.latitude, b.latitude) + dLat;
        final west = math.min(a.longitude, b.longitude) - dLng;
        final east = math.max(a.longitude, b.longitude) + dLng;
        if (p.latitude < south ||
            p.latitude > north ||
            p.longitude < west ||
            p.longitude > east) {
          continue;
        }
      }
      final (t, d) = _projectOnSegment(p, a, b);
      if (d < bestOffset - 0.01) {
        bestOffset = d;
        bestSegment = i;
        bestT = t;
      }
    }
    if (bestSegment < 0 || bestOffset > maxDistance) return null;

    final a = points[bestSegment], b = points[bestSegment + 1];
    final segmentLength =
        _cumulative[bestSegment + 1] - _cumulative[bestSegment];
    return PolylineHit(
      offset: bestOffset,
      along: _cumulative[bestSegment] + bestT * segmentLength,
      segment: bestSegment,
      snapped: LatLng(
        a.latitude + (b.latitude - a.latitude) * bestT,
        a.longitude + (b.longitude - a.longitude) * bestT,
      ),
    );
  }
}

/// Distanza in metri di [p] dal tratto più vicino di [points];
/// `double.infinity` se la polilinea è vuota o se nessun tratto è entro
/// [maxDistance].
double distanceToPolyline(
  List<LatLng> points,
  LatLng p, {
  double maxDistance = double.infinity,
}) =>
    PolylineMeasure(points).nearest(p, maxDistance: maxDistance)?.offset ??
    double.infinity;

/// Metri dalla partenza di [points] al punto più vicino a [p]; `null` se la
/// polilinea è vuota o se nessun tratto è entro [maxDistance].
double? alongOnPolyline(
  List<LatLng> points,
  LatLng p, {
  double maxDistance = double.infinity,
}) => PolylineMeasure(points).nearest(p, maxDistance: maxDistance)?.along;

/// Proiezione di [p] sul tratto [a]-[b] su un piano locale centrato su [p]
/// (la stessa formula di `routeBearingAt`): la frazione `t` del tratto, tra
/// 0 e 1, e la distanza in metri. Un tratto nullo dà `t` = 0.
(double, double) _projectOnSegment(LatLng p, LatLng a, LatLng b) {
  final cosLat = math.cos(p.latitude * math.pi / 180);
  double x(LatLng q) => (q.longitude - p.longitude) * 111320 * cosLat;
  double y(LatLng q) => (q.latitude - p.latitude) * 110540;
  final ax = x(a), ay = y(a), bx = x(b), by = y(b);
  final dx = bx - ax, dy = by - ay;
  final length2 = dx * dx + dy * dy;
  var t = length2 == 0 ? 0.0 : -(ax * dx + ay * dy) / length2;
  t = t.clamp(0.0, 1.0);
  final cx = ax + t * dx, cy = ay + t * dy;
  return (t, math.sqrt(cx * cx + cy * cy));
}
