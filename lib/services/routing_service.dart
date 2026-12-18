import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../models/disabled_parking.dart';
import '../models/obstacle.dart';
import '../models/route_option.dart';
import '../models/route_preferences.dart';
import '../models/travel_mode.dart';
import 'arrival_side.dart';
import 'geo_utils.dart';
import 'kerb_service.dart';
import 'obstacle_avoidance.dart';
import 'route_cost.dart';
import 'route_issue.dart';
import 'route_warnings.dart';
import 'traffic_service.dart';
import 'valhalla_attributes.dart';

const String kUserAgent = 'FreeWayApp/2.0 (freeway-accessibility-app)';

/// Chiave di OpenRouteService, passata in fase di build con
/// `--dart-define=ORS_API_KEY=...`. Se manca si usa solo OSRM.
const String kOrsApiKey = String.fromEnvironment('ORS_API_KEY');

/// Server pubblico di Valhalla gestito da FOSSGIS (gratuito, senza chiave,
/// al massimo una richiesta al secondo).
const String kValhallaHost = 'valhalla1.openstreetmap.de';

/// Server OSRM di FOSSGIS con il profilo pedonale. Il server dimostrativo
/// `router.project-osrm.org` ha solo il profilo auto: lì `foot` nell'indirizzo
/// viene ignorato e il percorso seguirebbe i sensi unici delle auto.
const String kOsrmFootBase = 'https://routing.openstreetmap.de/routed-foot';

/// Server OSRM per il tratto in auto.
const String kOsrmCarBase = 'https://router.project-osrm.org';

/// Calcola percorsi pedonali tenendo conto degli ostacoli segnalati.
///
/// In sedia a rotelle prova, nell'ordine:
/// 1. OpenRouteService con il profilo `wheelchair` (evita gradini, pendenze
///    e fondi sconnessi e dà i dati sul terreno), se c'è la chiave;
/// 2. Valhalla con il costo pedonale di tipo `wheelchair` (evita i gradini;
///    le pendenze in pratica no), gratuito e senza chiave;
/// 3. il profilo pedonale di OSRM con una deviazione intorno al primo
///    ostacolo.
/// Solo gli ostacoli che l'utente non può superare ([blockingFor], con
/// [RoutePreferences.blockingTypes]) sono passati come zone da evitare; gli
/// altri si contano soltanto.
///
/// Con [TravelMode.walking] cerca invece il percorso a piedi più veloce
/// (profilo `foot-walking` di OpenRouteService o pedonale di OSRM) e si limita
/// a contare gli ostacoli lungo il tragitto.
///
/// Con [TravelMode.car] porta in auto fino a un parcheggio per disabili
/// vicino alla destinazione e da lì in sedia a rotelle ([getCarRoutes]).
/// Percorsi in più da un altro servizio (HERE, solo con un account), tra le
/// tappe [waypoints], numerati da [firstIndex]. Vuoto se non disponibili.
typedef ExtraRoutes =
    Future<List<RouteOption>> Function(
      List<LatLng> waypoints, {
      int firstIndex,
    });

class RoutingService {
  RoutingService({
    http.Client? client,
    String orsApiKey = kOrsApiKey,
    bool useValhalla = true,
    ExtraRoutes? extraRoutes,
    bool valhallaAttributes = true,
    Future<void> Function(Duration)? sleep,
    DateTime Function()? now,
  }) : _client = client ?? http.Client(),
       _orsApiKey = orsApiKey,
       _useValhalla = useValhalla,
       _extraRoutes = extraRoutes,
       _valhallaAttributes = valhallaAttributes,
       _sleep = sleep ?? ((d) => Future<void>.delayed(d)),
       _now = now ?? DateTime.now;

  final http.Client _client;
  final String _orsApiKey;
  final bool _useValhalla;
  final ExtraRoutes? _extraRoutes;
  final bool _valhallaAttributes;
  final Future<void> Function(Duration) _sleep;
  final DateTime Function() _now;

  /// Raggio (in metri) entro cui un ostacolo è considerato sul percorso.
  static const double obstacleRadius = 30;

  /// Metà del lato (in metri) dell'area da evitare intorno a un ostacolo.
  static const double avoidHalfSide = 15;

  /// Massimo numero di ostacoli passati a OpenRouteService per richiesta.
  static const int maxAvoidedObstacles = 100;

  /// Valhalla accetta zone da evitare per un perimetro totale limitato
  /// (10 km sul server pubblico): 60 quadrati da 120 m stanno ben sotto.
  static const int maxValhallaAvoided = 60;

  bool get usesWheelchairProfile => _orsApiKey.isNotEmpty;

  Future<List<RouteOption>> getRoutes(
    LatLng start,
    LatLng end,
    List<Obstacle> obstacles, {
    TravelMode mode = TravelMode.wheelchair,
    List<LatLng> via = const [],
    RoutePreferences preferences = RoutePreferences.defaults,
  }) async {
    // Oltre il limite di OpenRouteService il percorso non si calcola e non si
    // chiede a nessun servizio.
    final limitKm = orsLimitKm(mode);
    if (crowFlyMeters([start, ...via, end]) > limitKm * 1000) {
      throw RouteIssueException(
        RouteIssue(RouteIssueKind.tooFar, limitKm: limitKm),
      );
    }
    final walking = mode == TravelMode.walking;
    final routes = await _getRoutes(start, end, obstacles,
        walking: walking, via: via, preferences: preferences);
    // Velocità personale: i tempi del servizio sono quelli di un passo medio.
    final paced = [for (final r in routes) r.withPace(preferences.pace.factor)];
    // In sedia a rotelle si ordina per costo dopo la velocità, che cambia il
    // tempo e quindi il costo. A piedi l'ordine (per durata) è già fatto.
    if (!walking) {
      sortByCost(paced);
      labelWheelchairRoutes(paced);
    }
    return paced;
  }

