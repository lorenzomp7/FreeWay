import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import 'geo_utils.dart';

/// Converte gli `edges` della risposta `trace_attributes` di Valhalla negli
/// `extras` di OpenRouteService
/// (`{'waytype': {'values': [[da, a, codice]]}, 'surface': {...}}`), con gli
/// indici di [points].
///
/// Le posizioni si ricavano dalle lunghezze dei tratti (`length`, in km),
/// cumulate e scalate sulla lunghezza di [points]: gli indici del tracciato
/// di Valhalla non servono, perché con `edge_walk` può avere più punti.
Map<String, dynamic> valhallaExtras(
  Map<String, dynamic> data,
  List<LatLng> points,
) {
  final edges = data['edges'];
  if (edges is! List || points.length < 2) return const {};
  final lengths = <double>[
    for (final edge in edges)
      edge is Map && edge['length'] is num
          ? (edge['length'] as num).toDouble() * 1000
          : 0.0,
  ];
  final total = lengths.fold<double>(0, (a, b) => a + b);
  final measure = PolylineMeasure(points);
  if (total <= 0 || measure.length <= 0) return const {};
  final scale = measure.length / total;
  final last = points.length - 1;

  // Vertice più vicino a una distanza: i confini dei tratti non coincidono
  // quasi mai con un vertice, e le lunghezze di Valhalla (km a 3 decimali)
  // sono arrotondate al metro.
  int nearestIndex(double meters) {
    var best = 0;
    var bestGap = double.infinity;
    for (var i = 0; i <= last; i++) {
      final gap = (measure.alongAtIndex(i) - meters).abs();
      if (gap < bestGap) {
        best = i;
        bestGap = gap;
      }
    }
    return best;
  }

  final waytype = <List<int>>[];
  final surface = <List<int>>[];
  void add(List<List<int>> values, int from, int to, int code) {
    if (values.isNotEmpty && values.last[2] == code && values.last[1] >= from) {
      values.last[1] = to;
    } else {
      values.add([from, to, code]);
    }
  }

  var begin = 0.0;
  for (var i = 0; i < edges.length; i++) {
    final edge = edges[i];
    final end = begin + lengths[i];
    final startMeters = begin * scale;
    final endMeters = end * scale;
    begin = end;
    if (edge is! Map || lengths[i] <= 0) continue;
    var from = nearestIndex(startMeters);
    if (from >= last) from = last - 1;
    var to = nearestIndex(endMeters);
    if (to <= from) to = from + 1;
    final type = valhallaWaytype(edge['use'] as String?);
    if (type != null) add(waytype, from, to, type);
    final code = valhallaSurfaceCode(edge['surface'] as String?);
    if (code != null) add(surface, from, to, code);
  }
  return {
    if (waytype.isNotEmpty) 'waytype': {'values': waytype},
    if (surface.isNotEmpty) 'surface': {'values': surface},
  };
}

/// Tipo di via di OpenRouteService per l'uso di un tratto di Valhalla: scale
/// e scale mobili 8, lavori in corso 10; `null` per il resto.
@visibleForTesting
int? valhallaWaytype(String? use) => switch (use) {
  'steps' || 'escalator' => 8,
  'construction' => 10,
  _ => null,
};

/// Codice di fondo di OpenRouteService per il `surface` di Valhalla; `null`
/// se mancante o sconosciuto.
@visibleForTesting
int? valhallaSurfaceCode(String? surface) => switch (surface) {
  'paved_smooth' => 3,
  'paved' => 1,
  'compacted' => 8,
  'paved_rough' => 5,
  'gravel' => 10,
  'dirt' => 11,
  'path' || 'impassable' => 2,
  _ => null,
};
