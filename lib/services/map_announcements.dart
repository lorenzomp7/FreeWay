import 'dart:async';
import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import 'along_route_service.dart';
import 'camera_motion.dart' show PanDirection;
import 'geo_utils.dart';
import 'nearby_accessible_service.dart' show NearbyFilter;
import 'voice_guidance.dart';

// Tempi degli annunci al lettore di schermo. Non sono animazioni (non
// muovono nulla sullo schermo): per questo non stanno in AppMotion e non
// cambiano con «Riduci movimento».

/// Da quanto la mappa deve essere ferma, dopo un trascinamento, perché la si
/// descriva.
const Duration kMapSettleDelay = Duration(milliseconds: 1500);

/// Lo stesso dopo i pulsanti (zoom, frecce): la fine del movimento è certa.
const Duration kButtonSettleDelay = Duration(milliseconds: 500);

/// Dopo un annuncio esplicito (percorso pronto, partenza scelta) la mappa
/// che si ferma entro questo tempo non lo copre con la sua descrizione.
const Duration kSuppressAfterExplicit = Duration(seconds: 3);

/// Attesa massima del nome della via: poi si annuncia senza.
const Duration kStreetLookupTimeout = Duration(seconds: 2);

String _obstaclesText(int count) => switch (count) {
  0 => 'nessun ostacolo',
  1 => '1 ostacolo',
  _ => '$count ostacoli',
};

/// Descrizione della mappa ferma: «Centrata su Via Roma, zoom 16 di 19, 3
/// ostacoli e 2 luoghi accessibili in vista»; senza via «Zoom 16 di 19,
/// nessun ostacolo in vista».
String describeMapView({
  String? street,
  required int zoom,
  required int maxZoom,
  required int obstacles,
  required int accessiblePlaces,
}) {
  final places = switch (accessiblePlaces) {
    0 => null,
    1 => '1 luogo accessibile',
    _ => '$accessiblePlaces luoghi accessibili',
  };
  final inView = places == null
      ? '${_obstaclesText(obstacles)} in vista'
      : '${_obstaclesText(obstacles)} e $places in vista';
  if (street != null && street.trim().isNotEmpty) {
    return 'Centrata su ${street.trim()}, zoom $zoom di $maxZoom, $inView';
  }
  return 'Zoom $zoom di $maxZoom, $inView';
}

/// «Spostata di 300 metri verso nord», con le distanze arrotondate come le
/// dice la guida vocale.
String panAnnouncement(double meters, PanDirection direction) =>
    'Spostata di ${VoiceGuidance.spokenDistance(meters, 'it')} '
    'verso ${direction.label}';

/// La freccia non può spostare oltre il bordo della mappa.
String panBlockedAnnouncement(PanDirection direction) =>
    'La mappa non si sposta più verso ${direction.label}';

/// Percorsi pronti: «3 percorsi, il primo 1,2 chilometri, 1 ostacolo».
String routesReadyAnnouncement({
  required int count,
  required double firstDistance,
  required int firstObstacles,
}) {
  if (count <= 0) return 'Nessun percorso trovato';
  final distance = VoiceGuidance.spokenDistance(firstDistance, 'it');
  final obstacles = _obstaclesText(firstObstacles);
  if (count == 1) return '1 percorso, $distance, $obstacles';
  return '$count percorsi, il primo $distance, $obstacles';
}

/// Distanza dalla partenza per la scheda e il lettore di schermo: a 10 m
/// sotto il chilometro («490 m»), poi in chilometri con un decimale
/// («1,2 km»).
String metersFromStartText(double along) {
  final meters = math.max(0.0, along);
  if (meters < 995) return '${(meters / 10).round() * 10} m';
  return '${(meters / 1000).toStringAsFixed(1).replaceAll('.', ',')} km';
}