  Future<List<RouteOption>> _getRoutes(
    LatLng start,
    LatLng end,
    List<Obstacle> obstacles, {
    required bool walking,
    required List<LatLng> via,
    required RoutePreferences preferences,
  }) async {
    // Un ostacolo che più persone dicono superabile in sedia a rotelle non
    // si evita né si conta.
    if (!walking) {
      obstacles = obstacles.where((o) => !o.isWheelchairPassable).toList();
    }
    // Solo gli ostacoli che l'utente non può superare spostano il percorso:
    // gli altri (una buca, la segnaletica) restano nel conteggio.
    final blockingTypes = preferences.blockingTypes;
    // Un gruppo di segnalazioni (vedi `obstacle_groups.dart`) conta una
    // volta, ma si evitano i punti di tutte le sue segnalazioni.
    final blocking = walking
        ? const <Obstacle>[]
        : [
            for (final o in blockingFor(obstacles, blockingTypes))
              ...o.documents,
          ];
    // Tappe intermedie scelte dall'utente, come "Add stop" di Google Maps.
    final waypoints = [start, ...via, end];
    var candidates = <RouteOption>[];
    // Il primo motivo di OpenRouteService per cui non c'è un percorso (quello
    // della richiesta più completa): serve se nessun servizio ne trova uno.
    RouteIssue? issue;
    void note(RouteIssue found) => issue ??= found;
    // A piedi, con passeggino, deambulatore o bastone: niente scale.
    final avoidStepsOnFoot = walking && preferences.avoidStepsOnFoot;
    if (usesWheelchairProfile) {
      try {
        if (walking) {
          candidates = await _fetchOrsRoutes(
            waypoints,
            alternatives: true,
            profile: 'foot-walking',
            avoidFeatures: avoidStepsOnFoot ? const ['steps'] : const [],
            onIssue: note,
          );
          // Nessun percorso senza scale: meglio uno con, detto chiaramente.
          if (candidates.isEmpty && avoidStepsOnFoot) {
            candidates = await _fetchOrsRoutes(
              waypoints,
              alternatives: true,
              profile: 'foot-walking',
              onIssue: note,
            );
            for (final route in candidates) {
              route.ignoresPreferences = true;
            }
          }
        } else {
          // I limiti si mandano sempre: i predefiniti dell'app non sono
          // quelli di OpenRouteService. Si evitano solo gli ostacoli che
          // bloccano ([blocking]).
          final limits = preferences.slopeLimits;
          candidates = await _orsCandidates(
            waypoints,
            blocking,
            preferences.orsRestrictions,
            limits,
            note,
          );
          // Nessun percorso rispetta tutte le opzioni (ORS ha risposto
          // «nessun percorso»): meglio un percorso senza limiti, detto
          // chiaramente, che nessun percorso.
          if (candidates.isEmpty) {
            candidates =
                await _orsCandidates(waypoints, blocking, null, limits, note);
            for (final route in candidates) {
              route.ignoresPreferences = true;
            }
          }
        }
      } catch (_) {
        candidates = [];
      }
    }
    if (candidates.isEmpty && !walking && _useValhalla) {
      try {
        candidates = await _fetchValhallaRoutes(
          waypoints,
          blocking,
          // Il più basso tra salita e discesa. Per i pedoni Valhalla in
          // pratica non lo usa: le pendenze restano da verificare.
          maxGrade: preferences.strictestIncline.percent,
        );
      } catch (_) {
        candidates = [];
      }
    }
    // Fondi sconnessi e lavori dei percorsi Valhalla (passo B della voce 2).
    if (candidates.isNotEmpty &&
        !walking &&
        candidates.first.provider == 'valhalla' &&
        _valhallaAttributes) {
      await _annotateValhalla(candidates);
    }
    if (candidates.isEmpty) {
      try {
        candidates = walking || via.isNotEmpty
            ? await _fetchRoutes(waypoints, alternatives: 3)
            : await _osrmCandidates(start, end, blocking);
      } catch (_) {
        // Senza OSRM resta, se c'è, il percorso HERE qui sotto.
        if (_extraRoutes == null) rethrow;
        candidates = [];
      }
      // OSRM non sa evitare le scale.
      if (avoidStepsOnFoot) {
        for (final route in candidates) {
          route.ignoresPreferences = true;
        }
      }
    }
    // Un percorso in più da HERE (solo con un account): a piedi, con le scale
    // segnalate. In sedia a rotelle resta «da verificare» ([dataLevelFor]).
    final extraRoutes = _extraRoutes;
    if (extraRoutes != null) {
      try {
        final extra = await extraRoutes(
          waypoints,
          firstIndex: candidates.length,
        ).timeout(const Duration(seconds: 10));
        for (final route in extra) {
          final hasSteps = route.warnings.any(
            (w) => w.kind == RouteWarningKind.steps,
          );
          if (avoidStepsOnFoot && hasSteps) route.ignoresPreferences = true;
        }
        candidates = [...candidates, ...extra];
      } catch (_) {
        // HERE è facoltativo.
      }
    }
    if (candidates.isEmpty) {
      throw RouteIssueException(
        issue ?? const RouteIssue(RouteIssueKind.noRoute),
      );
    }

    for (final route in candidates) {
      // A piedi blocca chi ha gravità «blocca»; in sedia a rotelle chi è
      // in «Ostacoli che non posso superare» (o così per voti e risposta).
      final hits = [
        for (final hit in obstaclesAlong(route.points, obstacles))
          ObstacleOnRoute(
            hit.obstacle,
            hit.along,
            hit.offset,
            blocks: walking
                ? hit.obstacle.impact == ObstacleImpact.blocks
                : blocksFor(hit.obstacle, blockingTypes),
          ),
      ];
      route
        ..obstaclesOnRoute = hits
        ..obstacleCount = hits.length
        // A piedi non si evita niente e ogni ostacolo conta come prima.
        ..blockingCount = walking
            ? hits.length
            : hits.where((h) => h.blocks).length;
      // A piedi il livello dei dati resta non classificato.
      if (!walking) route.dataLevel = dataLevelFor(route);
      // "La destinazione è sulla sinistra/destra", come in Google Maps.
      applyArrivalSide(route, end);
    }

    // Rimuove i percorsi praticamente identici.
    final unique = <RouteOption>[];
    for (final route in candidates) {
      final duplicate = unique.any(
        (other) =>
            (other.distance - route.distance).abs() < 15 &&
            haversineDistance(other.points.first, route.points.first) < 10,
      );
      if (!duplicate) unique.add(route);
    }

    if (walking) {
      unique.sort((a, b) => a.duration.compareTo(b.duration));
      for (var i = 0; i < unique.length; i++) {
        unique[i].isRecommended = i == 0;
        unique[i].label = i == 0 ? 'Più veloce' : 'Alternativa ${i + 1}';
      }
      return unique;
    }

    // In sedia a rotelle l'ordine e le etichette arrivano in getRoutes, con
    // il costo unico calcolato dopo la velocità personale.
    return unique;
  }

  /// Etichette e «Consigliato» dei percorsi in sedia a rotelle, già in
  /// ordine di costo ([sortByCost]). Dal secondo: «Evita ostacoli» se ha
  /// meno ostacoli che bloccano del primo, poi «Più corto», poi
  /// «Alternativa N».
  static void labelWheelchairRoutes(List<RouteOption> routes) {
    if (routes.isEmpty) return;
    final shortest = routes.map((r) => r.distance).reduce(math.min);
    for (var i = 0; i < routes.length; i++) {
      final route = routes[i];
      // Un percorso senza dati verificati non è mai «Consigliato».
      final unverified = route.dataLevel == RouteDataLevel.unverified;
      route.isRecommended = false;
      if (i == 0 && route.exceedsLimits && !unverified) {
        // Il primo supera i limiti (con le fasce del costo vuol dire che li
        // superano tutti): si mostra comunque, senza consigliarlo.
        route.label = 'Oltre i limiti';
      } else if (i == 0 &&
          route.blockingCount == 0 &&
          routes.any((r) => r.blockingCount > 0)) {
        route.isRecommended = !unverified;
        route.label = 'Evita ostacoli';
      } else if (i == 0) {
        route.isRecommended = !unverified;
        route.label = unverified ? 'Da verificare' : 'Consigliato';
      } else if (route.blockingCount < routes.first.blockingCount) {
        // Costa di più del primo ma ha meno ostacoli che non si superano.
        route.label = 'Evita ostacoli';
      } else if (route.distance <= shortest + 10) {
        route.label = 'Più corto';
      } else {
        route.label = 'Alternativa ${i + 1}';
      }
    }
  }

