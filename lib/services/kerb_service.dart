import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../models/route_option.dart';
import '../models/route_preferences.dart';
import 'geo_utils.dart';

/// Verso in cui si supera un cordolo lungo il percorso.
enum KerbDirection {
  /// Dalla strada al marciapiede: alla fine di un attraversamento.
  up,

  /// Dal marciapiede alla strada: all'inizio di un attraversamento.
  down,

  /// Cordolo fuori da un attraversamento: il verso non si sa.
  unknown,
}

/// Un nodo di OpenStreetMap con un cordolo (`kerb`, `kerb:height`, `curb`,
/// `sloped_curb`).
class OsmKerb {
  const OsmKerb({
    required this.id,
    required this.position,
    this.heightCm,
    this.measured = true,
  });

  final int id;
  final LatLng position;

  /// Altezza in centimetri; `null` se i tag non la dicono.
  final int? heightCm;

  /// `true` se l'altezza viene da `kerb:height`; `false` se è dedotta dal
  /// tipo di cordolo (per esempio `kerb=raised`, 15 cm).
  final bool measured;
}

/// Un attraversamento pedonale (`footway=crossing`) con i suoi nodi, in
/// ordine.
class OsmCrossing {
  const OsmCrossing({
    required this.id,
    required this.nodeIds,
    required this.geometry,
  });

  final int id;
  final List<int> nodeIds;
  final List<LatLng> geometry;
}

/// Un cordolo che il percorso supera.
class KerbOnRoute {
  const KerbOnRoute({
    required this.position,
    required this.along,
    required this.heightCm,
    required this.direction,
    this.measured = true,
  });

  final LatLng position;

  /// Metri dalla partenza del tratto controllato.
  final double along;
  final int heightCm;
  final KerbDirection direction;

  /// Vedi [OsmKerb.measured].
  final bool measured;
}

/// `true` se [tags] hanno un'altezza leggibile in `kerb:height`.
@visibleForTesting
bool kerbHeightMeasured(Map<String, dynamic> tags) =>
    _heightCm(tags['kerb:height']) != null;

/// Altezza in centimetri da `kerb:height` (con l'unità o, senza, in metri
/// fino a 0,5 e in centimetri oltre) oppure dal tipo di cordolo (`kerb`,
/// `curb`, `sloped_curb`). `null` se i tag non bastano: quel cordolo non si
/// segnala.
@visibleForTesting
int? kerbHeightCm(Map<String, dynamic> tags) {
  final height = _heightCm(tags['kerb:height']);
  if (height != null) return height;
  for (final key in const ['kerb', 'curb']) {
    final value = tags[key];
    if (value is String) {
      final cm = _kerbTypes[value.trim().toLowerCase()];
      if (cm != null) return cm;
    }
  }
  final sloped = tags['sloped_curb'];
  if (sloped is String) return _slopedCurbTypes[sloped.trim().toLowerCase()];
  return null;
}

/// Tipi di `kerb` (e `curb`) con un'altezza tipica in centimetri.
const Map<String, int> _kerbTypes = {
  'lowered': 3,
  'low': 3,
  'dropped': 3,
  'sloped': 3,
  'yes': 3,
  'flush': 0,
  'at_grade': 0,
  'no': 0,
  'none': 0,
  'raised': 15,
  'regular': 15,
  'rolled': 15,
};

/// Valori di `sloped_curb`: "yes" è ribassato, "no" è un cordolo normale.
const Map<String, int> _slopedCurbTypes = {
  'yes': 3,
  'both': 3,
  'low': 3,
  'lowered': 3,
  'at_grade': 0,
  'flush': 0,
  'no': 15,
  'none': 15,
  'one': 15,
  'regular': 15,
};

final RegExp _heightPattern = RegExp(r'^(\d+(?:[.,]\d+)?)\s*(mm|cm|m)?$');

int? _heightCm(Object? raw) {
  if (raw is! String) return null;
  final match = _heightPattern.firstMatch(raw.trim().toLowerCase());
  if (match == null) return null;
  final value = double.parse(match.group(1)!.replaceAll(',', '.'));
  final cm = switch (match.group(2)) {
    'mm' => value / 10,
    'cm' => value,
    'm' => value * 100,
    // Senza unità OpenStreetMap usa i metri; "4" sono però centimetri.
    _ => value <= 0.5 ? value * 100 : value,
  };
  return cm.round();
}

