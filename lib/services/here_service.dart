import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../models/route_option.dart';
import 'account_token.dart';
import 'api_endpoints.dart';
import 'geo_utils.dart';
import 'geocoding_service.dart' show PlaceKind;
import 'traffic_service.dart' show kTrafficUrl;

/// Servizi HERE tramite il server API di FreeWay (`tools/traffic-worker/`),
/// lo stesso del traffico ([kTrafficUrl], con Render di riserva): la chiave
/// HERE resta nel server.
///
/// Solo per chi ha fatto l'accesso con un account: senza token
/// ([accountToken]) non parte nessuna richiesta. Il Worker ha tetti per
/// persona e al mese; quando li raggiunge, o se non risponde, qui si
/// restituisce un risultato vuoto e l'app usa i servizi di sempre.
class HereService {
  /// Con gli indirizzi predefiniti usa [ApiEndpoints.shared], lo stesso stato
  /// di TrafficService (VM giù, Render sveglio); [endpoints] lo sostituisce
  /// (test).
  HereService({
    String baseUrl = kTrafficUrl,
    String backupUrl = kApiBackupUrl,
    http.Client? client,
    TokenProvider token = accountToken,
    ApiEndpoints? endpoints,
  }) : _endpoints =
           endpoints ??
           ApiEndpoints.forUrls(baseUrl, backupUrl, probeClient: client),
       _client = client ?? http.Client(),
       _token = token;

  final ApiEndpoints _endpoints;
  final http.Client _client;
  final TokenProvider _token;

  bool get isEnabled => _endpoints.isEnabled;

  /// Nome del servizio da mostrare accanto ai dati, come chiede HERE.
  static const String provider = 'here';

  /// Distanza entro cui un cantiere o una chiusura è sul percorso.
  static const double incidentRadius = 25;

  /// Lato massimo dell'area dei cantieri, come accetta il Worker.
  static const double maxBboxDegrees = 0.2;

  Future<Object?> _get(
    String path,
    Map<String, String> query, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    if (!isEnabled) return null;
    final token = await _token();
    if (token == null) return null;
    try {
      final response = await _endpoints.get(
        _client,
        (base) => Uri.parse(base).replace(path: path, queryParameters: query),
        headers: {'Authorization': 'Bearer $token'},
        timeout: timeout,
      );
      if (response.statusCode != 200) return null;
      return jsonDecode(utf8.decode(response.bodyBytes));
    } catch (_) {
      return null;
    }
  }

  static String _point(LatLng p) =>
      '${p.latitude.toStringAsFixed(5)},${p.longitude.toStringAsFixed(5)}';

  // --- Percorso a piedi -----------------------------------------------------

  /// Percorsi a piedi di HERE tra le tappe ([waypoints]: partenza, tappe,
  /// arrivo), numerati da [firstIndex]. Vuoto se non disponibili.
  Future<List<RouteOption>> pedestrianRoutes(
    List<LatLng> waypoints, {
    int firstIndex = 0,
  }) async {
    if (waypoints.length < 2) return const [];
    final via = waypoints.sublist(1, waypoints.length - 1);
    if (via.length > 5) return const [];
    final data = await _get('/here/route', {
      'origin': _point(waypoints.first),
      'destination': _point(waypoints.last),
      if (via.isNotEmpty) 'via': via.map(_point).join('|'),
    });
    return parseRoutes(data, firstIndex: firstIndex);
  }