  /// Gli stessi percorsi con un'altra velocità personale ([ratio] tra la
  /// nuova e la vecchia, vedi [RouteOption.withPace]) e l'indice del
  /// percorso che era scelto ([selected]) nel nuovo ordine.
  ///
  /// Il tempo cambia e le penalità no, quindi in sedia a rotelle (e in auto
  /// con il parcheggio) l'ordine e le etichette si rifanno come in un nuovo
  /// calcolo: costo senza traffico né cordoli, poi [rankByTraffic] (solo in
  /// sedia a rotelle, come in `_calculateRoute`), poi i cordoli che non
  /// riordinano ([KerbService.relabel]). Così un cordolo arrivato dopo non
  /// fa scendere il percorso e «Meno traffico» resta dov'era. A piedi e con
  /// i mezzi l'ordine resta com'è.
  static (List<RouteOption>, int) withPaceRanked(
    List<RouteOption> routes,
    double ratio, {
    required TravelMode mode,
    int selected = 0,
  }) {
    final paced = [for (final r in routes) r.withPace(ratio)];
    if (paced.isEmpty) return (paced, 0);
    final chosen = paced[selected.clamp(0, paced.length - 1)];
    final wheelchair = mode == TravelMode.wheelchair;
    final carWithParking =
        mode == TravelMode.car && paced.every((r) => r.parking != null);
    if (!wheelchair && !carWithParking) {
      // A piedi, con i mezzi e in auto senza parcheggi («In auto»,
      // «Alternativa») non c'è un costo da confrontare.
      return (paced, paced.indexOf(chosen));
    }
    // Le liste degli avvisi si sostituiscono per il tempo del calcolo e poi
    // tornano quelle di prima (le stesse liste: la cache del costo segue).
    final original = Map<RouteOption, List<RouteWarning>>.identity();
    for (final route in paced) {
      original[route] = route.warnings;
    }
    List<RouteWarning> without(RouteOption route, Set<RouteWarningKind> kinds) =>
        [
          for (final w in original[route]!)
            if (!kinds.contains(w.kind)) w,
        ];
    const traffic = RouteWarningKind.busyRoad;
    const kerb = RouteWarningKind.highKerb;

    for (final route in paced) {
      route.warnings = without(route, const {traffic, kerb});
    }
    sortByCost(paced);
    if (wheelchair) {
      labelWheelchairRoutes(paced);
      for (final route in paced) {
        route.warnings = without(route, const {kerb});
      }
      rankByTraffic(paced, walking: false);
    } else {
      labelCarRoutes(paced);
    }
    final exceededBefore = [for (final route in paced) route.exceedsLimits];
    for (final route in paced) {
      route.warnings = original[route]!;
    }
    KerbService.relabel(paced, exceededBefore);
    return (paced, paced.indexOf(chosen));
  }

  /// Etichette e «Consigliato» dei percorsi in auto con il parcheggio, già
  /// in ordine.
  static void labelCarRoutes(List<RouteOption> routes) {
    for (var i = 0; i < routes.length; i++) {
      final unverified = routes[i].dataLevel == RouteDataLevel.unverified;
      final overLimits = routes[i].exceedsLimits;
      routes[i]
        ..isRecommended = i == 0 && !unverified && !overLimits
        ..label = i == 0
            ? (unverified
                  ? 'Da verificare'
                  : (overLimits ? 'Oltre i limiti' : 'Consigliato'))
            : 'Altro parcheggio';
    }
  }

  /// Quanto sono affidabili i dati di accessibilità di un percorso in sedia
  /// a rotelle: completi con OpenRouteService e i dati sul terreno,
  /// parziali con Valhalla (o ORS senza dati sul terreno), non verificati
  /// con OSRM, che calcola un normale percorso a piedi.
  @visibleForTesting
  static RouteDataLevel dataLevelFor(RouteOption route) =>
      switch (route.provider) {
        'openrouteservice' => route.hasTerrainData
            ? RouteDataLevel.complete
            : RouteDataLevel.partial,
        'valhalla' => RouteDataLevel.partial,
        _ => RouteDataLevel.unverified,
      };

  /// Percorsi pedonali OSRM, più una deviazione intorno al primo ostacolo
  /// che blocca ([blocking]).
  Future<List<RouteOption>> _osrmCandidates(
    LatLng start,
    LatLng end,
    List<Obstacle> blocking,
  ) async {
    final routes = await _fetchRoutes([start, end], alternatives: 3);
    if (routes.isEmpty) return [];

    final candidates = List<RouteOption>.of(routes);
    final best = candidates.first;
    final obstacle = _firstObstacleOnRoute(best.points, blocking);
    if (obstacle != null) {
      final detour =
          await _findDetour(start, end, obstacle, best.points, blocking);
      if (detour != null) candidates.add(detour);
    }
    return candidates;
  }

  // --- OpenRouteService -----------------------------------------------------

  /// Due richieste in parallelo: una con le alternative e una che evita le
  /// aree degli ostacoli che bloccano (le alternative non sempre le
  /// rispettano); senza ostacoli da evitare basta la prima. Le scale si
  /// evitano sempre, anche senza [restrictions].
  Future<List<RouteOption>> _orsCandidates(
    List<LatLng> waypoints,
    List<Obstacle> blocking,
    Map<String, Object>? restrictions,
    SlopeLimits limits,
    void Function(RouteIssue)? onIssue,
  ) async {
    final avoid =
        selectAvoided(waypoints, blocking, limit: maxAvoidedObstacles);
    final requests = <Future<List<RouteOption>>>[
      _fetchOrsRoutes(
        waypoints,
        alternatives: true,
        restrictions: restrictions,
        avoidFeatures: const ['steps'],
        limits: limits,
        onIssue: onIssue,
      ),
      if (avoid.isNotEmpty)
        _fetchOrsRoutes(
          waypoints,
          avoid: avoid,
          restrictions: restrictions,
          avoidFeatures: const ['steps'],
          limits: limits,
          onIssue: onIssue,
        ),
    ];
    final results = await Future.wait(
      requests.map(
        (r) => r.then<List<RouteOption>?>(
          (routes) => routes,
          onError: (Object _) => null,
        ),
      ),
    );
    // Nessuna risposta utile (quota, errore del server, rete): si passa a
    // Valhalla senza ripiegare su OpenRouteService.
    if (results.every((routes) => routes == null)) {
      throw const OrsUnavailableException();
    }
    return [for (final routes in results) ...?routes];
  }

  /// [limits]: pendenze massime nel verso di marcia per gli avvisi; `null`
  /// a piedi.
  Future<List<RouteOption>> _fetchOrsRoutes(
    List<LatLng> waypoints, {
    bool alternatives = false,
    List<Obstacle> avoid = const [],
    String profile = 'wheelchair',
    Map<String, Object>? restrictions,
    List<String> avoidFeatures = const [],
    SlopeLimits? limits,
    void Function(RouteIssue)? onIssue,
  }) async {
    final body = orsRequestBody(
      waypoints,
      alternatives: alternatives,
      avoid: avoid,
      restrictions: restrictions,
      avoidFeatures: avoidFeatures,
    );
    final response = await _client.post(
      Uri.parse(
        'https://api.openrouteservice.org/v2/directions/$profile/geojson',
      ),
      headers: {
        'Authorization': _orsApiKey,
        'Content-Type': 'application/json',
        'Accept': 'application/geo+json, application/json',
      },
      body: jsonEncode(body),
    );
    if (response.statusCode != 200) {
      // «Nessun percorso» è una risposta: con altri limiti può esserci.
      // Quota, errori del server e richieste rifiutate no.
      final text = utf8.decode(response.bodyBytes, allowMalformed: true);
      final found = orsIssue(
        response.statusCode,
        text,
        waypointCount: waypoints.length,
      );
      if (found != null) onIssue?.call(found);
      if (isOrsNoRoute(response.statusCode, text)) return [];
      throw OrsUnavailableException(response.statusCode);
    }
    return parseOrsRoutes(
      jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
      limits: limits,
    );
  }

  /// `true` se OpenRouteService ha risposto che non c'è un percorso (404,
  /// codici 2009 «Route could not be found» e 2010 «Point not found»).
  @visibleForTesting
  static bool isOrsNoRoute(int statusCode, String body) {
    if (statusCode == 404) return true;
    try {
      final data = jsonDecode(body);
      final error = data is Map ? data['error'] : null;
      final code = error is Map ? error['code'] : null;
      return code == 2009 || code == 2010;
    } catch (_) {
      return false;
    }
  }