/// Distanza massima tra il percorso e i due estremi di un attraversamento
/// percorso.
const double _crossingEndMeters = 4;

/// Distanza massima dal percorso di un cordolo fuori dagli attraversamenti.
const double _isolatedKerbMeters = 1.5;

/// I cordoli che [route] supera, in ordine lungo il percorso.
///
/// Un attraversamento è percorso se entrambi gli estremi e il punto medio
/// sono entro 4 m dal percorso e il percorso ne copre almeno il 60% della
/// lunghezza (un giro dell'isolato da un estremo all'altro non conta): i suoi
/// cordoli prima del punto medio si scendono, quelli dopo si salgono. Un
/// cordolo fuori dagli attraversamenti, entro 1,5 m dal percorso, ha verso
/// sconosciuto. I cordoli di un attraversamento non percorso (per esempio
/// lungo il marciapiede) e quelli senza altezza si ignorano.
@visibleForTesting
List<KerbOnRoute> kerbsOnRoute(
  List<LatLng> route,
  List<OsmKerb> kerbs,
  List<OsmCrossing> crossings,
) {
  if (route.length < 2 || kerbs.isEmpty) return const [];
  final measure = PolylineMeasure(route);
  final kerbById = {for (final kerb in kerbs) kerb.id: kerb};
  final onCrossings = <int>{for (final crossing in crossings) ...crossing.nodeIds};
  final found = <int, KerbOnRoute>{};

  for (final crossing in crossings) {
    if (crossing.geometry.length < 2) continue;
    final from = measure.nearest(
      crossing.geometry.first,
      maxDistance: _crossingEndMeters,
    );
    final to = measure.nearest(
      crossing.geometry.last,
      maxDistance: _crossingEndMeters,
    );
    if (from == null || to == null) continue;
    final length = PolylineMeasure(crossing.geometry).length;
    if (length <= 0 || (to.along - from.along).abs() < 0.6 * length) {
      continue;
    }
    final middlePoint = _pointAlong(crossing.geometry, length / 2);
    if (measure.nearest(middlePoint, maxDistance: _crossingEndMeters) ==
        null) {
      continue;
    }
    final middle = (from.along + to.along) / 2;
    for (final id in crossing.nodeIds) {
      final kerb = kerbById[id];
      final height = kerb?.heightCm;
      if (kerb == null || height == null || found.containsKey(id)) continue;
      final along = measure.nearest(kerb.position)?.along ?? from.along;
      found[id] = KerbOnRoute(
        position: kerb.position,
        along: along,
        heightCm: height,
        direction: along < middle ? KerbDirection.down : KerbDirection.up,
        measured: kerb.measured,
      );
    }
  }

  for (final kerb in kerbs) {
    final height = kerb.heightCm;
    if (height == null || onCrossings.contains(kerb.id)) continue;
    final hit = measure.nearest(
      kerb.position,
      maxDistance: _isolatedKerbMeters,
    );
    if (hit == null) continue;
    found[kerb.id] = KerbOnRoute(
      position: kerb.position,
      along: hit.along,
      heightCm: height,
      direction: KerbDirection.unknown,
      measured: kerb.measured,
    );
  }

  return found.values.toList()..sort((a, b) => a.along.compareTo(b.along));
}

/// Il punto a [meters] dall'inizio di [line].
LatLng _pointAlong(List<LatLng> line, double meters) {
  var left = meters;
  for (var i = 0; i < line.length - 1; i++) {
    final a = line[i], b = line[i + 1];
    final segment = haversineDistance(a, b);
    if (segment > 0 && left <= segment) {
      final t = left / segment;
      return LatLng(
        a.latitude + (b.latitude - a.latitude) * t,
        a.longitude + (b.longitude - a.longitude) * t,
      );
    }
    left -= segment;
  }
  return line.last;
}

int _limitCm(MaxKerb limit) => (limit.meters * 100).round();

