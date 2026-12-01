import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

/// Un'inquadratura della mappa: centro e livello di zoom.
class CameraStep {
  const CameraStep(this.center, this.zoom);

  final LatLng center;
  final double zoom;

  @override
  String toString() => 'CameraStep($center, $zoom)';
}

/// Quante volte il lato maggiore dello schermo si può attraversare con
/// un'animazione. Oltre, la mappa salta direttamente: l'animazione
/// scaricherebbe le tile di tutta la strada e sembrerebbe lenta.
const double maxAnimatedScreens = 2.5;

/// Lato di una tile in pixel logici, come in flutter_map.
const double _tileSize = 256;

/// Coordinate del mondo nella proiezione di Mercatore (0..1 su entrambi gli
/// assi), la stessa delle tile: interpolando qui il centro si muove in linea
/// retta sullo schermo.
({double x, double y}) _project(LatLng point) {
  final lat = point.latitude.clamp(-85.05112878, 85.05112878) * math.pi / 180;
  final x = (point.longitude + 180) / 360;
  final y = (1 - math.log(math.tan(lat) + 1 / math.cos(lat)) / math.pi) / 2;
  return (x: x, y: y);
}

LatLng _unproject(({double x, double y}) point) {
  final n = math.pi * (1 - 2 * point.y);
  final lat = math.atan((math.exp(n) - math.exp(-n)) / 2) * 180 / math.pi;
  return LatLng(lat, point.x * 360 - 180);
}

/// Inquadratura a metà strada tra [from] e [to]: [t] va da 0 (partenza) a
/// 1 (arrivo) ed è già passato per la curva dell'animazione.
///
/// Lo zoom cambia in modo lineare, cioè con la stessa velocità percepita a
/// ogni livello; il centro si sposta in linea retta sullo schermo.
CameraStep interpolateCamera(CameraStep from, CameraStep to, double t) {
  if (t <= 0) return from;
  if (t >= 1) return to;
  final a = _project(from.center);
  final b = _project(to.center);
  var dx = b.x - a.x;
  // Attraverso l'antimeridiano si passa dalla strada più corta.
  if (dx > 0.5) dx -= 1;
  if (dx < -0.5) dx += 1;
  var x = a.x + dx * t;
  if (x < 0) x += 1;
  if (x >= 1) x -= 1;
  final y = a.y + (b.y - a.y) * t;
  return CameraStep(
    _unproject((x: x, y: y)),
    from.zoom + (to.zoom - from.zoom) * t,
  );
}

/// Vero se conviene animare il passaggio da [from] a [to] su uno schermo
/// grande [width] x [height] pixel logici: la meta non è già inquadrata
/// esattamente e la distanza, misurata allo zoom più lontano dei due, non
/// supera [maxAnimatedScreens] schermi.
bool shouldAnimateCamera(
  CameraStep from,
  CameraStep to,
  double width,
  double height,
) {
  final a = _project(from.center);
  final b = _project(to.center);
  var dx = (b.x - a.x).abs();
  if (dx > 0.5) dx = 1 - dx;
  final dy = (b.y - a.y).abs();
  final zoomChange = (to.zoom - from.zoom).abs();
  if (dx < 1e-12 && dy < 1e-12 && zoomChange < 1e-6) return false;
  final scale = _tileSize * math.pow(2, math.min(from.zoom, to.zoom));
  final pixels = math.sqrt(dx * dx + dy * dy) * scale;
  final screen = math.max(width, height);
  if (screen <= 0) return false;
  return pixels <= maxAnimatedScreens * screen;
}

/// Direzione delle frecce che spostano la mappa senza trascinarla.
enum PanDirection {
  north('nord'),
  south('sud'),
  east('est'),
  west('ovest');

  const PanDirection(this.label);

  /// Nome del punto cardinale, per tooltip e lettore di schermo.
  final String label;
}

/// Parte dello schermo di cui si sposta la mappa con una freccia: un quinto,
/// come le frecce della tastiera nelle mappe web.
const double panFraction = 0.2;

/// Centro della mappa dopo una freccia verso [direction], su uno schermo di
/// [width] x [height] pixel logici a [zoom]: [fraction] dell'altezza verso
/// nord e sud, della larghezza verso est e ovest.
///
/// Lo spostamento è geografico: con la mappa ruotata «nord» resta il nord
/// vero. Ai bordi della proiezione la mappa si ferma (il centro non cambia
/// più) e attraverso l'antimeridiano la longitudine si avvolge.
LatLng panCenter(
  LatLng center,
  double zoom,
  PanDirection direction,
  double width,
  double height, {
  double fraction = panFraction,
}) {
  if (width <= 0 || height <= 0) return center;
  final p = _project(center);
  final scale = _tileSize * math.pow(2, zoom);
  final vertical =
      direction == PanDirection.north || direction == PanDirection.south;
  final shift = fraction * (vertical ? height : width) / scale;
  var x = p.x;
  var y = p.y;
  switch (direction) {
    case PanDirection.north:
      y -= shift;
    case PanDirection.south:
      y += shift;
    case PanDirection.east:
      x += shift;
    case PanDirection.west:
      x -= shift;
  }
  y = y.clamp(0.0, 1.0).toDouble();
  // Il resto di Dart non è mai negativo: x torna in 0..1.
  x = x % 1.0;
  return _unproject((x: x, y: y));
}

/// Rotazione della mappa a metà strada tra [from] e [to] (gradi), girando
/// dalla parte più corta: da 350° a 10° passa per 0°, non per 180°.
double interpolateRotation(double from, double to, double t) {
  if (t <= 0) return from;
  var delta = (to - from) % 360;
  if (delta > 180) delta -= 360;
  if (t >= 1) return from + delta;
  return from + delta * t;
}

/// Vero se la mappa, ruotata di [rotation] gradi, non ha il nord in alto
/// (con una tolleranza di mezzo grado).
bool isRotated(double rotation) {
  final r = rotation % 360;
  return r > 0.5 && r < 359.5;
}

/// Vero se il pulsante + può ancora ingrandire: falso allo zoom massimo
/// (con un centesimo di tolleranza per gli arrotondamenti dell'animazione).
bool zoomInAllowed(double zoom, double maxZoom) => zoom < maxZoom - 0.01;

/// Vero se il pulsante − può ancora ridurre: falso allo zoom minimo.
bool zoomOutAllowed(double zoom, double minZoom) => zoom > minZoom + 0.01;

/// Zoom dopo un pizzico sul touchpad o Ctrl + rotellina: il browser manda un
/// fattore di scala (2 = il doppio) e un livello di zoom in più lo raddoppia.
double zoomAfterScale(
  double zoom,
  double scale,
  double minZoom,
  double maxZoom,
) {
  if (!scale.isFinite || scale <= 0) return zoom;
  final next = zoom + math.log(scale) / math.ln2;
  return next.clamp(minZoom, maxZoom).toDouble();
}