  /// Corpo della richiesta a OpenRouteService. `options` c'è solo se serve:
  /// zone da evitare (ostacoli), tipi di via da evitare ([avoidFeatures],
  /// per esempio `steps`) o limiti del profilo carrozzina ([restrictions]).
  @visibleForTesting
  static Map<String, dynamic> orsRequestBody(
    List<LatLng> waypoints, {
    bool alternatives = false,
    List<Obstacle> avoid = const [],
    Map<String, Object>? restrictions,
    List<String> avoidFeatures = const [],
  }) {
    return {
      'coordinates': [
        for (final p in waypoints) [p.longitude, p.latitude],
      ],
      'instructions': true,
      'units': 'm',
      'extra_info': kOrsExtraInfo,
      // OpenRouteService dà alternative solo tra due punti.
      if (alternatives && waypoints.length == 2)
        'alternative_routes': {
          'target_count': 3,
          'share_factor': 0.6,
          'weight_factor': 1.6,
        },
      if (avoid.isNotEmpty || avoidFeatures.isNotEmpty || restrictions != null)
        'options': {
          if (avoidFeatures.isNotEmpty) 'avoid_features': avoidFeatures,
          if (avoid.isNotEmpty) 'avoid_polygons': avoidPolygons(avoid),
          // Pendenze, cordoli, larghezza e fondo scelti in "Opzioni del
          // percorso".
          if (restrictions != null)
            'profile_params': {'restrictions': restrictions},
        },
    };
  }

  /// Ostacoli nel rettangolo tra partenza e arrivo, allargato di circa 1 km.
  /// Quali tenere, se sono troppi, lo decide [selectAvoided].
  @visibleForTesting
  static List<Obstacle> obstaclesNear(
    LatLng start,
    LatLng end,
    List<Obstacle> obstacles,
  ) {
    const margin = 0.01;
    final minLat = math.min(start.latitude, end.latitude) - margin;
    final maxLat = math.max(start.latitude, end.latitude) + margin;
    final minLng = math.min(start.longitude, end.longitude) - margin;
    final maxLng = math.max(start.longitude, end.longitude) + margin;
    return obstacles.where((o) {
      final p = o.position;
      return p.latitude >= minLat &&
          p.latitude <= maxLat &&
          p.longitude >= minLng &&
          p.longitude <= maxLng;
    }).toList();
  }

  /// Gli ostacoli che bloccano ([blocking]) da passare al servizio come zone
  /// da evitare, al massimo [limit]: quelli vicini al tragitto (in linea
  /// retta tra le tappe [waypoints]), prima i più gravi ([avoidRank]) e poi
  /// i più vicini alla linea retta.
  ///
  /// Con [skipWaypoints] toglie quelli sopra la partenza, una tappa o
  /// l'arrivo: un'area lì renderebbe il punto irraggiungibile (si contano
  /// soltanto).
  @visibleForTesting
  static List<Obstacle> selectAvoided(
    List<LatLng> waypoints,
    List<Obstacle> blocking, {
    required int limit,
    bool skipWaypoints = false,
  }) {
    if (blocking.isEmpty || limit <= 0) return const [];
    final ids = <String>{};
    final candidates = <Obstacle>[];
    for (var i = 1; i < waypoints.length; i++) {
      for (final o in obstaclesNear(waypoints[i - 1], waypoints[i], blocking)) {
        if (skipWaypoints &&
            waypoints.any(
              (p) => haversineDistance(p, o.position) < avoidHalfSide * 2,
            )) {
          continue;
        }
        if (ids.add(o.id)) candidates.add(o);
      }
    }
    final line = PolylineMeasure(waypoints);
    final distance = <String, double>{
      for (final o in candidates)
        o.id: line.nearest(o.position)?.offset ?? double.infinity,
    };
    candidates.sort((a, b) {
      final byRank = avoidRank(a).compareTo(avoidRank(b));
      if (byRank != 0) return byRank;
      final byDistance = distance[a.id]!.compareTo(distance[b.id]!);
      if (byDistance != 0) return byDistance;
      return a.id.compareTo(b.id);
    });
    return candidates.take(limit).toList();
  }

  /// Un quadrato di lato `2 * avoidHalfSide` metri intorno a ogni ostacolo,
  /// nel formato GeoJSON `MultiPolygon` richiesto da OpenRouteService.
  @visibleForTesting
  static Map<String, dynamic> avoidPolygons(List<Obstacle> obstacles) {
    return {
      'type': 'MultiPolygon',
      'coordinates': [
        for (final obstacle in obstacles) [_square(obstacle.position)],
      ],
    };
  }

  static List<List<double>> _square(LatLng center) {
    final dLat = avoidHalfSide / 111320;
    final dLng =
        avoidHalfSide / (111320 * math.cos(center.latitude * math.pi / 180));
    final south = center.latitude - dLat;
    final north = center.latitude + dLat;
    final west = center.longitude - dLng;
    final east = center.longitude + dLng;
    return [
      [west, south],
      [east, south],
      [east, north],
      [west, north],
      [west, south],
    ];
  }

  /// Converte la risposta GeoJSON di OpenRouteService in [RouteOption],
  /// con le manovre nello stesso formato di OSRM. Con [limits] le pendenze
  /// si confrontano con i limiti della persona nel verso di marcia.
  @visibleForTesting
  static List<RouteOption> parseOrsRoutes(
    Map<String, dynamic> data, {
    SlopeLimits? limits,
  }) {
    final features = data['features'] as List? ?? const [];
    final result = <RouteOption>[];
    for (var i = 0; i < features.length; i++) {
      final feature = features[i] as Map<String, dynamic>;
      final geometry = feature['geometry'] as Map<String, dynamic>;
      final points = (geometry['coordinates'] as List)
          .map<LatLng>((c) => LatLng(
                ((c as List)[1] as num).toDouble(),
                (c[0] as num).toDouble(),
              ))
          .toList();
      if (points.length < 2) continue;

      final properties = feature['properties'] as Map<String, dynamic>;
      final summary =
          properties['summary'] as Map<String, dynamic>? ?? const {};
      final legs = <List<RouteStep>>[];
      for (final segment in properties['segments'] as List? ?? const []) {
        final steps = <RouteStep>[];
        legs.add(steps);
        final rawSteps = (segment as Map)['steps'] as List? ?? const [];
        for (final rawStep in rawSteps) {
          final step = rawStep as Map<String, dynamic>;
          final (type, modifier) =
              _orsManeuver((step['type'] as num?)?.toInt());
          var name = (step['name'] as String?) ?? '';
          if (name == '-') name = '';
          final wayPoints = step['way_points'] as List? ?? const [0];
          final index =
              (wayPoints.first as num).toInt().clamp(0, points.length - 1);
          steps.add(RouteStep(
            instruction: '$type|$modifier|$name',
            location: points[index],
            maneuverType: type,
            modifier: modifier,
            streetName: name,
            distance: (step['distance'] as num?)?.toDouble() ?? 0,
            duration: (step['duration'] as num?)?.toDouble() ?? 0,
          ));
        }
      }
      final steps = joinLegs(legs, keepStops: true);

      final route = RouteOption(
        points: points,
        distance: (summary['distance'] as num?)?.toDouble() ?? 0,
        duration: (summary['duration'] as num?)?.toDouble() ?? 0,
        steps: steps,
        index: i,
      );
      route.provider = 'openrouteservice';
      final extras = properties['extras'];
      if (extras is Map<String, dynamic>) {
        route
          ..warnings = parseRouteWarnings(extras, points, limits: limits)
          ..terrainSpans = parseTerrainSpans(extras, points, limits: limits)
          ..hasTerrainData = true;
      }
      result.add(route);
    }
    return result;
  }