/// Dopo il tocco su «Tratto peggiore»: «Tratto peggiore: 0%, gradini o
/// scale, a 490 m dalla partenza».
String worstStretchAnnouncement({
  required int worst,
  required String reason,
  required double along,
}) =>
    'Tratto peggiore: $worst%, $reason, a ${metersFromStartText(along)} '
    'dalla partenza';

/// Luogo cercato e aperto nella sua scheda: «Luogo: Piazza Loggia».
String placeAnnouncement(String name) => 'Luogo: $name';

/// Partenza o arrivo scelti nelle indicazioni: «Partenza: Via Roma,
/// Brescia».
String endpointAnnouncement({required bool isStart, required String name}) =>
    '${isStart ? 'Partenza' : 'Arrivo'}: $name';

/// Etichetta di un segnaposto con il suo stato: «Arrivo, selezionato,
/// salvato».
String markerSemanticsLabel(
  String base, {
  bool selected = false,
  bool saved = false,
}) => [base, if (selected) 'selezionato', if (saved) 'salvato'].join(', ');

/// Luoghi davvero accessibili dentro lo schermo ([inView]): i bagni
/// accessibili lungo il percorso (non quelli «in parte») e i risultati di
/// «luoghi accessibili vicini» con i filtri sedia a rotelle e bagni. Panchine,
/// fontanelle e parcheggi non contano; un luogo presente in entrambi gli
/// elenchi conta una volta.
int accessiblePlacesInView(
  bool Function(LatLng position) inView, {
  Map<AlongRouteCategory, List<AlongRoutePlace>> along = const {},
  NearbyFilter? nearbyFilter,
  List<Map<String, dynamic>>? nearbyResults,
}) {
  final seen = <String>{};
  void add(LatLng position) {
    if (!inView(position)) return;
    seen.add(
      '${position.latitude.toStringAsFixed(5)},'
      '${position.longitude.toStringAsFixed(5)}',
    );
  }

  for (final place
      in along[AlongRouteCategory.toilets] ?? const <AlongRoutePlace>[]) {
    if (!place.isLimited) add(place.position);
  }
  if (nearbyFilter == NearbyFilter.wheelchair ||
      nearbyFilter == NearbyFilter.wheelchairPartial ||
      nearbyFilter == NearbyFilter.toilets) {
    for (final place in nearbyResults ?? const <Map<String, dynamic>>[]) {
      final lat = place['lat'];
      final lon = place['lon'];
      if (lat is num && lon is num) {
        add(LatLng(lat.toDouble(), lon.toDouble()));
      }
    }
  }
  return seen.length;
}

/// Nomi delle vie già chiesti, per celle di circa 100 m: spostandosi di
/// poco non si richiama Nominatim (al massimo una richiesta al secondo).
class StreetNameCache {
  StreetNameCache({this.maxEntries = 200});

  /// Lato di una cella in gradi di latitudine (circa 100 m).
  static const double cellDegrees = 0.0009;

  final int maxEntries;

  /// Dalla meno alla più recente; '' = nessuna via in quella cella.
  final Map<String, String> _entries = {};

  int get length => _entries.length;

  /// Cella di [point]: righe di [cellDegrees] di latitudine, colonne larghe
  /// circa altrettanti metri alla latitudine della riga.
  String cellKey(LatLng point) {
    final row = (point.latitude / cellDegrees).floor();
    final middle = (row + 0.5) * cellDegrees * math.pi / 180;
    final width = cellDegrees / math.max(math.cos(middle).abs(), 0.01);
    final column = (point.longitude / width).floor();
    return '$row:$column';
  }

  bool contains(LatLng point) => _entries.containsKey(cellKey(point));

  /// La via della cella di [point]: `null` se non è mai stata chiesta, ''
  /// se nella cella non c'è una via.
  String? lookup(LatLng point) {
    final key = cellKey(point);
    final street = _entries.remove(key);
    if (street == null) return null;
    _entries[key] = street; // Torna in fondo: è la più recente.
    return street;
  }

