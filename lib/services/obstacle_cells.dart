import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import 'geo_utils.dart';

// Celle delle segnalazioni (voci 109 e 110 del Piano).
//
// Ogni segnalazione ha il campo `cella`: il geohash di 5 caratteri del suo
// punto. La mappa ascolta solo le celle che vede, invece di tutta la
// raccolta. Le funzioni di questo file sono pure (niente Firestore) e danno
// le stesse celle dello script tools/migrazione-celle/geohash.mjs.

/// Caratteri del geohash.
const int kCellPrecision = 5;

/// Celle ascoltate al massimo per la vista (e, a parte, per il percorso).
const int kMaxAreaCells = 12;

/// Segnalazioni lette al massimo per cella e per ascolto.
const int kCellLimit = 300;

/// Sotto questo zoom la mappa mostra il conteggio per cella invece dei
/// singoli ostacoli.
const double kCellDetailMinZoom = 13;

/// Alfabeto base32 del geohash (senza a, i, l, o).
const String _base32 = '0123456789bcdefghjkmnpqrstuvwxyz';

/// Geohash di ([lat], [lng]) con [precision] caratteri. Latitudine e
/// longitudine fuori dai limiti si fermano ai bordi.
String geohash(double lat, double lng, [int precision = kCellPrecision]) {
  final double clampedLat = lat.clamp(-90.0, 90.0).toDouble();
  final double clampedLng = lng.clamp(-180.0, 180.0).toDouble();
  var south = -90.0, north = 90.0, west = -180.0, east = 180.0;
  final out = StringBuffer();
  var bit = 0, ch = 0;
  var evenBit = true;
  while (out.length < precision) {
    if (evenBit) {
      final mid = (west + east) / 2;
      if (clampedLng >= mid) {
        ch = (ch << 1) | 1;
        west = mid;
      } else {
        ch <<= 1;
        east = mid;
      }
    } else {
      final mid = (south + north) / 2;
      if (clampedLat >= mid) {
        ch = (ch << 1) | 1;
        south = mid;
      } else {
        ch <<= 1;
        north = mid;
      }
    }
    evenBit = !evenBit;
    if (++bit == 5) {
      out.write(_base32[ch]);
      bit = 0;
      ch = 0;
    }
  }
  return out.toString();
}

/// Riquadro della cella [cell].
({double south, double west, double north, double east}) cellBounds(
  String cell,
) {
  var south = -90.0, north = 90.0, west = -180.0, east = 180.0;
  var evenBit = true;
  for (final char in cell.split('')) {
    final value = _base32.indexOf(char);
    for (var mask = 16; mask > 0; mask >>= 1) {
      final set = (value & mask) != 0;
      if (evenBit) {
        final mid = (west + east) / 2;
        if (set) {
          west = mid;
        } else {
          east = mid;
        }
      } else {
        final mid = (south + north) / 2;
        if (set) {
          south = mid;
        } else {
          north = mid;
        }
      }
      evenBit = !evenBit;
    }
  }
  return (south: south, west: west, north: north, east: east);
}

/// Il centro della cella [cell].
LatLng cellCenter(String cell) {
  final b = cellBounds(cell);
  return LatLng((b.south + b.north) / 2, (b.west + b.east) / 2);
}

// Con 5 caratteri (25 bit) la longitudine ha 13 bit e la latitudine 12: le
// celle sono quadrate in gradi (circa 3,4 x 4,9 km a 45° di latitudine).
const int _lngBits = (kCellPrecision * 5 + 1) ~/ 2;
const int _latBits = (kCellPrecision * 5) ~/ 2;
const int _lngCells = 1 << _lngBits;
const int _latCells = 1 << _latBits;
const double _cellWidth = 360 / _lngCells;
const double _cellHeight = 180 / _latCells;

int _row(double lat) {
  final index = ((lat.clamp(-90.0, 90.0) + 90) / _cellHeight).floor();
  return index.clamp(0, _latCells - 1).toInt();
}

int _column(double lng) {
  final index = ((lng.clamp(-180.0, 180.0) + 180) / _cellWidth).floor();
  return index.clamp(0, _lngCells - 1).toInt();
}