  /// Tipi di manovra di OpenRouteService tradotti in tipo e modificatore OSRM.
  static (String, String) _orsManeuver(int? type) {
    switch (type) {
      case 0:
        return ('turn', 'left');
      case 1:
        return ('turn', 'right');
      case 2:
        return ('turn', 'sharp left');
      case 3:
        return ('turn', 'sharp right');
      case 4:
        return ('turn', 'slight left');
      case 5:
        return ('turn', 'slight right');
      case 7:
        return ('roundabout', '');
      case 8:
        return ('exit roundabout', '');
      case 9:
        return ('turn', 'uturn');
      case 10:
        return ('arrive', '');
      case 11:
        return ('depart', '');
      case 12:
        return ('fork', 'slight left');
      case 13:
        return ('fork', 'slight right');
      default:
        return ('continue', 'straight');
    }
  }

  // --- Valhalla -------------------------------------------------------------

  /// Un percorso il cui indirizzo del GET (già codificato) supera questi
  /// caratteri non si chiede a `trace_attributes`: sarebbe troppo lungo.
  static const int maxTraceUrlLength = 8000;

  static const Duration _traceTimeout = Duration(seconds: 6);

  /// Tempo massimo di tutte le richieste `trace_attributes` di un calcolo.
  static const Duration maxTraceTime = Duration(seconds: 8);

  /// Aggiunge ai percorsi di Valhalla gli avvisi su scale, fondo sconnesso e
  /// lavori, dagli attributi dei tratti (`trace_attributes`). Un percorso
  /// alla volta, con una pausa di un secondo prima di ogni richiesta (il
  /// server FOSSGIS accetta una richiesta al secondo). Se qualcosa va male
  /// il percorso resta com'è, con gli avvisi dalle manovre.
  Future<void> _annotateValhalla(List<RouteOption> routes) async {
    const pause = Duration(seconds: 1);
    final startedAt = _now();
    for (final route in routes) {
      // Tempo che resta dei maxTraceTime, tolta la pausa prima della richiesta.
      final left = maxTraceTime - _now().difference(startedAt) - pause;
      if (left < const Duration(seconds: 1)) continue;
      try {
        final uri = Uri.https(
          kValhallaHost,
          '/trace_attributes',
          {'json': jsonEncode(valhallaTraceRequest(route.points))},
        );
        if (uri.toString().length > maxTraceUrlLength) continue;
        await _sleep(pause);
        final response = await _client
            .get(uri)
            .timeout(left < _traceTimeout ? left : _traceTimeout);
        if (response.statusCode != 200) continue;
        final data =
            jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
        if (data['edges'] is! List || (data['edges'] as List).isEmpty) {
          continue;
        }
        final extras = valhallaExtras(data, route.points);
        final warnings = parseRouteWarnings(extras, route.points);
        final spans = parseTerrainSpans(extras, route.points);
        // Senza scale negli attributi restano quelle delle manovre.
        final hasSteps = warnings.any((w) => w.kind == RouteWarningKind.steps);
        final oldSteps = [
          for (final w in route.warnings)
            if (w.kind == RouteWarningKind.steps) w,
        ];
        final oldStairSpans = [
          for (final s in route.terrainSpans)
            if (s.kind == TerrainKind.steps) s,
        ];
        route
          ..warnings = [if (!hasSteps) ...oldSteps, ...warnings]
          ..terrainSpans = [
            if (!hasSteps) ...oldStairSpans,
            ...spans,
          ];
      } catch (_) {
        // Il percorso resta con gli avvisi dalle manovre.
      }
    }
  }

  /// Richiesta `/trace_attributes` di Valhalla: il tracciato del percorso
  /// (polilinea a precisione 6) con solo uso, fondo e lunghezza dei tratti.
  @visibleForTesting
  static Map<String, dynamic> valhallaTraceRequest(List<LatLng> points) {
    return {
      'encoded_polyline': encodePolyline(points, 6),
      'shape_match': 'edge_walk',
      'costing': 'pedestrian',
      'costing_options': {
        'pedestrian': {'type': 'wheelchair'},
      },
      'filters': {
        'attributes': ['edge.use', 'edge.surface', 'edge.length'],
        'action': 'include',
      },
    };
  }

  /// Percorsi in sedia a rotelle da Valhalla, con le alternative (solo tra
  /// due punti) e gli ostacoli come zone da evitare, in una sola richiesta.
  ///
  /// La richiesta è un GET semplice con il parametro `json`, come fa il sito
  /// openstreetmap.org: nel browser non serve il controllo preventivo CORS.
  Future<List<RouteOption>> _fetchValhallaRoutes(
    List<LatLng> waypoints,
    List<Obstacle> blocking, {
    int? maxGrade,
  }) async {
    final request = valhallaRequest(
      waypoints,
      selectAvoided(
        waypoints,
        blocking,
        limit: maxValhallaAvoided,
        skipWaypoints: true,
      ),
      maxGrade: maxGrade,
    );
    final response = await _client
        .get(
          Uri.https(kValhallaHost, '/route', {'json': jsonEncode(request)}),
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) return [];
    return parseValhallaRoutes(
      jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
    );
  }

  /// Corpo della richiesta `/route` di Valhalla per la sedia a rotelle.
  @visibleForTesting
  static Map<String, dynamic> valhallaRequest(
    List<LatLng> waypoints,
    List<Obstacle> avoid, {
    String type = 'wheelchair',
    int? maxGrade,
  }) {
    return {
      'locations': [
        for (var i = 0; i < waypoints.length; i++)
          {
            'lat': waypoints[i].latitude,
            'lon': waypoints[i].longitude,
            // Le tappe sono fermate vere ("Hai raggiunto la tappa").
            'type': 'break',
          },
      ],
      'costing': 'pedestrian',
      'costing_options': {
        'pedestrian': {
          'type': type,
          // Pendenza massima scelta nelle "Opzioni del percorso", in %.
          'max_grade': ?maxGrade,
        },
      },
      if (avoid.isNotEmpty)
        'exclude_polygons': [
          for (final obstacle in avoid) _square(obstacle.position),
        ],
      if (waypoints.length == 2) 'alternates': 2,
      'directions_options': {'units': 'kilometers', 'language': 'it-IT'},
    };
  }