/// Avviso «cordolo alto» per i cordoli più alti del limite di quel verso
/// ([up] per salire, [down] per scendere, il più basso se il verso non si
/// sa); `null` se sono tutti entro i limiti. Le posizioni dei cordoli
/// oltre i limiti ([RouteWarning.positions]) sono quelle di
/// [KerbOnRoute.along] più [offset] (in auto, i metri prima del tratto a
/// piedi).
@visibleForTesting
RouteWarning? kerbWarning(
  List<KerbOnRoute> kerbs, {
  required MaxKerb up,
  required MaxKerb down,
  double offset = 0,
}) {
  final strictest = up.meters <= down.meters ? up : down;
  final over = <(KerbOnRoute, int)>[];
  for (final kerb in kerbs) {
    final limit = _limitCm(switch (kerb.direction) {
      KerbDirection.up => up,
      KerbDirection.down => down,
      KerbDirection.unknown => strictest,
    });
    if (kerb.heightCm > limit) over.add((kerb, limit));
  }
  if (over.isEmpty) return null;
  final positions = [for (final (kerb, _) in over) kerb.along + offset];
  if (over.length == 1) {
    final (kerb, limit) = over.single;
    final where = switch (kerb.direction) {
      KerbDirection.up => 'da salire ',
      KerbDirection.down => 'da scendere ',
      KerbDirection.unknown => '',
    };
    // Un'altezza dedotta dal tipo (15 cm per kerb=raised) non è una misura.
    final height = kerb.measured ? 'di ${kerb.heightCm} cm' : 'non ribassato';
    return RouteWarning(
      RouteWarningKind.highKerb,
      0,
      count: 1,
      detail: '$where$height',
      limit: '$limit cm',
      positions: positions,
    );
  }
  var highest = over.first;
  for (final entry in over) {
    if (entry.$1.heightCm > highest.$1.heightCm) highest = entry;
  }
  return RouteWarning(
    RouteWarningKind.highKerb,
    0,
    count: over.length,
    detail: highest.$1.measured
        ? 'fino a ${highest.$1.heightCm} cm'
        : 'anche non ribassati',
    limit: '${highest.$2} cm',
    positions: positions,
  );
}

/// Cerca su OpenStreetMap (tramite Overpass) i cordoli lungo i percorsi in
/// sedia a rotelle e segnala quelli più alti dei limiti scelti, nel verso di
/// marcia: OpenRouteService ha un solo limite per i cordoli, senza verso.
class KerbService {
  KerbService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static final Uri endpoint = Uri.https('overpass-api.de', '/api/interpreter');

  /// Distanza dal percorso entro cui cercare, in metri.
  static const int corridorMeters = 20;

  /// Punti al massimo per percorso nella richiesta.
  static const int maxQueryPoints = 100;

  /// Percorsi controllati, dal primo.
  static const int maxRoutes = 3;