  /// Ricorda la via ([street] `null` = nessuna via o risposta mancata).
  void store(LatLng point, String? street) {
    final key = cellKey(point);
    _entries.remove(key);
    _entries[key] = street?.trim() ?? '';
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }
}

/// Quello che si vede sulla mappa in un momento.
class MapViewSnapshot {
  const MapViewSnapshot({
    required this.center,
    required this.zoom,
    this.obstacles = 0,
    this.accessiblePlaces = 0,
  });

  final LatLng center;
  final double zoom;
  final int obstacles;
  final int accessiblePlaces;
}

/// Decide quando dire al lettore di schermo dove si trova la mappa: una
/// volta sola quando si ferma, non a ogni fotogramma del movimento.
///
/// - Trascinando ([cameraMoved]) si aspetta [kMapSettleDelay] di quiete; con
///   un dito ancora sullo schermo ([holding]) non si annuncia nulla.
/// - Dopo zoom e frecce ([buttonMoved], [panned]) basta [kButtonSettleDelay].
/// - Frecce ripetute nella stessa direzione: un solo annuncio con la
///   distanza totale («Spostata di 600 metri verso nord. …»).
/// - Un annuncio esplicito ([announceNow]) non viene coperto dalla
///   descrizione della mappa che si ferma subito dopo.
/// - La stessa vista non si annuncia due volte di fila.
class MapAnnouncer {
  MapAnnouncer({
    required this.announce,
    required this.readView,
    this.lookupStreet,
    this.maxZoom = 19,
    StreetNameCache? cache,
  }) : cache = cache ?? StreetNameCache();

  /// Manda il testo al lettore di schermo.
  final void Function(String message) announce;

  /// La vista attuale; `null` se la mappa non è pronta.
  final MapViewSnapshot? Function() readView;

  /// Nome della via in un punto (Nominatim).
  final Future<String?> Function(LatLng position)? lookupStreet;
  final int maxZoom;
  final StreetNameCache cache;

  /// Annunci attivi (lettore di schermo, fuori dalla navigazione).
  bool enabled = false;

  /// Chiedere il nome della via al centro della mappa.
  bool streetNames = false;

  Timer? _timer;
  Timer? _suppressTimer;
  bool _suppressing = false;
  bool _holding = false;
  bool _pending = false;

  /// L'ultimo movimento viene da un pulsante: basta un'attesa breve.
  bool _quick = false;
  ({PanDirection direction, LatLng origin})? _pan;
  MapViewSnapshot? _lastAnnounced;
  int _generation = 0;
  bool _lookupInFlight = false;
  bool _disposed = false;

  bool get holding => _holding;

  /// Un dito (o il mouse) è premuto sulla mappa. Al rilascio si aspetta di
  /// nuovo [kMapSettleDelay] prima di annunciare.
  set holding(bool value) {
    if (_holding == value) return;
    _holding = value;
    if (value) {
      _timer?.cancel();
      _timer = null;
      _quick = false;
    } else if (_pending) {
      _schedule();
    }
  }

  /// La mappa si è mossa (evento di flutter_map).
  void cameraMoved() => _moved(quick: false);

  /// La mappa si muove per un pulsante (zoom). Chi preme un pulsante vuole
  /// sapere dove è arrivato: un annuncio esplicito appena fatto non lo
  /// copre.
  void buttonMoved() {
    _endSuppression();
    _moved(quick: true);
  }

  /// La mappa si muove per una freccia verso [direction] partendo da [from].
  void panned(PanDirection direction, LatLng from) {
    if (_disposed || !enabled) return;
    _endSuppression();
    final pan = _pan;
    if (pan == null || pan.direction != direction) {
      _pan = (direction: direction, origin: from);
    }
    _moved(quick: true);
  }