  /// Converte la risposta di Valhalla (percorso principale e `alternates`)
  /// in [RouteOption], con le manovre nello stesso formato di OSRM.
  @visibleForTesting
  static List<RouteOption> parseValhallaRoutes(Map<String, dynamic> data) {
    final trips = <Map<String, dynamic>>[
      if (data['trip'] is Map<String, dynamic>)
        data['trip'] as Map<String, dynamic>,
      for (final alternate in data['alternates'] as List? ?? const [])
        if (alternate is Map && alternate['trip'] is Map<String, dynamic>)
          alternate['trip'] as Map<String, dynamic>,
    ];
    final result = <RouteOption>[];
    for (final trip in trips) {
      if ((trip['status'] as num?)?.toInt() case final status?
          when status != 0) {
        continue;
      }
      final points = <LatLng>[];
      final legs = <List<RouteStep>>[];
      // Metri di scale e scale mobili, dalle manovre di Valhalla, e i loro
      // indici nel tracciato unito (da convertire in metri alla fine).
      var stairsMeters = 0.0;
      final stairs = <(int, int)>[];
      for (final rawLeg in trip['legs'] as List? ?? const []) {
        final leg = rawLeg as Map<String, dynamic>;
        final shape = decodePolyline(leg['shape'] as String? ?? '', 6);
        if (shape.isEmpty) continue;
        // I tratti successivi ripetono il punto d'arrivo del precedente.
        final offset = points.isEmpty ? 0 : points.length - 1;
        points.addAll(points.isEmpty ? shape : shape.skip(1));
        final steps = <RouteStep>[];
        legs.add(steps);
        for (final rawManeuver in leg['maneuvers'] as List? ?? const []) {
          final maneuver = rawManeuver as Map<String, dynamic>;
          final rawType = (maneuver['type'] as num?)?.toInt();
          final (type, modifier) = valhallaManeuver(rawType);
          if (rawType == valhallaStepsEnter ||
              rawType == valhallaEscalatorEnter) {
            stairsMeters += _maneuverMeters(maneuver, points, offset);
            final begin = (maneuver['begin_shape_index'] as num?)?.toInt();
            final end = (maneuver['end_shape_index'] as num?)?.toInt();
            if (begin != null && end != null) {
              stairs.add((offset + begin, offset + end));
            }
          }
          final names = maneuver['street_names'];
          final name = names is List && names.isNotEmpty
              ? '${names.first}'
              : '';
          final index = ((maneuver['begin_shape_index'] as num?)?.toInt() ?? 0)
              .clamp(0, shape.length - 1);
          steps.add(RouteStep(
            instruction: '$type|$modifier|$name',
            location: points[offset + index],
            maneuverType: type,
            modifier: modifier,
            streetName: name,
            // Valhalla misura in chilometri.
            distance: ((maneuver['length'] as num?)?.toDouble() ?? 0) * 1000,
            duration: (maneuver['time'] as num?)?.toDouble() ?? 0,
          ));
        }
      }
      if (points.length < 2) continue;
      final measure = PolylineMeasure(points);
      final stairSpans = <TerrainSpan>[
        for (final (begin, end) in stairs)
          if (measure.alongAtIndex(end) > measure.alongAtIndex(begin))
            TerrainSpan(
              TerrainKind.steps,
              measure.alongAtIndex(begin),
              measure.alongAtIndex(end),
            ),
      ];
      final summary = trip['summary'] as Map<String, dynamic>? ?? const {};
      result.add(
        RouteOption(
            points: points,
            distance: ((summary['length'] as num?)?.toDouble() ?? 0) * 1000,
            duration: (summary['time'] as num?)?.toDouble() ?? 0,
            steps: joinLegs(legs, keepStops: true),
            index: result.length,
          )
          ..provider = 'valhalla'
          // Valhalla non dà pendenze e fondi: hasTerrainData resta falso.
          ..warnings = [
            if (stairsMeters > 0)
              RouteWarning(RouteWarningKind.steps, stairsMeters),
          ]
          // Solo le scale con gli indici del tracciato hanno una posizione.
          ..terrainSpans = stairSpans,
      );
    }
    return result;
  }

  /// Manovre di Valhalla «entra nelle scale» e «entra nella scala mobile».
  @visibleForTesting
  static const int valhallaStepsEnter = 40;
  @visibleForTesting
  static const int valhallaEscalatorEnter = 41;

  /// Metri coperti da una manovra di Valhalla: dai punti del tracciato tra
  /// `begin_shape_index` e `end_shape_index` (relativi al tratto, che nel
  /// tracciato unito parte da [offset]); senza indici, dalla sua lunghezza.
  static double _maneuverMeters(
    Map<String, dynamic> maneuver,
    List<LatLng> points,
    int offset,
  ) {
    final begin = (maneuver['begin_shape_index'] as num?)?.toInt();
    final end = (maneuver['end_shape_index'] as num?)?.toInt();
    var meters = 0.0;
    if (begin != null && end != null && points.length >= 2) {
      final from = (offset + begin).clamp(0, points.length - 1);
      final to = (offset + end).clamp(0, points.length - 1);
      for (var i = from; i < to; i++) {
        meters += haversineDistance(points[i], points[i + 1]);
      }
    }
    if (meters > 0) return meters;
    // Valhalla misura in chilometri.
    return ((maneuver['length'] as num?)?.toDouble() ?? 0) * 1000;
  }

  /// Tipi di manovra di Valhalla tradotti in tipo e modificatore OSRM.
  @visibleForTesting
  static (String, String) valhallaManeuver(int? type) {
    switch (type) {
      case 1:
      case 2:
      case 3:
        return ('depart', '');
      case 4:
      case 5:
      case 6:
        return ('arrive', '');
      case 9:
        return ('turn', 'slight right');
      case 10:
        return ('turn', 'right');
      case 11:
        return ('turn', 'sharp right');
      case 12:
      case 13:
        return ('turn', 'uturn');
      case 14:
        return ('turn', 'sharp left');
      case 15:
        return ('turn', 'left');
      case 16:
        return ('turn', 'slight left');
      case 17:
        return ('on ramp', 'straight');
      case 18:
        return ('on ramp', 'right');
      case 19:
        return ('on ramp', 'left');
      case 20:
        return ('off ramp', 'right');
      case 21:
        return ('off ramp', 'left');
      case 22:
        return ('fork', 'straight');
      case 23:
        return ('fork', 'slight right');
      case 24:
        return ('fork', 'slight left');
      case 25:
        return ('merge', 'straight');
      case 37:
        return ('merge', 'slight right');
      case 38:
        return ('merge', 'slight left');
      case 26:
        return ('roundabout', '');
      case 27:
        return ('exit roundabout', '');
      default:
        // 7 "diventa", 8 "prosegui", ascensori, ingressi in edifici…
        return ('continue', 'straight');
    }
  }

  /// Decodifica una polilinea codificata (Valhalla usa la precisione 6,
  /// Transitous la indica nella risposta).
  ///
  /// Solo aritmetica, niente operatori sui bit per il segno: sul web `~x`
  /// dà un intero senza segno a 32 bit (`~5` vale 4294967290, non -6), e
  /// ogni differenza negativa spostava il punto di 4294,97 gradi. I percorsi
  /// di Valhalla e dei mezzi pubblici finivano fuori dal mondo e flutter_map
  /// segnalava «Infinite loop going beyond 30 for world width».
  static List<LatLng> decodePolyline(String encoded, int precision) {
    final factor = math.pow(10, precision).toDouble();
    final points = <LatLng>[];
    var index = 0;
    var lat = 0;
    var lng = 0;
    int next() {
      var result = 0;
      var multiplier = 1;
      int chunk;
      do {
        if (index >= encoded.length) throw const FormatException('polilinea');
        chunk = encoded.codeUnitAt(index++) - 63;
        if (chunk < 0) throw const FormatException('polilinea');
        result += (chunk % 32) * multiplier;
        multiplier *= 32;
      } while (chunk >= 32);
      // Zig-zag: i dispari sono i negativi (1 → -1, 3 → -2, …).
      return result.isOdd ? -((result + 1) ~/ 2) : result ~/ 2;
    }

    try {
      while (index < encoded.length) {
        lat += next();
        lng += next();
        points.add(LatLng(lat / factor, lng / factor));
      }
    } on FormatException {
      return const [];
    }
    return points;
  }