  /// Aggiunge l'avviso «cordolo alto» ai primi tre percorsi (in auto solo
  /// al tratto dopo il parcheggio), dopo gli avvisi di pendenza, senza
  /// riordinarli. Si aggiornano solo i percorsi entrati o usciti dai limiti
  /// ([relabel]). Se Overpass è lento o non risponde i percorsi restano come
  /// sono e il risultato è `false`.
  Future<bool> annotate(
    List<RouteOption> routes,
    RoutePreferences prefs, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final checked = routes.take(maxRoutes).toList();
    final walks = [for (final route in checked) walkPoints(route)];
    if (walks.every((points) => points.length < 2)) return false;
    final (List<OsmKerb>, List<OsmCrossing>) found;
    try {
      // Modulo semplice, senza intestazioni in più: nel browser non serve il
      // controllo preventivo CORS.
      final response = await _client
          .post(endpoint, body: {'data': buildQuery(walks)})
          .timeout(timeout);
      if (response.statusCode != 200) return false;
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is! Map<String, dynamic>) return false;
      found = parse(data);
    } catch (_) {
      return false;
    }
    final (kerbs, crossings) = found;
    final overBefore = [for (final route in checked) route.exceedsLimits];
    for (var i = 0; i < checked.length; i++) {
      final route = checked[i];
      final warning = kerbWarning(
        kerbsOnRoute(walks[i], kerbs, crossings),
        up: prefs.maxKerbUp,
        down: prefs.maxKerbDown,
        offset: walkOffset(route),
      );
      final warnings = route.warnings
          .where((w) => w.kind != RouteWarningKind.highKerb)
          .toList();
      if (warning != null) {
        var at = 0;
        for (var j = 0; j < warnings.length; j++) {
          if (_slopeKinds.contains(warnings[j].kind)) at = j + 1;
        }
        warnings.insert(at, warning);
      }
      route.warnings = warnings;
    }
    relabel(routes, overBefore);
    return true;
  }

  /// Dopo i cordoli, senza riordinare e senza riscrivere le altre
  /// etichette («Meno traffico», «Più corto»…): un percorso che ora supera i
  /// limiti non è più «Consigliato» e, se è il primo e i dati sono
  /// verificati, si chiama «Oltre i limiti» come per le pendenze. Il primo
  /// che torna nei limiti torna «Evita ostacoli» se gli altri hanno ostacoli
  /// che non si superano, altrimenti «Consigliato» (in auto sempre
  /// «Consigliato»). [exceededBefore] dice, per i primi percorsi, se
  /// superavano i limiti prima. Si usa anche dopo un cambio di velocità
  /// ([RoutingService.withPaceRanked]) e per le copie mostrate
  /// ([copyWarnings]).
  static void relabel(List<RouteOption> routes, List<bool> exceededBefore) {
    for (var i = 0; i < exceededBefore.length && i < routes.length; i++) {
      final route = routes[i];
      if (route.exceedsLimits == exceededBefore[i]) continue;
      final verified = route.dataLevel != RouteDataLevel.unverified;
      if (route.exceedsLimits) {
        route.isRecommended = false;
        if (i == 0 && verified) route.label = 'Oltre i limiti';
      } else if (i == 0 && verified && route.label == 'Oltre i limiti') {
        // Come in RoutingService.labelWheelchairRoutes: «Evita ostacoli» se
        // gli altri hanno ostacoli che non si superano.
        final avoids =
            route.blockingCount == 0 && routes.any((r) => r.blockingCount > 0);
        route
          ..isRecommended = true
          ..label = route.usesCar
              ? 'Consigliato'
              : (avoids ? 'Evita ostacoli' : 'Consigliato');
      }
    }
  }

  /// Passa gli avvisi calcolati da [annotate] su [annotated] ai percorsi
  /// mostrati ([shown]): copie degli stessi percorsi (stessi punti e
  /// servizio), anche con un'altra velocità e in un altro ordine. Gli
  /// avvisi vanno al percorso con gli stessi punti; poi [relabel]
  /// sull'ordine mostrato, così un percorso che ora supera i limiti perde
  /// «Consigliato» anche se l'ordine è cambiato. `false`, senza toccare
  /// nulla, se i percorsi non sono gli stessi.
  static bool copyWarnings(
    List<RouteOption> shown,
    List<RouteOption> annotated,
  ) {
    if (shown.length != annotated.length) return false;
    final sources = <RouteOption>[];
    for (final copy in shown) {
      final source = annotated
          .where(
            (r) =>
                identical(r.points, copy.points) &&
                r.provider == copy.provider,
          )
          .firstOrNull;
      if (source == null) return false;
      sources.add(source);
    }
    final exceededBefore = [for (final copy in shown) copy.exceedsLimits];
    for (var i = 0; i < shown.length; i++) {
      shown[i].warnings = sources[i].warnings;
    }
    relabel(shown, exceededBefore);
    return true;
  }

  static const Set<RouteWarningKind> _slopeKinds = {
    RouteWarningKind.steps,
    RouteWarningKind.steepUp,
    RouteWarningKind.steepDown,
  };

  /// I punti percorsi in sedia a rotelle: in auto solo dopo il parcheggio.
  @visibleForTesting
  static List<LatLng> walkPoints(RouteOption route) {
    if (!route.usesCar) return route.points;
    final start = route.driveEndIndex + 1;
    if (start >= route.points.length) return const [];
    return route.points.sublist(start);
  }

  /// Metri dalla partenza del percorso al primo punto di [walkPoints]: in
  /// auto la lunghezza del tratto in macchina, altrimenti 0. Trasforma le
  /// posizioni dei cordoli sul tratto a piedi in posizioni sul percorso.
  @visibleForTesting
  static double walkOffset(RouteOption route) => route.usesCar
      ? PolylineMeasure(route.points).alongAtIndex(route.driveEndIndex + 1)
      : 0;

  /// Vertici del percorso a più di 10 m l'uno dall'altro, al massimo
  /// [maxQueryPoints]: con più punti `around` di Overpass segue la linea che
  /// li unisce, quindi servono anche le curve. Oltre il massimo la linea si
  /// semplifica (Douglas-Peucker) entro 5 m, poi entro 10, 20… finché basta.
  @visibleForTesting
  static List<LatLng> queryPoints(List<LatLng> route) {
    final kept = <LatLng>[];
    for (final point in route) {
      if (kept.isEmpty || haversineDistance(kept.last, point) >= 10) {
        kept.add(point);
      }
    }
    if (route.isNotEmpty && kept.last != route.last) kept.add(route.last);
    if (kept.length <= maxQueryPoints) return kept;
    var tolerance = 5.0;
    var simple = simplifyLine(kept, tolerance);
    while (simple.length > maxQueryPoints) {
      tolerance *= 2;
      simple = simplifyLine(kept, tolerance);
    }
    return simple;
  }

  /// Semplificazione di Douglas-Peucker: tiene il primo e l'ultimo punto e
  /// quelli che distano più di [tolerance] metri dalla linea semplificata.
  @visibleForTesting
  static List<LatLng> simplifyLine(List<LatLng> line, double tolerance) {
    if (line.length <= 2) return List.of(line);
    final keep = List<bool>.filled(line.length, false);
    keep[0] = true;
    keep[line.length - 1] = true;
    final stack = <(int, int)>[(0, line.length - 1)];
    while (stack.isNotEmpty) {
      final (first, last) = stack.removeLast();
      var farthest = -1;
      var farthestDistance = tolerance;
      final segment = PolylineMeasure([line[first], line[last]]);
      for (var i = first + 1; i < last; i++) {
        final distance = segment.nearest(line[i])?.offset ?? 0.0;
        if (distance > farthestDistance) {
          farthest = i;
          farthestDistance = distance;
        }
      }
      if (farthest < 0) continue;
      keep[farthest] = true;
      stack
        ..add((first, farthest))
        ..add((farthest, last));
    }
    return [
      for (var i = 0; i < line.length; i++)
        if (keep[i]) line[i],
    ];
  }

  /// Query Overpass: attraversamenti pedonali e nodi con un cordolo entro
  /// [corridorMeters] da ogni percorso, con la geometria delle vie.
  @visibleForTesting
  static String buildQuery(List<List<LatLng>> routes) {
    final filters = StringBuffer();
    for (final route in routes) {
      final points = queryPoints(route);
      if (points.length < 2) continue;
      final coordinates = points
          .map(
            (p) =>
                '${p.latitude.toStringAsFixed(6)},'
                '${p.longitude.toStringAsFixed(6)}',
          )
          .join(',');
      final around = 'around:$corridorMeters,$coordinates';
      filters
        ..write('way["footway"="crossing"]($around);')
        ..write('node[~"^(kerb|kerb:height|curb|sloped_curb)\$"~"."]($around);');
    }
    return '[out:json][timeout:5];($filters);out body geom;';
  }

  /// Cordoli (nodi) e attraversamenti (vie) dalla risposta di Overpass.
  @visibleForTesting
  static (List<OsmKerb>, List<OsmCrossing>) parse(Map<String, dynamic> data) {
    final elements = data['elements'];
    if (elements is! List) return (const [], const []);
    final kerbs = <OsmKerb>[];
    final crossings = <OsmCrossing>[];
    final seen = <String>{};
    for (final element in elements.whereType<Map<String, dynamic>>()) {
      final type = element['type'];
      final id = element['id'];
      if (id is! num || !seen.add('$type/$id')) continue;
      final rawTags = element['tags'];
      final tags = rawTags is Map<String, dynamic>
          ? rawTags
          : const <String, dynamic>{};
      if (type == 'node') {
        final lat = element['lat'];
        final lon = element['lon'];
        if (lat is! num || lon is! num) continue;
        kerbs.add(
          OsmKerb(
            id: id.toInt(),
            position: LatLng(lat.toDouble(), lon.toDouble()),
            heightCm: kerbHeightCm(tags),
            measured: kerbHeightMeasured(tags),
          ),
        );
      } else if (type == 'way') {
        final nodes = element['nodes'];
        final geometry = element['geometry'];
        if (nodes is! List || geometry is! List) continue;
        final points = <LatLng>[
          for (final point in geometry)
            if (point is Map && point['lat'] is num && point['lon'] is num)
              LatLng(
                (point['lat'] as num).toDouble(),
                (point['lon'] as num).toDouble(),
              ),
        ];
        if (points.length < 2) continue;
        crossings.add(
          OsmCrossing(
            id: id.toInt(),
            nodeIds: [
              for (final node in nodes)
                if (node is num) node.toInt(),
            ],
            geometry: points,
          ),
        );
      }
    }
    return (kerbs, crossings);
  }

  void dispose() => _client.close();
}