  /// Annuncia subito [message] e salta la prossima descrizione della mappa
  /// se arriva entro [kSuppressAfterExplicit].
  void announceNow(String message) {
    if (_disposed || !enabled) return;
    _suppressing = true;
    _suppressTimer?.cancel();
    _suppressTimer = Timer(kSuppressAfterExplicit, () {
      _suppressing = false;
    });
    announce(message);
  }

  /// Dimentica i movimenti in sospeso (ad esempio all'inizio della
  /// navigazione); una risposta di Nominatim in arrivo viene scartata.
  void cancel() {
    _timer?.cancel();
    _timer = null;
    _suppressTimer?.cancel();
    _suppressTimer = null;
    _suppressing = false;
    _pending = false;
    _quick = false;
    _pan = null;
    _generation++;
  }

  void dispose() {
    cancel();
    _disposed = true;
  }

  void _endSuppression() {
    _suppressing = false;
    _suppressTimer?.cancel();
    _suppressTimer = null;
  }

  void _moved({required bool quick}) {
    if (_disposed) return;
    if (!enabled) {
      _pan = null;
      _pending = false;
      return;
    }
    _pending = true;
    // Un movimento animato da un pulsante manda molti eventi della mappa:
    // restano «da pulsante» fino all'annuncio.
    if (quick) _quick = true;
    if (_holding) return;
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    _timer = Timer(_quick ? kButtonSettleDelay : kMapSettleDelay, _settled);
  }

  void _settled() {
    _timer = null;
    if (_disposed || !enabled || _holding) return;
    final view = readView();
    if (view == null) return;
    _pending = false;
    if (_suppressing) {
      _endSuppression();
      _pan = null;
      _quick = false;
      return;
    }
    final last = _lastAnnounced;
    if (_pan == null && last != null && _sameView(view, last)) {
      _quick = false;
      return;
    }
    final generation = ++_generation;
    final lookup = lookupStreet;
    if (!streetNames || lookup == null) {
      _speak(view, null);
      return;
    }
    final cached = cache.lookup(view.center);
    if (cached != null || _lookupInFlight) {
      _speak(view, cached);
      return;
    }
    unawaited(_lookUpAndSpeak(lookup, view, generation));
  }

  Future<void> _lookUpAndSpeak(
    Future<String?> Function(LatLng position) lookup,
    MapViewSnapshot view,
    int generation,
  ) async {
    _lookupInFlight = true;
    // Future.sync: anche un errore immediato diventa una risposta mancata.
    final request = Future<String?>.sync(() => lookup(view.center));
    // Una risposta valida va in memoria anche se arriva tardi ('' = nessuna
    // via); errori e risposte mancate no, così la si richiede più avanti.
    unawaited(
      request
          .then<void>(
            (street) {
              if (street != null) cache.store(view.center, street);
            },
            onError: (Object _) {},
          )
          .whenComplete(() {
            _lookupInFlight = false;
          }),
    );
    String? street;
    try {
      street = await request.timeout(kStreetLookupTimeout);
    } catch (_) {
      street = null; // Lenta o fallita: si annuncia senza via.
    }
    if (_disposed || !enabled || generation != _generation) return;
    _speak(view, street);
  }

  void _speak(MapViewSnapshot view, String? street) {
    final pan = _pan;
    _pan = null;
    _quick = false;
    _lastAnnounced = view;
    final description = describeMapView(
      street: street,
      zoom: view.zoom.round(),
      maxZoom: maxZoom,
      obstacles: view.obstacles,
      accessiblePlaces: view.accessiblePlaces,
    );
    if (pan == null) {
      announce(description);
      return;
    }
    final moved = haversineDistance(pan.origin, view.center);
    announce('${panAnnouncement(moved, pan.direction)}. $description');
  }

  static bool _sameView(MapViewSnapshot a, MapViewSnapshot b) =>
      a.zoom.round() == b.zoom.round() &&
      haversineDistance(a.center, b.center) < 15;
}