  /// Codifica una polilinea (algoritmo di Google, [precision] 6 per
  /// Valhalla): l'inversa di [decodePolyline]. Solo aritmetica, come lì.
  @visibleForTesting
  static String encodePolyline(List<LatLng> points, int precision) {
    final factor = math.pow(10, precision).toDouble();
    final buffer = StringBuffer();
    var lastLat = 0;
    var lastLng = 0;
    void write(int delta) {
      // Zig-zag: i negativi diventano dispari.
      var value = delta < 0 ? -delta * 2 - 1 : delta * 2;
      while (value >= 32) {
        buffer.writeCharCode((32 + value % 32) + 63);
        value ~/= 32;
      }
      buffer.writeCharCode(value + 63);
    }

    for (final p in points) {
      final lat = (p.latitude * factor).round();
      final lng = (p.longitude * factor).round();
      write(lat - lastLat);
      write(lng - lastLng);
      lastLat = lat;
      lastLng = lng;
    }
    return buffer.toString();
  }

  // --- In auto fino al parcheggio per disabili ------------------------------

  /// In auto fino a un parcheggio per disabili tra [parkings] (i più vicini
  /// alla destinazione), poi in sedia a rotelle fino a [end]. Prova al
  /// massimo [maxParkings] parcheggi, uno dopo l'altro per rispettare i
  /// limiti dei server gratuiti.
  ///
  /// Senza parcheggi segnati porta in auto direttamente alla destinazione.
  Future<List<RouteOption>> getCarRoutes(
    LatLng start,
    LatLng end,
    List<Obstacle> obstacles, {
    List<DisabledParking> parkings = const [],
    int maxParkings = 2,
    RoutePreferences preferences = RoutePreferences.defaults,
  }) async {
    final chosen = <DisabledParking>[];
    for (final parking in parkings) {
      // Due stalli uno accanto all'altro sono lo stesso parcheggio.
      if (chosen.any(
        (p) => haversineDistance(p.position, parking.position) < 40,
      )) {
        continue;
      }
      chosen.add(parking);
      if (chosen.length >= maxParkings) break;
    }

    final result = <RouteOption>[];
    if (chosen.isEmpty) {
      final drives = await _fetchDriving([start, end]);
      if (drives.isEmpty) throw Exception('Nessun percorso trovato');
      for (final drive in drives) {
        applyArrivalSide(drive, end);
        drive
          ..driveEndIndex = drive.points.length - 1
          ..isRecommended = result.isEmpty
          ..label = result.isEmpty ? 'In auto' : 'Alternativa';
        result.add(drive);
      }
      return result;
    }

    for (final parking in chosen) {
      try {
        final drives = await _fetchDriving([start, parking.position]);
        if (drives.isEmpty) continue;
        final walks = await getRoutes(
          parking.position,
          end,
          obstacles,
          mode: TravelMode.wheelchair,
          preferences: preferences,
        );
        if (walks.isEmpty) continue;
        result.add(
          combineCarAndWalk(drives.first, walks.first, parking, result.length),
        );
      } catch (_) {
        // Si prova con il parcheggio successivo.
      }
    }
    if (result.isEmpty) throw Exception('Nessun percorso trovato');

    // Stesso costo unico del tratto a piedi (parcheggi diversi possono avere
    // servizi diversi: le fasce mettono prima i dati verificati e i limiti
    // rispettati), con il tempo in auto nel costo.
    sortByCost(result);
    labelCarRoutes(result);
    return result;
  }

  /// Unisce il tratto in auto e quello in sedia a rotelle: l'arrivo al
  /// parcheggio diventa "Parcheggia" e gli ostacoli contano solo a piedi.
  /// Ostacoli e tratti del terreno si spostano della lunghezza del tratto
  /// in auto (fino al primo punto a piedi).
  @visibleForTesting
  static RouteOption combineCarAndWalk(
    RouteOption drive,
    RouteOption walk,
    DisabledParking parking,
    int index,
  ) {
    final steps = <RouteStep>[];
    for (final step in drive.steps) {
      if (step.maneuverType == 'arrive') {
        final name = parking.name ?? '';
        steps.add(RouteStep(
          instruction: 'park||$name',
          location: parking.position,
          maneuverType: 'park',
          modifier: '',
          streetName: name,
        ));
      } else {
        steps.add(step);
      }
    }
    if (steps.isEmpty || steps.last.maneuverType != 'park') {
      steps.add(RouteStep(
        instruction: 'park||${parking.name ?? ''}',
        location: parking.position,
        maneuverType: 'park',
        modifier: '',
        streetName: parking.name ?? '',
      ));
    }
    steps.addAll(walk.steps);
    final points = [...drive.points, ...walk.points];
    // Gli ostacoli del tratto a piedi, misurati dalla partenza in auto.
    final driveLength = PolylineMeasure(drive.points).length +
        (drive.points.isEmpty || walk.points.isEmpty
            ? 0.0
            : haversineDistance(drive.points.last, walk.points.first));
    return RouteOption(
      points: points,
      distance: drive.distance + walk.distance,
      duration: drive.duration + walk.duration,
      steps: steps,
      index: index,
    )
      ..parking = parking
      ..driveEndIndex = drive.points.length - 1
      ..walkDistance = walk.distance
      ..walkDuration = walk.duration
      ..obstacleCount = walk.obstacleCount
      ..blockingCount = walk.blockingCount
      ..obstaclesOnRoute = [
        for (final hit in walk.obstaclesOnRoute)
          ObstacleOnRoute(
            hit.obstacle,
            hit.along + driveLength,
            hit.offset,
            blocks: hit.blocks,
          ),
      ]
      ..warnings = walk.warnings
      // Anche i tratti del terreno si misurano dalla partenza in auto.
      ..terrainSpans = [
        for (final span in walk.terrainSpans) span.shifted(driveLength),
      ]
      ..ignoresPreferences = walk.ignoresPreferences
      ..hasTerrainData = walk.hasTerrainData
      ..provider = walk.provider
      ..dataLevel = walk.dataLevel;
  }