  /// La risposta del Worker (`/here/route`) in percorsi per l'app, con le
  /// scale come avviso e come tratti sul percorso.
  static List<RouteOption> parseRoutes(Object? data, {int firstIndex = 0}) {
    final raw = data is Map ? data['routes'] : null;
    if (raw is! List) return const [];
    final routes = <RouteOption>[];
    for (final item in raw.whereType<Map>()) {
      final points = <LatLng>[
        for (final p in (item['points'] as List? ?? const []).whereType<List>())
          if (p.length >= 2 && p[0] is num && p[1] is num)
            LatLng((p[0] as num).toDouble(), (p[1] as num).toDouble()),
      ];
      if (points.length < 2) continue;
      final along = _cumulative(points);
      double at(Object? index) {
        final i = index is num ? index.toInt() : 0;
        return along[i.clamp(0, points.length - 1).toInt()];
      }

      final spans = <TerrainSpan>[];
      var stairs = 0.0;
      for (final s in (item['stairs'] as List? ?? const []).whereType<List>()) {
        if (s.length < 2) continue;
        final from = at(s[0]);
        final to = at(s[1]);
        if (to <= from) continue;
        spans.add(TerrainSpan(TerrainKind.steps, from, to));
        stairs += to - from;
      }

      final steps = <RouteStep>[];
      final actions = (item['actions'] as List? ?? const []).whereType<Map>();
      for (final a in actions) {
        final (type, modifier) = maneuver(
          '${a['action'] ?? ''}',
          '${a['direction'] ?? ''}',
          '${a['severity'] ?? ''}',
        );
        final street = '${a['street'] ?? ''}';
        final offset = a['offset'];
        final index = (offset is num ? offset.toInt() : 0)
            .clamp(0, points.length - 1)
            .toInt();
        steps.add(
          RouteStep(
            instruction: '$type|$modifier|$street',
            location: points[index],
            maneuverType: type,
            modifier: modifier,
            streetName: street,
            distance: (a['length'] as num?)?.toDouble() ?? 0,
            duration: (a['duration'] as num?)?.toDouble() ?? 0,
          ),
        );
      }
      if (steps.isEmpty) {
        steps.add(
          RouteStep(
            instruction: 'depart||',
            location: points.first,
            maneuverType: 'depart',
            modifier: '',
          ),
        );
      }

      final distance = (item['length'] as num?)?.toDouble() ?? along.last;
      final route = RouteOption(
        points: points,
        distance: distance > 0 ? distance : along.last,
        duration: (item['duration'] as num?)?.toDouble() ?? 0,
        steps: steps,
        index: firstIndex + routes.length,
      );
      route
        ..provider = provider
        ..terrainSpans = spans
        ..warnings = [
          if (stairs > 0) RouteWarning(RouteWarningKind.steps, stairs),
        ];
      routes.add(route);
    }
    return routes;
  }

  /// Manovra nel formato dell'app (come OSRM): tipo e direzione.
  static (String, String) maneuver(
    String action,
    String direction,
    String severity,
  ) {
    String side() {
      if (direction != 'left' && direction != 'right') return 'straight';
      return switch (severity) {
        'light' => 'slight $direction',
        'heavy' => 'sharp $direction',
        _ => direction,
      };
    }

    return switch (action) {
      'depart' => ('depart', ''),
      'arrive' => ('arrive', ''),
      'turn' => ('turn', side()),
      'roundaboutEnter' || 'roundaboutPass' || 'roundaboutExit' => (
        'roundabout',
        '',
      ),
      'uTurn' => ('turn', 'uturn'),
      _ => ('continue', 'straight'),
    };
  }

  static List<double> _cumulative(List<LatLng> points) {
    final out = <double>[0];
    for (var i = 1; i < points.length; i++) {
      out.add(out.last + haversineDistance(points[i - 1], points[i]));
    }
    return out;
  }

  // --- Cantieri e chiusure --------------------------------------------------

  /// Aggiunge ai primi tre [routes] l'avviso «Cantieri e chiusure» con i
  /// dati HERE di adesso. Se HERE non risponde i percorsi restano come sono.
  Future<void> annotateIncidents(List<RouteOption> routes) async {
    final checked = routes.take(3).toList();
    final bbox = bboxOf([for (final r in checked) ...r.points]);
    if (bbox == null) return;
    final data = await _get('/here/incidents', {
      'bbox': bbox.map((v) => v.toStringAsFixed(4)).join(','),
    });
    final incidents = parseIncidents(data);
    for (final route in checked) {
      final warning = incidentWarning(route.points, incidents);
      route.warnings = [
        ...route.warnings.where((w) => w.kind != RouteWarningKind.roadIncident),
        ?warning,
      ];
    }
  }

  /// Ovest, sud, est, nord intorno ai [points] con un margine di circa
  /// 200 m; `null` se l'area è più grande di quella accettata dal Worker.
  static List<double>? bboxOf(List<LatLng> points) {
    if (points.isEmpty) return null;
    var w = points.first.longitude, e = w;
    var s = points.first.latitude, n = s;
    for (final p in points) {
      if (p.longitude < w) w = p.longitude;
      if (p.longitude > e) e = p.longitude;
      if (p.latitude < s) s = p.latitude;
      if (p.latitude > n) n = p.latitude;
    }
    const margin = 0.002;
    w -= margin;
    e += margin;
    s -= margin;
    n += margin;
    // Il Worker allarga ai centesimi di grado: si resta sotto il suo limite.
    if (e - w > maxBboxDegrees - 0.02 || n - s > maxBboxDegrees - 0.02) {
      return null;
    }
    return [w, s, e, n];
  }