LatLng _centerOf(int row, int column) => LatLng(
  -90 + (row + 0.5) * _cellHeight,
  -180 + (column + 0.5) * _cellWidth,
);

/// Le celle che coprono il riquadro, per righe da sud a nord; `null` se
/// sono più di [max] (la vista è troppo larga per ascoltarle). Un riquadro
/// rovesciato (sud oltre nord) non ha celle.
List<String>? cellsInBounds(
  double south,
  double west,
  double north,
  double east, {
  int max = kMaxAreaCells,
}) {
  if (south > north || west > east) return const [];
  final firstRow = _row(south), lastRow = _row(north);
  final firstColumn = _column(west), lastColumn = _column(east);
  final count = (lastRow - firstRow + 1) * (lastColumn - firstColumn + 1);
  if (count > max) return null;
  return [
    for (var r = firstRow; r <= lastRow; r++)
      for (var c = firstColumn; c <= lastColumn; c++)
        geohash(_centerOf(r, c).latitude, _centerOf(r, c).longitude),
  ];
}

/// Fino a [max] celle intorno a [center], dalla più vicina: per il conteggio
/// quando la vista è troppo larga per ascoltarle (sono quelle che si
/// contano, senza scaricare le segnalazioni).
List<String> cellsAround(LatLng center, {int max = kMaxAreaCells}) {
  final row = _row(center.latitude), column = _column(center.longitude);
  final near = <(double, String)>[];
  for (var r = row - 1; r <= row + 1; r++) {
    for (var c = column - 2; c <= column + 2; c++) {
      if (r < 0 || r >= _latCells || c < 0 || c >= _lngCells) continue;
      final middle = _centerOf(r, c);
      near.add((
        haversineDistance(center, middle),
        geohash(middle.latitude, middle.longitude),
      ));
    }
  }
  near.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final (_, cell) in near.take(max)) cell];
}

/// La mappa mostra il conteggio per cella (zoom sotto [kCellDetailMinZoom],
/// oppure [cells] è `null`: più celle di quante se ne ascoltano).
bool showsCellCounts(double zoom, List<String>? cells) =>
    zoom < kCellDetailMinZoom || cells == null;

/// Passo con cui si densifica il percorso per non saltare celle.
const double _pathStepMeters = 250;

/// Le celle attraversate da [path], nell'ordine in cui il percorso le
/// visita: i punti si infittiscono ogni 250 m e a ognuno si aggiungono
/// quelli spostati di ±[corridorMeters] in latitudine e longitudine, così un
/// percorso lungo il bordo di una cella prende anche quella accanto.
Set<String> cellsAlongPath(List<LatLng> path, {double corridorMeters = 100}) {
  final cells = <String>{};
  void visit(LatLng p) {
    final dLat = corridorMeters / 111320;
    final cosLat = math.max(math.cos(p.latitude * math.pi / 180), 0.01);
    final dLng = corridorMeters / (111320 * cosLat);
    cells
      ..add(geohash(p.latitude, p.longitude))
      ..add(geohash(p.latitude + dLat, p.longitude))
      ..add(geohash(p.latitude - dLat, p.longitude))
      ..add(geohash(p.latitude, p.longitude + dLng))
      ..add(geohash(p.latitude, p.longitude - dLng));
  }

  if (path.isEmpty) return cells;
  for (var i = 0; i < path.length - 1; i++) {
    final a = path[i], b = path[i + 1];
    final steps = math.max(
      1,
      (haversineDistance(a, b) / _pathStepMeters).ceil(),
    );
    for (var k = 0; k < steps; k++) {
      final t = k / steps;
      visit(
        LatLng(
          a.latitude + (b.latitude - a.latitude) * t,
          a.longitude + (b.longitude - a.longitude) * t,
        ),
      );
    }
  }
  visit(path.last);
  return cells;
}

/// Le celle da ascoltare ([add]) e da staccare ([drop]) passando da
/// [before] ad [after].
({Set<String> add, Set<String> drop}) diffCells(
  Set<String> before,
  Set<String> after,
) => (add: after.difference(before), drop: before.difference(after));