  /// Percorso in auto con OSRM.
  Future<List<RouteOption>> _fetchDriving(List<LatLng> waypoints) async {
    final coordinates =
        waypoints.map((p) => '${p.longitude},${p.latitude}').join(';');
    final url = '$kOsrmCarBase/route/v1/driving/$coordinates'
        '?overview=full&geometries=geojson&steps=true';
    final response = await _client
        .get(Uri.parse(url), headers: {'User-Agent': kUserAgent})
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) return [];
    return parseOsrmRoutes(jsonDecode(response.body) as Map<String, dynamic>);
  }

  // --- OSRM -----------------------------------------------------------------

  /// Prova a passare a lato dell'ostacolo aggiungendo un punto intermedio.
  /// Conta solo gli ostacoli che bloccano ([blocking]).
  Future<RouteOption?> _findDetour(
    LatLng start,
    LatLng end,
    Obstacle obstacle,
    List<LatLng> routePoints,
    List<Obstacle> blocking,
  ) async {
    final target = obstacle.position;

    var nearestIndex = 0;
    var nearestDistance = double.infinity;
    for (var i = 0; i < routePoints.length; i++) {
      final d = haversineDistance(routePoints[i], target);
      if (d < nearestDistance) {
        nearestDistance = d;
        nearestIndex = i;
      }
    }

    // Direzione del percorso vicino all'ostacolo e relativa perpendicolare.
    final before = routePoints[math.max(0, nearestIndex - 5)];
    final after = routePoints[math.min(routePoints.length - 1, nearestIndex + 5)];
    final dLat = after.latitude - before.latitude;
    final dLng = after.longitude - before.longitude;
    final length = math.sqrt(dLat * dLat + dLng * dLng);
    final perpY = length > 0 ? -dLng / length : 0.0;
    final perpX = length > 0 ? dLat / length : 1.0;

    final originalCount = _countObstacles(routePoints, blocking);
    final detours = <RouteOption>[];
    const offsets = [0.0016, 0.0026, 0.0036];

    for (final offset in offsets) {
      final shifts = <math.Point<double>>[
        math.Point(perpX * offset, perpY * offset),
        math.Point(-perpX * offset, -perpY * offset),
        math.Point(0, offset),
        math.Point(0, -offset),
        math.Point(offset, 0),
        math.Point(-offset, 0),
      ];

      for (final shift in shifts) {
        final waypoint =
            LatLng(target.latitude + shift.y, target.longitude + shift.x);
        try {
          final routes =
              await _fetchRoutes([start, waypoint, end], userStops: false);
          if (routes.isNotEmpty) {
            final candidate = routes.first;
            final clearance = distanceToPolyline(candidate.points, target);
            if (clearance > 35) {
              final count = _countObstacles(candidate.points, blocking);
              if (count < originalCount) {
                // Il conteggio di tutti gli ostacoli arriva in _getRoutes.
                candidate.blockingCount = count;
                candidate.label = 'Evita ostacoli';
                detours.add(candidate);
                if (count == 0) break;
              }
            }
          }
        } catch (_) {
          // Si prova con il punto successivo.
        }
      }
      if (detours.any((r) => r.blockingCount == 0)) break;
    }

    if (detours.isEmpty) return null;
    detours.sort((a, b) {
      final byObstacles = a.blockingCount.compareTo(b.blockingCount);
      if (byObstacles != 0) return byObstacles;
      return a.distance.compareTo(b.distance);
    });
    return detours.first;
  }

  /// Con [userStops] i punti intermedi sono tappe scelte dall'utente
  /// ("Hai raggiunto la tappa"); altrimenti servono solo a deviare il
  /// percorso e le loro manovre vengono tolte.
  Future<List<RouteOption>> _fetchRoutes(
    List<LatLng> waypoints, {
    int alternatives = 0,
    bool userStops = true,
  }) async {
    final coordinates =
        waypoints.map((p) => '${p.longitude},${p.latitude}').join(';');
    var url = '$kOsrmFootBase/route/v1/foot/$coordinates'
        '?overview=full&geometries=geojson&steps=true';
    // OSRM dà alternative solo tra due punti.
    if (alternatives > 0 && waypoints.length == 2) {
      url += '&alternatives=$alternatives';
    }

    final response =
        await _client.get(Uri.parse(url), headers: {'User-Agent': kUserAgent});
    if (response.statusCode != 200) return [];
    return parseOsrmRoutes(
      jsonDecode(response.body) as Map<String, dynamic>,
      userStops: userStops,
    );
  }

  /// Converte la risposta di OSRM in [RouteOption].
  @visibleForTesting
  static List<RouteOption> parseOsrmRoutes(
    Map<String, dynamic> data, {
    bool userStops = true,
  }) {
    final routes = data['routes'] as List?;
    if (routes == null || routes.isEmpty) return [];

    final result = <RouteOption>[];
    for (var i = 0; i < routes.length; i++) {
      final route = routes[i] as Map<String, dynamic>;
      final points = (route['geometry']['coordinates'] as List)
          .map<LatLng>((c) => LatLng(
                (c[1] as num).toDouble(),
                (c[0] as num).toDouble(),
              ))
          .toList();

      final legs = <List<RouteStep>>[];
      for (final leg in route['legs'] as List) {
        final steps = <RouteStep>[];
        legs.add(steps);
        for (final rawStep in leg['steps'] as List) {
          final step = rawStep as Map<String, dynamic>;
          final maneuver = step['maneuver'] as Map<String, dynamic>;
          final location = maneuver['location'] as List;
          final type = (maneuver['type'] as String?) ?? '';
          final modifier = (maneuver['modifier'] as String?) ?? '';
          final name = (step['name'] as String?) ?? '';
          steps.add(RouteStep(
            instruction: '$type|$modifier|$name',
            location: LatLng(
              (location[1] as num).toDouble(),
              (location[0] as num).toDouble(),
            ),
            maneuverType: type,
            modifier: modifier,
            streetName: name,
            distance: (step['distance'] as num).toDouble(),
            duration: (step['duration'] as num).toDouble(),
          ));
        }
      }
      final steps = joinLegs(legs, keepStops: userStops);

      result.add(RouteOption(
        points: points,
        distance: (route['distance'] as num).toDouble(),
        duration: (route['duration'] as num).toDouble(),
        steps: steps,
        index: i,
      )..provider = 'osrm');
    }
    return result;
  }

  /// Unisce le manovre dei tratti tra un punto e l'altro. L'arrivo a un
  /// punto intermedio diventa "Hai raggiunto la tappa" ([keepStops]) o
  /// sparisce, e la partenza del tratto dopo diventa "Prosegui".
  @visibleForTesting
  static List<RouteStep> joinLegs(
    List<List<RouteStep>> legs, {
    required bool keepStops,
  }) {
    if (legs.isEmpty) return [];
    if (legs.length == 1) return legs.first;
    RouteStep as(RouteStep step, String type, String modifier) => RouteStep(
      instruction: '$type|$modifier|${step.streetName}',
      location: step.location,
      maneuverType: type,
      modifier: modifier,
      streetName: step.streetName,
      distance: step.distance,
      duration: step.duration,
    );
    final joined = <RouteStep>[];
    for (var i = 0; i < legs.length; i++) {
      final leg = legs[i];
      for (var j = 0; j < leg.length; j++) {
        final step = leg[j];
        final isIntermediateArrival = i < legs.length - 1 &&
            j == leg.length - 1 &&
            step.maneuverType == 'arrive';
        if (isIntermediateArrival) {
          if (keepStops) joined.add(as(step, 'stop', ''));
          continue;
        }
        if (i > 0 && j == 0 && step.maneuverType == 'depart') {
          joined.add(as(step, 'continue', 'straight'));
          continue;
        }
        joined.add(step);
      }
    }
    return joined;
  }

  /// Il primo ostacolo lungo il percorso (il più vicino alla partenza).
  Obstacle? _firstObstacleOnRoute(
    List<LatLng> points,
    List<Obstacle> obstacles,
  ) => obstaclesAlong(points, obstacles).firstOrNull?.obstacle;

  int _countObstacles(List<LatLng> points, List<Obstacle> obstacles) =>
      countObstaclesAlong(points, obstacles);

  /// Ostacoli entro [obstacleRadius] metri dal tracciato [points].
  static int countObstaclesAlong(
    List<LatLng> points,
    List<Obstacle> obstacles,
  ) => obstaclesAlong(points, obstacles).length;

  /// Ostacoli entro [radius] metri dal tracciato [points], misurati dal
  /// tratto più vicino (non dai soli vertici, che sui rettilinei possono
  /// distare 100-200 m), in ordine di distanza dalla partenza.
  static List<ObstacleOnRoute> obstaclesAlong(
    List<LatLng> points,
    List<Obstacle> obstacles, {
    double radius = obstacleRadius,
  }) {
    if (points.isEmpty || obstacles.isEmpty) return const [];
    final measure = PolylineMeasure(points);
    final hits = <ObstacleOnRoute>[];
    for (final obstacle in obstacles) {
      final hit = measure.nearest(obstacle.position, maxDistance: radius);
      if (hit != null) {
        hits.add(ObstacleOnRoute(obstacle, hit.along, hit.offset));
      }
    }
    hits.sort((a, b) => a.along.compareTo(b.along));
    return hits;
  }
}

/// OpenRouteService non ha dato una risposta utile (quota, errore del
/// server, rete, richiesta rifiutata): non è «nessun percorso».
class OrsUnavailableException implements Exception {
  const OrsUnavailableException([this.statusCode]);

  final int? statusCode;

  @override
  String toString() => 'OpenRouteService non disponibile ($statusCode)';
}