  static List<RoadIncident> parseIncidents(Object? data) {
    final raw = data is Map ? data['incidents'] : null;
    if (raw is! List) return const [];
    return [
      for (final item in raw.whereType<Map>())
        ?RoadIncident.fromJson(item),
    ];
  }

  /// L'avviso per un percorso: quanti cantieri e chiusure ci passano (entro
  /// [incidentRadius]) e dove; `null` se nessuno.
  static RouteWarning? incidentWarning(
    List<LatLng> route,
    List<RoadIncident> incidents,
  ) {
    final positions = <double>[];
    var closures = 0;
    for (final incident in incidents) {
      double? best;
      for (final p in incident.points) {
        final along = alongOnPolyline(route, p, maxDistance: incidentRadius);
        if (along != null && (best == null || along < best)) best = along;
      }
      if (best == null) continue;
      positions.add(best);
      if (incident.closed) closures++;
    }
    if (positions.isEmpty) return null;
    positions.sort();
    return RouteWarning(
      RouteWarningKind.roadIncident,
      0,
      count: positions.length,
      positions: positions,
      detail: closures == 0
          ? ''
          : (closures == 1 ? '1 chiusura' : '$closures chiusure'),
    );
  }

  // --- Mezzi pubblici -------------------------------------------------------

  /// Viaggi con mezzi e stazioni accessibili in sedia a rotelle, nello
  /// stesso formato di Transitous (`TransitService.parse`); `null` se HERE
  /// non è disponibile.
  Future<Object?> transitPlan(LatLng from, LatLng to) => _get(
    '/here/transit',
    {'origin': _point(from), 'destination': _point(to)},
    timeout: const Duration(seconds: 15),
  );

  // --- Ricerca --------------------------------------------------------------

  /// Luoghi trovati da HERE per [query] vicino a [near], nello stesso formato
  /// dei risultati di Photon.
  Future<List<Map<String, dynamic>>> search(String query, LatLng near) async {
    final data = await _get('/here/search', {
      'q': query.trim(),
      'at': _point(near),
    }, timeout: const Duration(seconds: 5));
    return parsePlaces(data);
  }

  static List<Map<String, dynamic>> parsePlaces(Object? data) {
    final raw = data is Map ? data['places'] : null;
    if (raw is! List) return const [];
    final out = <Map<String, dynamic>>[];
    for (final p in raw.whereType<Map>()) {
      final name = p['name'];
      final lat = p['lat'];
      final lon = p['lon'];
      if (name is! String || name.isEmpty || lat is! num || lon is! num) {
        continue;
      }
      final street = p['street'] is String ? p['street'] as String : null;
      final city = p['city'] is String ? p['city'] as String : null;
      out.add({
        'name': name,
        'display_name': name,
        'lat': lat.toDouble(),
        'lon': lon.toDouble(),
        'kind': placeKindOf('${p['type'] ?? ''}').name,
        'source': provider,
        'address': {
          if (street != null && street != name) 'street': street,
          'city': city == name ? null : city,
          'state': p['state'],
        },
      });
    }
    return out;
  }

  /// Il tipo di luogo dell'app dal `resultType` di HERE.
  static PlaceKind placeKindOf(String resultType) => switch (resultType) {
    'houseNumber' || 'addressBlock' => PlaceKind.address,
    'street' || 'intersection' => PlaceKind.street,
    'locality' || 'administrativeArea' || 'postalCodePoint' => PlaceKind.city,
    _ => PlaceKind.poi,
  };

  void dispose() => _client.close();
}

/// Un cantiere, una chiusura o un altro evento stradale di HERE.
class RoadIncident {
  const RoadIncident({
    required this.id,
    required this.kind,
    required this.closed,
    required this.points,
    this.description = '',
  });

  final String id;

  /// 'cantiere', 'chiusura', 'incidente', 'coda', 'evento', 'pericolo',
  /// 'meteo' o 'altro'.
  final String kind;
  final bool closed;
  final List<LatLng> points;
  final String description;

  static RoadIncident? fromJson(Map<dynamic, dynamic> json) {
    final points = <LatLng>[
      for (final p in (json['points'] as List? ?? const []).whereType<List>())
        if (p.length >= 2 && p[0] is num && p[1] is num)
          LatLng((p[0] as num).toDouble(), (p[1] as num).toDouble()),
    ];
    if (points.isEmpty) return null;
    return RoadIncident(
      id: '${json['id'] ?? ''}',
      kind: '${json['kind'] ?? 'altro'}',
      closed: json['closed'] == true,
      points: points,
      description: '${json['description'] ?? ''}',
    );
  }
}
