import 'dart:async';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_marker_cluster/flutter_map_marker_cluster.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../models/disabled_parking.dart';
import '../models/entrance_report.dart';
import '../models/contributions.dart';
import '../models/obstacle.dart';
import '../models/place_accessibility.dart';
import '../models/route_option.dart';
import '../models/route_preferences.dart';
import '../models/travel_mode.dart';
import '../services/along_route_service.dart';
import '../services/backend.dart';
import '../services/guest_session.dart';
import '../services/here_service.dart';
import '../services/disabled_parking_service.dart';
import '../services/contribution_log_service.dart';
import '../services/entrance_report_service.dart';
import '../services/geo_utils.dart';
import '../services/geocoding_service.dart';
import '../services/location_service.dart';
import '../services/map_a11y_prefs.dart';
import '../services/map_announcements.dart';
import '../services/map_tiles.dart';
import '../services/moderation_service.dart';
import '../services/navigation_service.dart';
import '../services/obstacle_alerts.dart';
import '../services/obstacle_avoidance.dart';
import '../services/obstacle_groups.dart';
import '../services/obstacle_reliability.dart';
import '../services/nearby_accessible_service.dart';
import '../services/obstacle_service.dart';
import '../services/quick_report.dart';
import '../services/quick_report_flow.dart';
import '../services/quick_report_types.dart';
import '../services/camera_motion.dart';
import '../services/two_finger_tap.dart';
import '../services/compass/compass.dart';
import '../services/heading.dart';
import '../services/kerb_service.dart';
import '../services/offline/connectivity.dart';
import '../services/offline/offline_route_service.dart';
import '../services/position_filter.dart';
import '../services/opening_hours.dart';
import '../services/place_accessibility_service.dart';
import '../services/recent_places_service.dart';
import '../services/route_cost.dart';
import '../services/saved_places_service.dart';
import '../services/routing_service.dart';
import '../services/transit_service.dart';
import '../services/trip_resume_service.dart';
import '../services/trip_share_service.dart';
import '../services/weather_service.dart';
import '../services/speech_input.dart';
import '../services/thanks_notifier.dart';
import '../services/voice_report_matcher.dart';
import '../services/traffic_service.dart';
import '../services/tts_service.dart';
import '../services/voice_guidance.dart';
import '../services/vote_band.dart';
import '../theme/app_theme.dart';
import '../widgets/along_route_widgets.dart';
import '../widgets/contributions_sheet.dart';
import '../widgets/map_accessibility_sheet.dart';
import '../widgets/weekly_review_sheet.dart';
import '../widgets/map_widgets.dart';
import '../widgets/moderation_sheet.dart';
import '../widgets/navigation_panel.dart';
import '../widgets/navigation_prompts.dart';
import '../widgets/obstacle_sheets.dart';
import '../widgets/photo_checklist_sheet.dart';
import '../widgets/place_sheet.dart';
import '../widgets/quick_report_card.dart';
import '../widgets/quick_report_sheet.dart';
import '../widgets/route_details_sheets.dart';
import '../widgets/route_options_sheet.dart';
import '../widgets/saved_places_widgets.dart';
import '../widgets/screen_reader_announcer.dart';
import '../widgets/search_panel.dart';
import '../widgets/top_bar.dart';
import '../widgets/trip_share_widgets.dart';
import '../widgets/voice_settings_sheet.dart';
import '../theme/motion.dart';

/// Schermata principale: mappa, ricerca percorso, ostacoli e navigazione.
class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen>
    with TickerProviderStateMixin {
  final MapController _mapController = MapController();

  /// Spostamento animato della mappa in corso, se c'è.
  AnimationController? _cameraAnimation;

  /// Tocco con due dita sullo schermo: allontana la mappa di un livello.
  final TwoFingerTapDetector _twoFingerTap = TwoFingerTapDetector();

  /// Livello di zoom arrotondato, mostrato al lettore di schermo.
  int _zoomLevel = 13;

  /// Falsi allo zoom massimo (minimo): i pulsanti + e − si disattivano.
  bool _canZoomIn = true;
  bool _canZoomOut = true;

  /// «Frecce sulla mappa» e «Uso un lettore di schermo», sul dispositivo.
  final MapA11yPrefs _mapA11yPrefs = MapA11yPrefs();
  bool _arrowsPref = false;
  bool _screenReaderPref = false;

  /// Misure della barra in alto e delle schede in basso a sinistra, prese
  /// dopo il disegno: dicono quanto spazio resta per le frecce.
  final GlobalKey _stackKey = GlobalKey();
  final GlobalKey _topPanelKey = GlobalKey();
  final GlobalKey _chooseBarKey = GlobalKey();
  final GlobalKey _promptCardKey = GlobalKey();
  final GlobalKey _tripCardKey = GlobalKey();
  double? _topPanelBottom;
  double? _bottomCardTop;

  /// Annunci al lettore di schermo quando la mappa si ferma.
  late final MapAnnouncer _mapAnnouncer = MapAnnouncer(
    announce: _announce,
    readView: _readMapView,
    lookupStreet: _geocodingService.streetName,
    maxZoom: _maxZoom.toInt(),
  );

  /// Testo della regione live per TalkBack (Android non ha più l'annuncio
  /// diretto); si svuota da solo dopo qualche secondo.
  final LiveRegionText _liveRegion = LiveRegionText();

  /// Dita (o pulsanti del mouse) premuti sulla mappa: finché ce n'è uno la
  /// mappa non è «ferma».
  final Set<int> _mapPointers = {};

  /// Focus della mappa: con un clic sulla mappa i tasti + e − la zoomano.
  final FocusNode _mapFocus = FocusNode(debugLabel: 'mappa');
  final LocationService _locationService = LocationService();

  /// Servizi HERE tramite il Worker, solo per chi ha un account: un percorso
  /// a piedi in più, cantieri e chiusure, riserva per mezzi e ricerca.
  final HereService _hereService = HereService();
  late final RoutingService _routingService = RoutingService(
    extraRoutes: _hereService.pedestrianRoutes,
  );

  /// Mezzi pubblici accessibili (Transitous; HERE di riserva).
  late final TransitService _transitService = TransitService(
    fallback: _hereService.transitPlan,
  );
  late final GeocodingService _geocodingService = GeocodingService(
    fallbackSearch: _hereService.search,
  );
  final PlaceAccessibilityService _accessibilityService =
      PlaceAccessibilityService();
  final AlongRouteService _alongRouteService = AlongRouteService();
  final WeatherService _weatherService = WeatherService();
  final TrafficService _trafficService = TrafficService();

  /// Cordoli oltre i limiti nel verso di marcia (OpenStreetMap).
  final KerbService _kerbService = KerbService();
  static const MapTiles _mapTiles = MapTiles();
  final DisabledParkingService _parkingService = DisabledParkingService();

  /// Livello della mappa con i parcheggi per disabili nella zona inquadrata.
  bool _showParkingLayer = false;
  bool _isLoadingParkings = false;
  List<DisabledParking> _layerParkings = [];
  Timer? _parkingDebounce;
  int _parkingRequest = 0;

  /// Zoom minimo per chiedere i parcheggi della zona inquadrata.
  static const double _parkingMinZoom = 14;

  /// In auto, durante la navigazione: l'auto è già al parcheggio e da qui
  /// si prosegue in sedia a rotelle.
  bool _passedParking = false;

  /// Avviso meteo per il percorso calcolato (pioggia, neve, ghiaccio, caldo).
  String? _weatherWarning;

  /// Luoghi trovati lungo il percorso scelto, per categoria (bagni,
  /// panchine, fontanelle), come "Search along route" di Google Maps.
  Map<AlongRouteCategory, List<AlongRoutePlace>> _along = {};
  final Set<AlongRouteCategory> _alongLoading = {};

  /// Tappe intermedie scelte dall'utente, in ordine ("Add stop").
  List<AlongRoutePlace> _stops = [];
  static const int _maxStops = 3;
  // Senza servizio dati (nessun progetto Firebase) questi servizi non ci
  // sono: le funzioni condivise restano spente.
  final ObstacleService? _obstacleService = Backend.available
      ? ObstacleService(FirebaseFirestore.instance)
      : null;
  final EntranceReportService? _entranceService = Backend.available
      ? EntranceReportService(FirebaseFirestore.instance)
      : null;
  final ModerationService? _moderation = Backend.available
      ? ModerationService(FirebaseFirestore.instance)
      : null;

  /// L'utente è un amministratore (documento `amministratori/{uid}`): vede
  /// le foto nascoste e la voce «Da controllare».
  bool _isAdmin = false;

  /// Ultima segnalazione di contenuti, per l'attesa di 30 secondi.
  DateTime? _lastFlagAt;
  final ArrivalQuestionPolicy _arrivalPolicy = ArrivalQuestionPolicy();
  final ThanksNotifier _thanksNotifier = ThanksNotifier();

  /// Quando si è aiutato sulle segnalazioni altrui, per "La tua settimana".
  final ContributionLogService _contributionLog = ContributionLogService();
  bool _contributionLogLoaded = false;
  bool _obstaclesLoaded = false;
  bool _weeklyReviewChecked = false;
  final SpeechInput _speechInput = SpeechInput();
  final NearbyAccessibleService _nearbyService = NearbyAccessibleService();
  NearbySearch _nearby = const NearbySearch();
  int _nearbyRequest = 0;
  bool _isListening = false;

  /// Segnalazione detta a voce in attesa di conferma: punto, frase capita e
  /// tipo riconosciuto.
  ({LatLng point, String heard, String type})? _voiceReport;

  /// Una posizione stimata dalla rete non sostituisce un buon fix GPS
  /// ottenuto da poco.
  final PositionFilter _userFix = PositionFilter(
    staleAfter: const Duration(minutes: 2),
    maxSpeed: 50,
  );
  final NavigationService _navigationService = NavigationService();
  final TtsService _ttsService = TtsService();
  final TripShareService? _tripShare = Backend.available
      ? TripShareService(FirebaseFirestore.instance)
      : null;

  /// "Salva per l'uso senza rete" e stato della rete.
  final OfflineRouteService _offlineRoute = OfflineRouteService();
  final Connectivity _connectivity = Connectivity();
  StreamSubscription<bool>? _connectivitySubscription;
  bool _isOffline = false;

  /// Bussola: cono sul pallino e mappa orientata dove si guarda.
  final Compass _compass = Compass();
  StreamSubscription<double>? _compassSubscription;
  final HeadingSmoother _headingSmoother = HeadingSmoother();
  double? _deviceHeading;
  DateTime _lastHeadingUpdate = DateTime.fromMillisecondsSinceEpoch(0);

  /// "Direzione in alto" invece di "nord in alto"; resta sul dispositivo.
  bool _headingUp = false;
  double _mapRotation = 0;
  static const String _headingUpKey = 'freeway.heading_up';

  /// Avanzamento del salvataggio (fatte, totali), `null` se fermo.
  (int, int)? _offlineProgress;

  /// Il percorso le cui tile sono state salvate.
  List<LatLng>? _offlineSavedFor;

  /// "Opzioni del percorso": pendenza, cordoli, fondo e velocità.
  RoutePreferences _routePrefs = RoutePreferences.defaults;

  double _zoom = 13;
  LatLng _center = const LatLng(45.4642, 9.19); // Milano
  LatLng? _userLocation;

  /// Raggio di incertezza della posizione, in metri, se noto.
  double? _userAccuracy;

  /// Durante la navigazione: nessun aggiornamento GPS da troppo tempo.
  bool _gpsSignalLost = false;
  Timer? _gpsWatchdog;
  static const Duration _gpsSilenceLimit = Duration(seconds: 30);

  List<LatLng> _routePoints = [];
  List<RouteOption> _routes = [];
  int _selectedRouteIndex = 0;

  LatLng? _startPoint;
  LatLng? _endPoint;

  bool _isCalculating = false;
  bool _isRecalculating = false;
  DateTime? _lastRecalculation;
  final VoiceGuidance _voiceGuidance = VoiceGuidance();

  /// Ostacoli di cui si è già avvisato in questa navigazione.
  final Set<String> _announcedObstacleIds = {};
  DateTime? _lastObstacleWarningAt;
  bool _isLocatingStart = false;
  bool _isLocatingEnd = false;
  bool _isLocatingUser = false;
  bool _isNavigating = false;
  NavigationUpdate? _navigationUpdate;
  RouteStep? _navigationFirstStep;
  bool _navigationGpsFailed = false;
  String _voiceLanguage = 'it';
  StreamSubscription<NavigationUpdate>? _navigationSubscription;

  final TextEditingController _startController = TextEditingController();
  final TextEditingController _endController = TextEditingController();
  final FocusNode _startFocus = FocusNode(debugLabel: 'partenza');
  final FocusNode _endFocus = FocusNode(debugLabel: 'arrivo');
  List<SearchItem> _startItems = [];
  List<SearchItem> _endItems = [];
  String? _noResultsStart;
  String? _noResultsEnd;
  bool _isSearchExpanded = true;

  final RecentPlacesService _recentPlaces = RecentPlacesService();
  final SavedPlacesService _savedPlaces = SavedPlacesService();
  List<SavedPlace> _saved = [];

  /// Navigazione interrotta da riprendere ("Still heading to…?").
  final TripResumeService _tripResume = TripResumeService();
  PendingTrip? _pendingTrip;
  List<Map<String, dynamic>> _recents = [];

  /// Ricerca, luogo trovato o indicazioni, come in Google Maps.
  SearchPhase _stage = SearchPhase.search;

  /// Il luogo cercato, mostrato nella sua scheda e ritrovato chiudendo le
  /// indicazioni.
  Map<String, dynamic>? _selectedPlace;
  TravelMode _travelMode = TravelMode.wheelchair;

  /// Accessibilità della destinazione cercata, da OpenStreetMap.
  PlaceAccessibility? _placeAccessibility;
  bool _isLoadingAccessibility = false;
  int _accessibilityRequest = 0;

  /// Punto del luogo cercato. Nelle indicazioni l'arrivo può spostarsi
  /// sull'ingresso accessibile; chiudendole torna qui.
  LatLng? _destinationPlacePoint;

  /// `true` o `false` mentre si sceglie sulla mappa la partenza o l'arrivo.
  bool? _choosingOnMapFor;

  /// Senza servizio dati non si può segnalare: niente suggerimento.
  // L'ospite non segnala: niente suggerimento «tieni premuto per segnalare».
  bool _showReportHint = Backend.available && Backend.userId != null;

  /// Gli ostacoli mostrati, con le segnalazioni doppie raggruppate (vedi
  /// `obstacle_groups.dart`): li usano mappa, percorsi, avvisi e domande.
  List<Obstacle> _obstacles = [];

  /// Le segnalazioni mostrate ora, una per documento (per i doppioni).
  List<Obstacle> _visibleDocs = [];

  /// Tutte le segnalazioni lette, anche quelle nascoste: servono a "Le tue
  /// segnalazioni" per dire perché una non si vede più.
  List<Obstacle> _allObstacles = [];

  /// Segnalazione rapida appena inviata: per 30 secondi si può aggiungere una
  /// foto, la gravità o una nota, oppure annullarla.
  QuickReportFlow? _quickFlow;
  QuickReportSession? get _quickReport => _quickFlow?.session;
  Timer? _quickTimer;

  /// Ostacolo su cui si sta chiedendo "C'è ancora?" durante la navigazione.
  Obstacle? _verifyPrompt;
  Timer? _verifyTimer;

  /// Ostacolo su cui si chiede "Si riesce a passare in sedia a rotelle?".
  Obstacle? _passPrompt;

  /// Destinazione su cui chiedere "Com'era l'ingresso?", mentre la domanda
  /// è aperta.
  LatLng? _arrivalPrompt;
  Timer? _arrivalTimer;
  bool _arrivalHandled = false;

  /// Ultimo punto del tracciato su cui si era prima di uscirne.
  LatLng? _lastOnRoutePoint;

  /// Punto in cui si è lasciato il percorso, mentre è aperta la domanda
  /// "Hai cambiato strada per un ostacolo?" (una volta per viaggio).
  LatLng? _deviationPrompt;
  Timer? _deviationTimer;
  bool _deviationAsked = false;

  /// Risposte sull'ingresso vicino al luogo aperto nella scheda.
  EntranceSummary _entranceSummary = const EntranceSummary();
  int _entranceRequest = 0;

  /// Ostacoli già chiesti in questa navigazione: si chiede una volta sola.
  final Set<String> _askedObstacleIds = {};

  /// Ostacoli noti all'inizio della navigazione o già valutati: quelli nuovi
  /// sul percorso fanno cercare un'alternativa.
  final Set<String> _knownObstacleIds = {};

  /// Avviso di un nuovo ostacolo sul percorso e l'eventuale alternativa.
  Obstacle? _routeAlertObstacle;
  List<RouteOption>? _routeAlertRoutes;
  bool _routeAlertSearching = false;
  int _routeAlertExtraMinutes = 0;
  String _selectedCategory = 'Tutti';
  final List<String> _categories = [
    'Tutti',
    'Dislivello e pavimentazione',
    'Ingresso e passaggio',
    'Sicurezza',
    'Ostacoli temporanei',
  ];

  List<Obstacle> get _filteredObstacles {
    if (_selectedCategory == 'Tutti') return _obstacles;
    return _obstacles.where((o) => o.category == _selectedCategory).toList();
  }

  int _countForCategory(String category) {
    if (category == 'Tutti') return _obstacles.length;
    return _obstacles.where((o) => o.category == category).length;
  }

  @override
  void initState() {
    super.initState();
    _locateUser();
    // Il pannello mostra recenti e suggerimenti solo per il campo attivo.
    _startFocus.addListener(_onFocusChanged);
    _endFocus.addListener(_onFocusChanged);
    _recentPlaces.load().then((recents) {
      if (mounted) setState(() => _recents = recents);
    });
    _savedPlaces.load().then((saved) {
      if (mounted) setState(() => _saved = saved);
    });
    _ttsService.loadSettings();
    RoutePreferences.load().then((prefs) {
      if (mounted) setState(() => _routePrefs = prefs);
    });
    _offlineRoute.load().then((_) {
      if (mounted) setState(() {});
    });
    _isOffline = !_connectivity.isOnline;
    _connectivitySubscription = _connectivity.changes.listen(_onConnectivity);
    if (_compass.isSupported) {
      _compassSubscription = _compass.headings.listen(_onCompassHeading);
    }
    SharedPreferences.getInstance()
        .then((prefs) {
          if (mounted && prefs.getBool(_headingUpKey) == true) {
            setState(() => _headingUp = true);
          }
        })
        .catchError((_) {});
    _mapA11yPrefs.load().then((prefs) {
      if (!mounted) return;
      setState(() {
        _arrowsPref = prefs.arrows;
        _screenReaderPref = prefs.screenReader;
      });
    });
    _tripResume.load().then((trip) {
      if (mounted && trip != null) setState(() => _pendingTrip = trip);
    });
    final userId = Backend.userId;
    if (userId != null) {
      _contributionLog.load(userId).then((_) {
        _contributionLogLoaded = true;
        _maybeShowWeeklyReview();
      });
      // Gli ospiti non sono mai amministratori: niente lettura.
      final anonymous =
          FirebaseAuth.instance.currentUser?.isAnonymous ?? true;
      if (!anonymous) {
        _moderation?.isAdmin(userId).then((admin) {
          if (mounted && admin) setState(() => _isAdmin = true);
        });
      }
    }
    _obstacleService?.listen((obstacles) {
      // Gli ostacoli temporanei non confermati da tempo non compaiono né
      // sulla mappa né nel calcolo dei percorsi.
      // Spariscono anche gli ostacoli che almeno due persone hanno detto
      // non esserci più.
      final visible = obstacles.where((o) => !o.isHidden()).toList();
      // Più segnalazioni dello stesso problema diventano un solo ostacolo.
      final active = groupObstacles(visible);
      if (!mounted) return;
      setState(() {
        _visibleDocs = visible;
        _obstacles = active;
        _allObstacles = obstacles;
        _obstaclesLoaded = true;
        // La segnalazione rapida in coda è stata confermata dal server.
        _quickFlow?.onObstacles(obstacles);
      });
      _checkNewObstaclesOnRoute(active);
      _announceNewThanks(obstacles);
      _maybeShowWeeklyReview();
    });
    _mapController.mapEventStream.listen((event) {
      if (!mounted) return;
      // Se l'utente tocca la mappa, l'animazione si ferma e comanda lui.
      if (_userGestures.contains(event.source)) _cameraAnimation?.stop();
      final moved =
          event.camera.center != _center || event.camera.zoom != _zoom;
      _center = event.camera.center;
      _zoom = event.camera.zoom;
      if (moved) _mapAnnouncer.cameraMoved();
      _onMapRotated(event);
    });
  }

  @override
  void dispose() {
    _cameraAnimation?.stop();
    _mapAnnouncer.dispose();
    _liveRegion.dispose();
    _mapFocus.dispose();
    if (_isNavigating) _keepScreenOn(false);
    _ttsService.stop();
    _ttsService.reset();
    _navigationSubscription?.cancel();
    _verifyTimer?.cancel();
    _quickTimer?.cancel();
    _arrivalTimer?.cancel();
    _deviationTimer?.cancel();
    _speechInput.cancel();
    _gpsWatchdog?.cancel();
    _navigationService.dispose();
    if (_tripShare?.isSharing ?? false) unawaited(_tripShare!.stop());
    _tripShare?.dispose();
    _connectivitySubscription?.cancel();
    _compassSubscription?.cancel();
    _offlineRoute.dispose();
    _obstacleService?.dispose();
    _geocodingService.dispose();
    _accessibilityService.dispose();
    _alongRouteService.dispose();
    _weatherService.dispose();
    _trafficService.dispose();
    _hereService.dispose();
    _kerbService.dispose();
    _parkingService.dispose();
    _transitService.dispose();
    _parkingDebounce?.cancel();
    _startController.dispose();
    _endController.dispose();
    _startFocus.dispose();
    _endFocus.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!mounted) return;
    setState(() {
      // Toccando la barra compatta il pannello si riapre.
      if (_startFocus.hasFocus || _endFocus.hasFocus) _isSearchExpanded = true;
    });
  }

  void _showSnack(
    String message, {
    Color? iconColor,
    required IconData icon,
    SnackBarAction? action,
  }) {
    final colors = AppColors.of(context);
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        backgroundColor: Theme.of(context).brightness == Brightness.dark
            ? colors.surfaceElevated
            : AppPalette.snackBarLight,
        duration: Duration(seconds: action == null ? 4 : 6),
        action: action,
        content: Row(
          children: [
            Icon(icon, color: iconColor ?? Colors.white, size: 18),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                message,
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showError(String message, IconData icon) =>
      _showSnack(message, icon: icon);

  /// Ospite senza account: il servizio dati c'è ma nessuno ha fatto
  /// l'accesso. Legge tutto, ma non scrive.
  bool get _isGuest => Backend.available && Backend.userId == null;

  /// Per l'ospite che prova a scrivere: spiega che serve un account e offre
  /// «Accedi», che riporta alla schermata di accesso.
  void _askToSignIn() => _showSnack(
    kGuestNeedsAccount,
    icon: Icons.person_outline_rounded,
    action: SnackBarAction(label: 'Accedi', onPressed: GuestSession.leave),
  );

  // --- Ricerca indirizzi ---------------------------------------------------

  void _onSearchChanged(String query, bool isStart) {
    // Come in Google Maps i luoghi salvati vengono prima, poi la cronologia.
    final savedMatches = [
      for (final saved in _savedPlaces.matching(query))
        SearchItem(saved.place, saved: saved),
    ];
    final recentMatches = [
      ...savedMatches,
      for (final place in _recentPlaces.matching(query))
        if (!savedMatches.any(
          (s) => RecentPlacesService.isSamePlace(s.place, place),
        ))
          SearchItem(place, isRecent: true),
    ];
    setState(() {
      if (isStart) {
        _startPoint = null;
        _startItems = recentMatches;
        _noResultsStart = null;
      } else {
        _endPoint = null;
        _endItems = recentMatches;
        _noResultsEnd = null;
        _clearAccessibility();
        // Si sta cercando un altro luogo: la scheda del precedente si chiude.
        if (_stage == SearchPhase.place) {
          _stage = SearchPhase.search;
          _selectedPlace = null;
        }
      }
      _isCalculating = false;
      _routes = [];
      _routePoints = [];
    });
    _geocodingService.searchDebounced(
      query,
      (results) {
        if (!mounted) return;
        setState(() {
          final items = _mergeResults(recentMatches, results);
          final noResults = items.isEmpty && query.trim().length >= 2
              ? query.trim()
              : null;
          if (isStart) {
            _startItems = items;
            _noResultsStart = noResults;
          } else {
            _endItems = items;
            _noResultsEnd = noResults;
          }
        });
      },
      onError: () {
        if (!mounted) return;
        _showError(
          'Ricerca temporaneamente non disponibile. Riprova.',
          Icons.error_outline_rounded,
        );
      },
      near: _center,
    );
  }

  /// Prima i luoghi della cronologia, poi i suggerimenti non già presenti.
  List<SearchItem> _mergeResults(
    List<SearchItem> recent,
    List<Map<String, dynamic>> results,
  ) {
    return [
      ...recent,
      for (final place in results)
        if (!recent.any((r) => RecentPlacesService.isSamePlace(r.place, place)))
          SearchItem(place),
    ];
  }

  /// Invio sulla tastiera: come in Google Maps si va al primo risultato.
  Future<void> _onSubmitted(bool isStart) async {
    final controller = isStart ? _startController : _endController;
    final query = controller.text.trim();
    if (query.length < 2 || (isStart ? _startPoint : _endPoint) != null) return;
    final items = isStart ? _startItems : _endItems;
    if (items.isNotEmpty) {
      _selectSuggestion(items.first.place, isStart);
      return;
    }
    _geocodingService.cancelSearch();
    setState(() => isStart ? _isLocatingStart = true : _isLocatingEnd = true);
    try {
      final results = await _geocodingService.search(query, near: _center);
      if (!mounted || controller.text.trim() != query) return;
      if (results.isNotEmpty) {
        _selectSuggestion(results.first, isStart);
      } else {
        setState(() {
          if (isStart) {
            _noResultsStart = query;
          } else {
            _noResultsEnd = query;
          }
        });
      }
    } on Exception {
      if (!mounted) return;
      _showError(
        'Ricerca temporaneamente non disponibile. Riprova.',
        Icons.error_outline_rounded,
      );
    } finally {
      if (mounted) {
        setState(
          () => isStart ? _isLocatingStart = false : _isLocatingEnd = false,
        );
      }
    }
  }

  /// Testo del campo per un luogo scelto: il nome e la città.
  String _fieldText(Map<String, dynamic> place) {
    final label = formatPlace(place);
    final address = place['address'] as Map<String, dynamic>?;
    final city =
        address?['city'] ??
        address?['town'] ??
        address?['village'] ??
        address?['municipality'];
    if (city == null || city == label.title) return label.title;
    return '${label.title}, $city';
  }

  void _selectSuggestion(Map<String, dynamic> place, bool isStart) {
    _geocodingService.cancelSearch();
    final lat = double.parse(place['lat'].toString());
    final lon = double.parse(place['lon'].toString());
    final point = LatLng(lat, lon);
    FocusScope.of(context).unfocus();
    // Nelle indicazioni è la partenza o l'arrivo; prima è il luogo cercato.
    _mapAnnouncer.announceNow(
      _stage == SearchPhase.directions
          ? endpointAnnouncement(isStart: isStart, name: _fieldText(place))
          : placeAnnouncement(_fieldText(place)),
    );
    setState(() {
      _setPoint(isStart, point, _fieldText(place));
      if (_stage != SearchPhase.directions) {
        // Come in Google Maps: la mappa va sul luogo, lo evidenzia e mostra
        // la sua scheda; il percorso si chiede con "Indicazioni".
        _stage = SearchPhase.place;
        _selectedPlace = place;
      }
    });
    unawaited(
      _recentPlaces.add(place).then((recents) {
        if (mounted) setState(() => _recents = recents);
      }),
    );
    if (!isStart) _loadAccessibility(place, point);

    if (_stage == SearchPhase.place) {
      _animateCamera(point, 17);
    } else if (_startPoint != null && _endPoint != null) {
      _calculateRoute();
    } else {
      // Manca ancora l'altro estremo: il cursore va lì.
      (isStart ? _endFocus : _startFocus).requestFocus();
    }
  }

  /// "Casa" o "Lavoro" sotto la casella: va al luogo, oppure spiega come
  /// impostarlo.
  void _openSavedShortcut(SavedKind kind, bool isStart) {
    final saved = kind == SavedKind.home
        ? _savedPlaces.home
        : _savedPlaces.work;
    if (saved != null) {
      _selectSuggestion(saved.place, isStart);
      return;
    }
    final name = kind == SavedKind.home ? 'Casa' : 'Lavoro';
    // Il cursore torna nella casella, pronto per scrivere l'indirizzo. Sul
    // web il tocco sul pulsante sposta il focus della pagina: si toglie e si
    // rimette, così la tastiera torna a scrivere nella casella.
    final focus = isStart ? _startFocus : _endFocus;
    focus.unfocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) focus.requestFocus();
    });
    _showSnack(
      'Cerca il tuo indirizzo, poi nella sua scheda premi «Salva» e scegli '
      '«$name».',
      icon: savedKindIcon(kind),
    );
  }

  Future<void> _removeSaved(SavedPlace saved) async {
    final list = await _savedPlaces.remove(saved);
    if (!mounted) return;
    setState(() {
      _saved = list;
      _startItems = _startItems.where((i) => i.saved != saved).toList();
      _endItems = _endItems.where((i) => i.saved != saved).toList();
    });
  }

  /// "Salva" nella scheda del luogo.
  Future<void> _savePlace() async {
    final place = _selectedPlace;
    if (place == null) return;
    final choice = await showSavePlaceSheet(
      context,
      placeName: formatPlace(place).title,
      current: _savedPlaces.savedAs(place),
      home: _savedPlaces.home,
      work: _savedPlaces.work,
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case SaveAs(:final kind, :final label):
        final list = await _savedPlaces.save(place, kind, label: label);
        if (!mounted) return;
        setState(() => _saved = list);
        final savedAs = list.first.label;
        _showSnack(
          'Salvato come «$savedAs». Lo trovi toccando la casella di ricerca.',
          iconColor: AppColors.of(context).success,
          icon: Icons.check_circle_rounded,
        );
      case RemoveSaved(:final saved):
        await _removeSaved(saved);
        if (!mounted) return;
        _showSnack(
          '«${saved.label}» tolto dai salvati.',
          icon: Icons.bookmark_remove_outlined,
        );
    }
  }

  Future<void> _removeRecent(Map<String, dynamic> place) async {
    final recents = await _recentPlaces.remove(place);
    if (!mounted) return;
    setState(() {
      _recents = recents;
      _startItems = _startItems
          .where(
            (i) =>
                !i.isRecent || !RecentPlacesService.isSamePlace(i.place, place),
          )
          .toList();
      _endItems = _endItems
          .where(
            (i) =>
                !i.isRecent || !RecentPlacesService.isSamePlace(i.place, place),
          )
          .toList();
    });
  }

  /// Passa alle indicazioni. Come in Google Maps la partenza è la tua
  /// posizione, se nota, e il percorso si calcola subito; altrimenti il
  /// cursore va sul campo che manca.
  void _openDirections() {
    _geocodingService.cancelSearch();
    final location = _userLocation;
    setState(() {
      _stage = SearchPhase.directions;
      _isSearchExpanded = true;
      _endItems = [];
      _noResultsEnd = null;
      if (_startPoint == null && location != null) {
        _setPoint(true, location, 'La tua posizione');
      }
      _applyEntrance();
    });
    if (_startPoint != null && _endPoint != null) {
      _calculateRoute();
    } else if (_endPoint == null) {
      _endFocus.requestFocus();
    } else {
      _startFocus.requestFocus();
    }
  }

  /// Chiude le indicazioni: si torna alla scheda del luogo (o alla ricerca)
  /// e la partenza e i percorsi vengono tolti.
  void _closeDirections() {
    _geocodingService.cancelSearch();
    FocusScope.of(context).unfocus();
    setState(() {
      _stage = _endPoint != null && _selectedPlace != null
          ? SearchPhase.place
          : SearchPhase.search;
      // Nella scheda il segnaposto torna sul luogo, non sull'ingresso.
      if (_stage == SearchPhase.place) {
        _endPoint = _destinationPlacePoint ?? _endPoint;
      }
      _isSearchExpanded = true;
      _startController.clear();
      _startItems = [];
      _noResultsStart = null;
      _startPoint = null;
      _endItems = [];
      _isCalculating = false;
      _routes = [];
      _routePoints = [];
      _selectedRouteIndex = 0;
      _stops = [];
      _along = {};
    });
    final end = _endPoint;
    if (end != null) _animateCamera(end, 17);
  }

  /// Chiude la scheda del luogo e torna alla casella di ricerca vuota.
  void _closePlace() {
    _geocodingService.cancelSearch();
    FocusScope.of(context).unfocus();
    setState(() {
      _stage = SearchPhase.search;
      _selectedPlace = null;
      _endPoint = null;
      _endController.clear();
      _endItems = [];
      _noResultsEnd = null;
      _clearAccessibility();
    });
  }

  void _setPoint(bool isStart, LatLng point, String text) {
    if (isStart) {
      _startPoint = point;
      _startController.text = text;
      _startItems = [];
      _noResultsStart = null;
    } else {
      _endPoint = point;
      _endController.text = text;
      _endItems = [];
      _noResultsEnd = null;
      _clearAccessibility();
    }
  }

  // --- Accessibilità e ingressi della destinazione ------------------------

  /// Da chiamare dentro setState: dimentica l'accessibilità della
  /// destinazione precedente e ignora le risposte ancora in arrivo.
  void _clearAccessibility() {
    _accessibilityRequest++;
    _placeAccessibility = null;
    _isLoadingAccessibility = false;
    _destinationPlacePoint = null;
  }

  /// Legge da OpenStreetMap accessibilità e ingressi della destinazione,
  /// come le voci "Accessible entrance" della scheda di Google Maps.
  void _loadAccessibility(Map<String, dynamic> place, LatLng point) {
    final request = ++_accessibilityRequest;
    final supported = PlaceAccessibilityService.supports(place);
    _loadEntranceSummary(point);
    setState(() {
      _destinationPlacePoint = point;
      _placeAccessibility = null;
      _isLoadingAccessibility = supported;
    });
    if (!supported) return;
    _accessibilityService.load(place, point).then((info) {
      if (!mounted || request != _accessibilityRequest) return;
      var moved = false;
      setState(() {
        _placeAccessibility = info;
        _isLoadingAccessibility = false;
        if (_stage == SearchPhase.directions) moved = _applyEntrance();
      });
      if (moved && _startPoint != null && !_isNavigating) _calculateRoute();
    });
  }

  /// Le risposte "Com'era l'ingresso?" di chi è già arrivato a [point].
  void _loadEntranceSummary(LatLng point) {
    final request = ++_entranceRequest;
    _entranceSummary = const EntranceSummary();
    _entranceService?.near(point).then((summary) {
      if (!mounted || request != _entranceRequest) return;
      setState(() => _entranceSummary = summary);
    });
  }

  /// Da chiamare dentro setState: se c'è un ingresso accessibile e l'arrivo
  /// è ancora il punto del luogo, l'arrivo diventa l'ingresso.
  bool _applyEntrance() {
    final entrance = _placeAccessibility?.bestEntrance;
    final placePoint = _destinationPlacePoint;
    if (entrance == null || placePoint == null || _endPoint != placePoint) {
      return false;
    }
    _endPoint = entrance.position;
    return true;
  }

  /// Toccando un ingresso sulla mappa il percorso arriva lì.
  void _chooseEntrance(PlaceEntrance entrance) {
    setState(() => _endPoint = entrance.position);
    if (_stage != SearchPhase.directions) {
      _openDirections();
    } else if (_startPoint != null) {
      _calculateRoute();
    }
  }

  void _clearPoint({required bool isStart}) {
    _geocodingService.cancelSearch();
    setState(() {
      if (isStart) {
        _startController.clear();
        _startItems = [];
        _noResultsStart = null;
        _startPoint = null;
      } else {
        _endController.clear();
        _endItems = [];
        _noResultsEnd = null;
        _endPoint = null;
        _clearAccessibility();
        if (_stage == SearchPhase.place) {
          _stage = SearchPhase.search;
          _selectedPlace = null;
        }
      }
      _routePoints = [];
      _isCalculating = false;
      _routes = [];
      _isSearchExpanded = true;
    });
    // Come in Google Maps la "x" lascia il cursore nel campo, con le
    // ricerche recenti sotto.
    (isStart ? _startFocus : _endFocus).requestFocus();
  }

  void _swapPoints() {
    _geocodingService.cancelSearch();
    setState(() {
      final start = _startPoint;
      _startPoint = _endPoint;
      _endPoint = start;
      final startText = _startController.text;
      _startController.text = _endController.text;
      _endController.text = startText;
      _startItems = [];
      _endItems = [];
      _noResultsStart = null;
      _noResultsEnd = null;
      _clearAccessibility();
      // Al contrario le tappe si incontrano nell'ordine inverso.
      _stops = _stops.reversed.toList();
    });
    if (_startPoint != null && _endPoint != null) _calculateRoute();
  }

  void _setTravelMode(TravelMode mode) {
    if (mode == _travelMode) return;
    setState(() => _travelMode = mode);
    if (_startPoint != null && _endPoint != null) _calculateRoute();
  }

  /// Mette nel campo il testo copiato e lo cerca subito.
  Future<void> _pasteAddress({required bool isStart}) async {
    String? text;
    try {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } catch (_) {
      text = null;
    }
    if (!mounted) return;
    // Solo la prima riga: un indirizzo copiato da un messaggio basta.
    final pasted = (text ?? '').trim().split('\n').first.trim();
    if (pasted.isEmpty) {
      _showError(
        'Negli appunti non c\'è un testo da incollare.',
        Icons.content_paste_off_rounded,
      );
      return;
    }
    final value = pasted.length > 150 ? pasted.substring(0, 150) : pasted;
    final controller = isStart ? _startController : _endController;
    controller.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    (isStart ? _startFocus : _endFocus).requestFocus();
    _onSearchChanged(value, isStart);
  }

  // --- Scegli sulla mappa -------------------------------------------------

  void _chooseOnMap({required bool isStart}) {
    _geocodingService.cancelSearch();
    FocusScope.of(context).unfocus();
    final current = isStart ? _startPoint : _endPoint;
    setState(() => _choosingOnMapFor = isStart);
    if (current != null) _animateCamera(current, 17);
  }

  Future<void> _confirmChooseOnMap() async {
    final isStart = _choosingOnMapFor;
    if (isStart == null) return;
    final point = _mapController.camera.center;
    setState(() {
      _choosingOnMapFor = null;
      _setPoint(isStart, point, 'Punto sulla mappa');
    });
    _mapAnnouncer.announceNow(
      isStart ? 'Partenza scelta sulla mappa' : 'Arrivo scelto sulla mappa',
    );
    if (_startPoint != null && _endPoint != null) {
      _calculateRoute();
    } else {
      (isStart ? _endFocus : _startFocus).requestFocus();
    }
    final address = await _geocodingService.reverse(point);
    if (!mounted || address == null || address.isEmpty) return;
    // Il punto potrebbe essere già cambiato nel frattempo.
    if ((isStart ? _startPoint : _endPoint) != point) return;
    setState(
      () => (isStart ? _startController : _endController).text = address,
    );
    _mapAnnouncer.announceNow(
      endpointAnnouncement(isStart: isStart, name: address),
    );
  }

  // --- Scheda del luogo ---------------------------------------------------

  /// "Avvia" della scheda: percorso dalla tua posizione e navigazione subito.
  /// "Riprendi": percorso dalla posizione attuale alla destinazione salvata,
  /// con lo stesso mezzo, e navigazione subito.
  Future<void> _resumeTrip() async {
    final trip = _pendingTrip;
    if (trip == null) return;
    setState(() {
      _pendingTrip = null;
      _travelMode = trip.mode;
      _stage = SearchPhase.directions;
      _selectedPlace = null;
      _setPoint(false, trip.destination, trip.label);
    });
    if (_userLocation == null) await _locateUser(showErrors: true);
    if (!mounted) return;
    final location = _userLocation;
    if (location == null) {
      _openDirections();
      return;
    }
    setState(() => _setPoint(true, location, 'La tua posizione'));
    await _calculateRoute(startNavigation: true);
  }

  void _dismissTrip() {
    setState(() => _pendingTrip = null);
    unawaited(_tripResume.clear());
  }

  Future<void> _startFromPlace() async {
    if (_userLocation == null) await _locateUser(showErrors: true);
    if (!mounted) return;
    final location = _userLocation;
    if (location == null) {
      // Senza posizione si sceglie la partenza a mano.
      _openDirections();
      return;
    }
    setState(() {
      _stage = SearchPhase.directions;
      _setPoint(true, location, 'La tua posizione');
      _applyEntrance();
    });
    await _calculateRoute(startNavigation: true);
  }

  Future<void> _sharePlace() async {
    final point = _endPoint;
    final place = _selectedPlace;
    if (point == null || place == null) return;
    final lat = point.latitude.toStringAsFixed(6);
    final lon = point.longitude.toStringAsFixed(6);
    final text =
        '${_fieldText(place)}\n'
        'https://www.openstreetmap.org/?mlat=$lat&mlon=$lon#map=18/$lat/$lon';
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (!mounted) return;
      _showSnack(
        'Link del luogo copiato negli appunti.',
        iconColor: AppColors.of(context).success,
        icon: Icons.check_circle_rounded,
      );
    } catch (_) {
      if (!mounted) return;
      _showError(
        'Non è stato possibile copiare il link.',
        Icons.error_outline_rounded,
      );
    }
  }

  int _obstaclesNear(LatLng point, {double radius = 150}) => _obstacles
      .where((o) => haversineDistance(o.position, point) <= radius)
      .length;

  // --- Percorsi ------------------------------------------------------------

  Future<void> _calculateRoute({bool startNavigation = false}) async {
    final start = _startPoint;
    final end = _endPoint;
    final mode = _travelMode;
    if (start == null || end == null) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _isCalculating = true;
      _routes = [];
      _along = {};
    });
    try {
      final routes = await _getRoutes(start, end, mode);
      // Traffico in tempo reale sulle strade principali del tragitto: avvisa
      // e, a parità quasi di tempo, preferisce il percorso più tranquillo.
      if (mode == TravelMode.walking || mode == TravelMode.wheelchair) {
        await _trafficService.annotate(
          routes,
          walking: mode == TravelMode.walking,
        );
        // Cantieri e chiusure di adesso (HERE, solo con un account).
        await _hereService.annotateIncidents(routes);
      }
      if (!mounted ||
          _startPoint != start ||
          _endPoint != end ||
          _travelMode != mode) {
        return;
      }
      setState(() {
        _routes = routes;
        _selectedRouteIndex = 0;
        _routePoints = routes.isNotEmpty ? routes.first.points : [];
        _isCalculating = false;
        _isSearchExpanded = routes.isEmpty;
      });
      // Prima dell'inquadratura: la mappa che si ferma non lo copre.
      if (!startNavigation) {
        _mapAnnouncer.announceNow(
          routesReadyAnnouncement(
            count: routes.length,
            firstDistance: routes.isEmpty ? 0 : routes.first.distance,
            firstObstacles: routes.isEmpty ? 0 : routes.first.obstacleCount,
          ),
        );
      }
      _fitRoute();
      if (routes.isEmpty && mode == TravelMode.transit) {
        _showSnack(
          'Nessun collegamento con i mezzi pubblici trovato. Transitous non '
          'copre ancora tutte le aziende di trasporto (a Brescia per ora solo '
          'i treni).',
          icon: Icons.directions_transit_rounded,
        );
      }
      unawaited(_loadWeather(start));
      // Cordoli da salire e da scendere oltre i limiti scelti (in auto solo
      // nel tratto dopo il parcheggio): arrivano dopo, senza far aspettare i
      // percorsi.
      if (mode == TravelMode.wheelchair || mode == TravelMode.car) {
        unawaited(_annotateKerbs(routes, start, end, mode));
      }
      if (routes.isNotEmpty && routes.first.ignoresPreferences) {
        _showSnack(
          // A piedi l'unica opzione che cambia il percorso è «Evita scale».
          mode == TravelMode.walking
              ? '$kStepsNotAvoidedText Controlla prima di partire.'
              : 'Nessun percorso rispetta tutte le tue opzioni: ti mostro il '
                    'migliore senza limiti. Controlla le difficoltà nella '
                    'scheda.',
          icon: Icons.warning_amber_rounded,
        );
      }
      if (startNavigation) _startNavigation();
    } catch (error) {
      if (!mounted ||
          _startPoint != start ||
          _endPoint != end ||
          _travelMode != mode) {
        return;
      }
      setState(() => _isCalculating = false);
      _showError(
        error is TransitException
            ? error.message
            : 'Non è stato possibile calcolare il percorso. Riprova.',
        Icons.error_outline_rounded,
      );
    }
  }

  /// Aggiunge ai percorsi mostrati l'avviso sui cordoli quando arriva da
  /// Overpass; «Consigliato» ed etichette si aggiornano senza riordinare.
  /// Se nel frattempo sono cambiati partenza, arrivo, mezzo o percorsi, non
  /// si ridisegna nulla. Se è cambiata solo la velocità (copie con
  /// [RouteOption.withPace], forse riordinate), gli avvisi passano alle
  /// copie con gli stessi punti e le etichette si rifanno sull'ordine
  /// mostrato ([KerbService.copyWarnings]).
  Future<void> _annotateKerbs(
    List<RouteOption> routes,
    LatLng start,
    LatLng end,
    TravelMode mode,
  ) async {
    try {
      final changed = await _kerbService.annotate(routes, _routePrefs);
      if (!changed ||
          !mounted ||
          _startPoint != start ||
          _endPoint != end ||
          _travelMode != mode) {
        return;
      }
      final shown = _routes;
      if (!identical(shown, routes) && !_sameRoutes(shown, routes)) return;
      setState(() {
        if (identical(shown, routes)) return;
        // Copie (per esempio con un'altra velocità), forse in un altro
        // ordine: gli avvisi passano per punti e le etichette si rifanno
        // sull'ordine mostrato.
        KerbService.copyWarnings(shown, routes);
      });
    } catch (_) {
      // I cordoli sono un avviso in più: senza, i percorsi restano come
      // sono.
    }
  }

  /// Gli stessi percorsi, anche se copiati (per esempio con un'altra
  /// velocità) e riordinati per costo: per ognuno di [a] uno di [b] con gli
  /// stessi punti e lo stesso servizio.
  static bool _sameRoutes(List<RouteOption> a, List<RouteOption> b) {
    if (a.length != b.length) return false;
    for (final route in a) {
      if (!b.any(
        (other) =>
            identical(other.points, route.points) &&
            other.provider == route.provider,
      )) {
        return false;
      }
    }
    return true;
  }

  /// Percorsi con il mezzo scelto. In auto cerca prima i parcheggi per
  /// disabili vicino alla destinazione; durante la navigazione resta sul
  /// parcheggio scelto e, una volta lasciata l'auto, prosegue in sedia a
  /// rotelle.
  Future<List<RouteOption>> _getRoutes(
    LatLng from,
    LatLng to,
    TravelMode mode, {
    bool duringNavigation = false,
  }) async {
    if (mode == TravelMode.transit) {
      if (_stops.isNotEmpty && !duringNavigation) {
        _showSnack(
          'Con i mezzi pubblici le tappe intermedie non si possono usare: '
          'calcolo il viaggio diretto.',
          icon: Icons.info_outline_rounded,
        );
      }
      return _transitService.plan(from, to, obstacles: _obstacles);
    }
    if (mode != TravelMode.car) {
      return _routingService.getRoutes(
        from,
        to,
        _obstacles,
        mode: mode,
        via: [for (final stop in _stops) stop.position],
        preferences: _routePrefs,
      );
    }
    if (duringNavigation) {
      if (_passedParking) {
        return _routingService.getRoutes(
          from,
          to,
          _obstacles,
          mode: TravelMode.wheelchair,
          preferences: _routePrefs,
        );
      }
      final current = _routes.isEmpty
          ? null
          : _routes[_selectedRouteIndex].parking;
      if (current != null) {
        return _routingService.getCarRoutes(
          from,
          to,
          _obstacles,
          parkings: [current],
          preferences: _routePrefs,
        );
      }
    }
    final parkings =
        await _parkingService.near(to) ?? const <DisabledParking>[];
    return _routingService.getCarRoutes(
      from,
      to,
      _obstacles,
      parkings: parkings,
      preferences: _routePrefs,
    );
  }

  // --- Parcheggi per disabili sulla mappa ---------------------------------

  void _toggleParkingLayer() {
    final show = !_showParkingLayer;
    setState(() {
      _showParkingLayer = show;
      if (!show) {
        _layerParkings = [];
        _isLoadingParkings = false;
        _parkingRequest++;
      }
    });
    if (show) {
      if (_mapController.camera.zoom < _parkingMinZoom) {
        _showSnack(
          'Avvicina la mappa per vedere i parcheggi per disabili.',
          icon: Icons.zoom_in_rounded,
        );
      }
      _refreshParkings();
    }
  }

  void _onMapMoved() {
    if (!_showParkingLayer) return;
    _parkingDebounce?.cancel();
    _parkingDebounce = Timer(
      const Duration(milliseconds: 700),
      _refreshParkings,
    );
  }

  Future<void> _refreshParkings() async {
    if (!_showParkingLayer || !mounted) return;
    final camera = _mapController.camera;
    if (camera.zoom < _parkingMinZoom) return;
    final bounds = camera.visibleBounds;
    final request = ++_parkingRequest;
    setState(() => _isLoadingParkings = true);
    final found = await _parkingService.inBounds(
      bounds.southWest,
      bounds.northEast,
    );
    if (!mounted || request != _parkingRequest) return;
    setState(() {
      _isLoadingParkings = false;
      if (found != null) _layerParkings = found;
    });
    if (found == null) {
      _showError(
        'Non è stato possibile caricare i parcheggi. Riprova tra poco.',
        Icons.cloud_off_rounded,
      );
    } else if (found.isEmpty) {
      _showSnack(
        'In questa zona OpenStreetMap non segna parcheggi per disabili.',
        icon: Icons.local_parking_rounded,
      );
    }
  }

  void _openParking(DisabledParking parking) {
    final colors = AppColors.of(context);
    showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: AppMotion.routeStyle(context),
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const ParkingMarker(label: 'Parcheggio per disabili'),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Parcheggio per disabili',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(parking.summary),
              if (_userLocation != null) ...[
                const SizedBox(height: 4),
                Text(
                  'A ${_formatMeters(haversineDistance(_userLocation!, parking.position))} da te',
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: colors.textSecondary),
                ),
              ],
              const SizedBox(height: 6),
              Text(
                'Dati di OpenStreetMap: controlla sul posto i cartelli e '
                'gli orari.',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors.textTertiary),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  icon: const Icon(Icons.directions_car_rounded),
                  label: const Text('Indicazioni in auto'),
                  onPressed: () {
                    Navigator.of(context).pop();
                    _directionsToParking(parking);
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _formatMeters(double meters) => meters >= 1000
      ? '${(meters / 1000).toStringAsFixed(1).replaceAll('.', ',')} km'
      : '${meters.round()} m';

  void _directionsToParking(DisabledParking parking) {
    setState(() {
      _travelMode = TravelMode.car;
      _selectedPlace = null;
      _stops = [];
      _setPoint(
        false,
        parking.position,
        parking.name ?? 'Parcheggio per disabili',
      );
    });
    _openDirections();
  }

  /// "Opzioni del percorso" nella scheda dei percorsi.
  Future<void> _openRoutePreferences() async {
    final chosen = await showRoutePreferencesSheet(
      context,
      _routePrefs,
      showWheelchairOptions: _travelMode == TravelMode.wheelchair,
      showWalkingOptions: _travelMode == TravelMode.walking,
    );
    if (chosen == null || !mounted) return;
    final before = _routePrefs;
    setState(() => _routePrefs = chosen);
    unawaited(chosen.save());
    if (_routes.isEmpty) return;
    final newRoute = switch (_travelMode) {
      // Anche in auto: il tratto dopo il parcheggio è in sedia a rotelle.
      // Le restrizioni della carrozzina includono «Ostacoli che non posso
      // superare».
      TravelMode.wheelchair || TravelMode.car =>
        !chosen.sameWheelchairRestrictions(before),
      TravelMode.walking => chosen.avoidStepsOnFoot != before.avoidStepsOnFoot,
      TravelMode.transit => false,
    };
    if (newRoute) {
      // Pendenze, cordoli, larghezza, fondo, ostacoli da evitare o scale
      // diversi: serve un nuovo percorso.
      await _calculateRoute();
    } else if (chosen.pace != before.pace) {
      // Cambia solo la velocità: si correggono i tempi e, in sedia a rotelle
      // e in auto, l'ordine per costo; resta scelto lo stesso percorso.
      final ratio = chosen.pace.factor / before.pace.factor;
      final (paced, selected) = RoutingService.withPaceRanked(
        _routes,
        ratio,
        mode: _travelMode,
        selected: _selectedRouteIndex,
      );
      setState(() {
        _routes = paced;
        _selectedRouteIndex = selected < 0 ? 0 : selected;
        _routePoints = _routes[_selectedRouteIndex].points;
      });
    }
  }

  /// "Elenco indicazioni" del percorso scelto.
  void _showRouteSteps() {
    if (_routes.isEmpty) return;
    showRouteStepsSheet(
      context,
      _routes[_selectedRouteIndex],
      language: _voiceLanguage,
    );
  }

  /// Riassunto delle opzioni scelte, se diverse da quelle predefinite.
  String? get _routePrefsSummary {
    final prefs = _routePrefs;
    if (_travelMode != TravelMode.wheelchair) {
      final parts = [
        if (_travelMode == TravelMode.walking && prefs.avoidStepsOnFoot)
          'evita scale',
        if (prefs.pace != TravelPace.normal)
          'velocità ${prefs.pace.label.toLowerCase()}',
      ];
      if (parts.isEmpty) return null;
      final text = parts.join(' · ');
      return '${text[0].toUpperCase()}${text.substring(1)}';
    }
    if (prefs.hasDefaultRestrictions &&
        prefs.hasDefaultBlocking &&
        prefs.pace == TravelPace.normal) {
      return null;
    }
    return 'Opzioni: ${prefs.summary}';
  }

  void _selectRoute(int index) {
    if (index < 0 || index >= _routes.length) return;
    setState(() {
      _selectedRouteIndex = index;
      _routePoints = _routes[index].points;
      _along = {};
    });
    _fitRoute();
  }

  Future<void> _loadWeather(LatLng position) async {
    final warning = await _weatherService.warningFor(position);
    if (!mounted || _startPoint != position) return;
    setState(() => _weatherWarning = warning);
  }

  /// "Cerca lungo il percorso" di Google Maps: bagni accessibili, panchine
  /// e fontanelle vicino al percorso scelto. Toccando di nuovo una categoria
  /// già cercata i suoi segnaposto spariscono.
  Future<void> _searchAlong(AlongRouteCategory category) async {
    if (_routes.isEmpty) return;
    if (_along.containsKey(category)) {
      setState(() => _along = {..._along}..remove(category));
      return;
    }
    final route = _routes[_selectedRouteIndex];
    setState(() => _alongLoading.add(category));
    final places = await _alongRouteService.search(category, route.points);
    if (!mounted) return;
    setState(() {
      _alongLoading.remove(category);
      // Il percorso potrebbe essere cambiato nel frattempo.
      if (places != null &&
          _routes.contains(route) &&
          _routes[_selectedRouteIndex] == route) {
        _along = {..._along, category: places};
      }
    });
    if (places == null) {
      _showError(
        'Ricerca lungo il percorso non disponibile in questo momento. Riprova.',
        Icons.error_outline_rounded,
      );
    } else if (places.isEmpty) {
      _showSnack(
        'Nessun risultato per ${category.plural} su OpenStreetMap lungo il '
        'percorso.',
        icon: alongRouteIcon(category),
      );
    }
  }

  /// Scheda del luogo lungo il percorso con "Aggiungi come tappa".
  Future<void> _openAlongPlace(AlongRoutePlace place) async {
    final already = _stops.any((s) => s.position == place.position);
    final String? reason = _isNavigating
        ? 'Le tappe si aggiungono prima di avviare la navigazione.'
        : already
        ? 'È già una tappa del percorso.'
        : _stops.length >= _maxStops
        ? 'Puoi aggiungere al massimo $_maxStops tappe.'
        : null;
    final add = await showAlongPlaceSheet(
      context,
      place,
      canAddStop: reason == null,
      reason: reason,
    );
    if (add != true || !mounted) return;
    setState(
      () =>
          _stops = [..._stops, place]
            ..sort((a, b) => a.metersFromStart.compareTo(b.metersFromStart)),
    );
    _calculateRoute();
  }

  void _removeStop(int index) {
    if (index < 0 || index >= _stops.length) return;
    setState(() => _stops = [..._stops]..removeAt(index));
    if (_startPoint != null && _endPoint != null) _calculateRoute();
  }

  void _closeRoutes() {
    setState(() {
      _along = {};
      _stops = [];
      _routes = [];
      _routePoints = [];
      _selectedRouteIndex = 0;
      _isSearchExpanded = true;
    });
  }

  void _fitRoute() {
    if (_routePoints.isEmpty) return;
    final points = List<LatLng>.of(_routePoints);
    if (_startPoint != null) points.add(_startPoint!);
    if (_endPoint != null) points.add(_endPoint!);
    // In basso c'è la scheda dei percorsi: il tragitto va nello spazio
    // libero sopra, senza superare metà schermo sui telefoni piccoli.
    final height = MediaQuery.sizeOf(context).height;
    final bottom = math.min(_routeSheetHeight + 110, height * 0.62);
    final top = math.min(200.0, height * 0.25);
    _animateFit(
      CameraFit.bounds(
        bounds: LatLngBounds.fromPoints(points),
        padding: EdgeInsets.fromLTRB(48, top, 48, bottom),
      ),
    );
  }

  /// Centra la mappa sul tratto peggiore del percorso scelto (N°64), con
  /// lo stesso spazio per la scheda di [_fitRoute], e lo annuncia al
  /// lettore di schermo.
  void _showWorstStretch() {
    if (_routes.isEmpty) return;
    final route = _routes[_selectedRouteIndex.clamp(0, _routes.length - 1)];
    final accessibility = route.accessibility;
    final stretch = accessibility?.stretch;
    if (accessibility == null || stretch == null) return;
    final height = MediaQuery.sizeOf(context).height;
    final bottom = math.min(_routeSheetHeight + 110, height * 0.62);
    final top = math.min(200.0, height * 0.25);
    _animateFit(
      CameraFit.bounds(
        bounds: LatLngBounds.fromPoints([...stretch.points, stretch.center]),
        padding: EdgeInsets.fromLTRB(48, top, 48, bottom),
        maxZoom: 18,
      ),
    );
    _mapAnnouncer.announceNow(
      worstStretchAnnouncement(
        worst: accessibility.worst,
        reason: stretch.reason.label,
        along: stretch.along,
      ),
    );
  }

  /// "Potrebbe essere chiuso quando arrivi", con gli orari della
  /// destinazione presi da OpenStreetMap.
  String? get _arrivalWarning {
    if (_routes.isEmpty) return null;
    final route = _routes[_selectedRouteIndex.clamp(0, _routes.length - 1)];
    return arrivalOpeningWarning(
      _placeAccessibility?.openingHours,
      DateTime.now().add(Duration(seconds: route.duration.round())),
    );
  }

  /// Altezza stimata della scheda dei percorsi.
  double get _routeSheetHeight =>
      404 +
      (_arrivalWarning == null ? 0 : 22) +
      (_routePrefsSummary == null ? 0 : 18) +
      (_routes.isNotEmpty &&
              _routes[_selectedRouteIndex.clamp(0, _routes.length - 1)]
                  .ignoresPreferences
          ? 22
          : 0) +
      _selectedRouteWarningsHeight +
      _routeScoreExtrasHeight +
      (_stops.isEmpty ? 0 : 44) +
      (_weatherWarning == null ? 0 : 36) +
      _transitInfoHeight;

  /// La riga «+4 min per evitare…» e il chip del tratto peggiore (che può
  /// andare a capo nella riga dei pulsanti), se ci sono.
  double get _routeScoreExtrasHeight {
    if (_routes.isEmpty) return 0;
    final route = _routes[_selectedRouteIndex.clamp(0, _routes.length - 1)];
    if (route.usesTransit) return 0;
    var height = 0.0;
    if (route.dataLevel != null && costExplanation(route, _routes) != null) {
      height += 22;
    }
    if ((route.accessibility?.worst ?? 100) < 100) height += 40;
    return height;
  }

  /// Con i mezzi pubblici, l'elenco dei mezzi, l'avviso e il link alle fonti
  /// sotto le schede.
  double get _transitInfoHeight {
    if (_routes.isEmpty) return 0;
    final route = _routes[_selectedRouteIndex.clamp(0, _routes.length - 1)];
    if (!route.usesTransit) return 0;
    final rides = route.transitLegs.where((l) => !l.isWalk).length;
    return 64.0 + 34 * rides;
  }

  // --- Navigazione ---------------------------------------------------------

  void _startNavigation() {
    if (_routes.isEmpty) return;
    final route = _routes[_selectedRouteIndex];
    if (route.steps.isEmpty) {
      _showError(
        'Questo percorso non contiene indicazioni passo-passo.',
        Icons.directions_walk_rounded,
      );
      return;
    }
    setState(() {
      _isNavigating = true;
      _passedParking = false;
      _navigationFirstStep = route.steps.first;
      _navigationGpsFailed = false;
      _askedObstacleIds.clear();
      _announcedObstacleIds.clear();
      _arrivalHandled = false;
      _closeArrivalPromptInState();
      _lastOnRoutePoint = null;
      _deviationAsked = false;
      _closeDeviationPromptInState();
      _knownObstacleIds
        ..clear()
        ..addAll(_documentIds(_alertableObstacles(_obstacles)));
      _clearRouteAlert();
    });
    // In navigazione parla la guida vocale: niente annunci della mappa.
    _mapAnnouncer.cancel();
    _keepScreenOn(true);
    _gpsSignalLost = false;
    _restartGpsWatchdog();
    // L'avviso meteo si dice una volta, alla partenza.
    final weather = _weatherWarning;
    if (weather != null && _voiceLanguage == 'it') {
      _ttsService.speak(weather, _voiceLanguage);
    }
    final destination = _endPoint;
    if (destination != null) {
      _pendingTrip = null;
      unawaited(
        _tripResume.save(
          PendingTrip(
            destination: destination,
            label: _endController.text.isEmpty
                ? 'destinazione'
                : _endController.text,
            mode: _travelMode,
            startedAt: DateTime.now(),
          ),
        ),
      );
    }
    _navigationSubscription?.cancel();
    _navigationSubscription = _navigationService.updates.listen(
      _onNavigationUpdate,
      onError: (Object _) {
        if (!mounted || !_isNavigating) return;
        setState(() => _navigationGpsFailed = true);
      },
    );
    _followRoute(route);
  }

  /// Segue [route] da capo: ricomincia anche gli annunci vocali.
  void _followRoute(RouteOption route) {
    _voiceGuidance.reset();
    _navigationService.start(route);
  }

  // --- Bussola e mappa orientata ----------------------------------------

  void _onCompassHeading(double raw) {
    final heading = _headingSmoother.add(raw);
    final now = DateTime.now();
    final previous = _deviceHeading;
    // Al massimo dieci aggiornamenti al secondo, e solo se cambia davvero.
    if (previous != null &&
        (now.difference(_lastHeadingUpdate) <
                const Duration(milliseconds: 100) ||
            angleDifference(previous, heading).abs() < 2)) {
      return;
    }
    _lastHeadingUpdate = now;
    if (!mounted) return;
    setState(() => _deviceHeading = heading);
    if (_headingUp && !_isNavigating) _applyMapRotation();
  }

  /// Direzione da tenere in alto: in navigazione quella del percorso (più
  /// stabile della bussola, che risente di ferro e magneti), altrimenti
  /// quella del telefono.
  double? get _upHeading {
    if (_isNavigating) {
      final at =
          _navigationUpdate?.snappedPosition ?? _navigationUpdate?.position;
      final routeHeading = at == null ? null : routeBearingAt(_routePoints, at);
      return routeHeading ?? _deviceHeading;
    }
    return _deviceHeading;
  }

  /// Direzione del cono sul pallino: la bussola o, senza, il verso del
  /// percorso durante la navigazione.
  double? get _coneHeading =>
      _deviceHeading ?? (_isNavigating ? _upHeading : null);

  void _applyMapRotation({LatLng? center, double? zoom}) {
    final up = _headingUp ? _upHeading : null;
    final target = up == null ? 0.0 : -up;
    final turn = angleDifference(_mapRotation, target).abs() >= 3;
    try {
      if (center != null) {
        // In navigazione la mappa segue la posizione: niente animazioni.
        _cameraAnimation?.stop();
        _mapController.moveAndRotate(
          center,
          zoom ?? _mapController.camera.zoom,
          turn ? target : _mapRotation,
        );
      } else if (turn) {
        _mapController.rotate(target);
      } else {
        return;
      }
      _mapRotation = _mapController.camera.rotation;
    } catch (_) {
      // La mappa non è ancora pronta.
    }
  }

  Future<void> _toggleHeadingUp() async {
    final enable = !_headingUp;
    // Se la bussola risponde già, il permesso c'è.
    if (enable && !_isNavigating && _deviceHeading == null) {
      final allowed = await _compass.requestPermission();
      if (!mounted) return;
      if (!allowed) {
        _showSnack(
          'Il browser non permette di leggere la bussola: la mappa resta '
          'con il nord in alto.',
          icon: Icons.explore_off_outlined,
        );
        return;
      }
      if (_deviceHeading == null) {
        _showSnack(
          'Gira un po\' il telefono: appena la bussola risponde la mappa si '
          'orienta nella tua direzione.',
          icon: Icons.explore_outlined,
        );
      }
    }
    setState(() => _headingUp = enable);
    if (enable) {
      _applyMapRotation();
    } else {
      _animateRotationTo(0);
    }
    // La rotazione gira intorno al centro: il percorso va rimesso in vista.
    if (_routes.isNotEmpty && !_isNavigating) _fitRoute();
    SharedPreferences.getInstance()
        .then((prefs) => prefs.setBool(_headingUpKey, enable))
        .catchError((_) => false);
  }

  void _onNavigationUpdate(NavigationUpdate update) {
    if (!mounted || !_isNavigating) return;
    final signalBack = _gpsSignalLost;
    setState(() {
      _navigationGpsFailed = false;
      _navigationUpdate = update;
      _userLocation = update.position;
      _userAccuracy = update.accuracy > 0 ? update.accuracy : null;
      _userFix.remember(
        PositionFix(update.position, update.accuracy, DateTime.now()),
      );
      _gpsSignalLost = false;
      // Arrivati al parcheggio si prosegue in sedia a rotelle.
      final parking = _routes.isEmpty
          ? null
          : _routes[_selectedRouteIndex].parking;
      if (parking != null &&
          haversineDistance(parking.position, update.position) <= 40) {
        _passedParking = true;
      }
      // Le tappe raggiunte non servono più a un eventuale ricalcolo.
      _stops = _stops
          .where((s) => haversineDistance(s.position, update.position) > 30)
          .toList();
    });
    _restartGpsWatchdog();
    // Senza rete si resta allo zoom delle tile salvate per il percorso.
    // Con "direzione in alto" la mappa gira nel verso del percorso.
    _applyMapRotation(
      center: update.position,
      zoom: _isOffline && _offlineRoute.hasSavedRoute
          ? OfflineRouteService.offlineZoom
          : 17.5,
    );
    if (signalBack) {
      _ttsService.speak(
        _voiceLanguage == 'it' ? 'Segnale GPS ritrovato' : 'GPS signal found',
        _voiceLanguage,
      );
    }

    // Gli annunci arrivano a tappe (prosegui, tra 100 metri, ora): prima
    // l'istruzione si ripeteva a ogni aggiornamento del GPS.
    final speech = _voiceGuidance.next(
      update,
      _voiceLanguage,
      brief: _ttsService.guidance == VoiceGuidanceMode.brief,
    );
    if (speech != null) _ttsService.speak(speech, _voiceLanguage);
    if (update.hasArrived) {
      unawaited(_tripResume.clear());
      _maybeAskAboutEntrance();
    }
    // Un avviso alla volta: se è appena stata detta una manovra, l'ostacolo
    // si annuncia al prossimo aggiornamento.
    if (speech == null) _maybeWarnObstacleAhead(update);
    _maybeAskAboutObstacle(update.position);
    if (_tripShare?.isSharing ?? false) {
      if (update.hasArrived) {
        _tripShare!.arrived(update.position);
        unawaited(_tripShare.finishAfterArrival());
        setState(() {});
      } else {
        final remaining = _remaining(update);
        _tripShare!.update(
          position: update.position,
          accuracy: update.accuracy,
          remainingMeters: remaining?.$1,
          remainingSeconds: remaining?.$2,
        );
      }
    }

    if (!update.isOffRoute && update.snappedPosition != null) {
      _lastOnRoutePoint = update.snappedPosition;
    }
    // Senza rete il ricalcolo non può riuscire: si segue la linea e si
    // ricalcola quando la rete torna.
    if (update.isOffRoute &&
        !_isRecalculating &&
        !_isOffline &&
        _endPoint != null) {
      final last = _lastRecalculation;
      // Un ricalcolo ogni 10 secondi al massimo: il servizio dei percorsi
      // ha un limite di richieste e il GPS può restare impreciso a lungo.
      if (last == null ||
          DateTime.now().difference(last) >= const Duration(seconds: 10)) {
        _lastRecalculation = DateTime.now();
        _recalculate(update.position, leftAt: _lastOnRoutePoint);
      }
    }
  }

  /// Avvisa a voce di un ostacolo segnalato sul percorso prima di
  /// arrivarci (circa 45 secondi prima, tra 35 e 80 m lungo il tracciato),
  /// una volta per ostacolo.
  void _maybeWarnObstacleAhead(NavigationUpdate update) {
    final tracker = _navigationService.tracker;
    if (tracker == null || update.hasArrived || update.isOffRoute) return;
    final along = tracker.totalLength - update.remainingDistance;
    // Tra due avvisi di ostacoli passano almeno 8 secondi.
    final last = _lastObstacleWarningAt;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(seconds: 8)) {
      return;
    }
    final ahead = obstacleAheadToAnnounce(
      tracker,
      along,
      _obstacles,
      _announcedObstacleIds,
      Backend.userId,
      maxAhead: aheadWarningDistance(update.speed),
    );
    if (ahead == null) return;
    _announcedObstacleIds.add(ahead.obstacle.id);
    _lastObstacleWarningAt = DateTime.now();
    final spoken = VoiceGuidance.spokenDistance(ahead.distance, _voiceLanguage);
    _ttsService.speak(
      _voiceLanguage == 'it'
          ? 'Attenzione, tra $spoken ostacolo segnalato: ${ahead.obstacle.type}'
          : 'Caution, reported obstacle in $spoken',
      _voiceLanguage,
    );
  }

  /// Come "GPS signal lost" di Google Maps: se la posizione non arriva da
  /// 30 secondi la si chiede direttamente. Il GPS manda aggiornamenti solo
  /// quando ci si sposta, quindi chi è fermo (a un semaforo, all'arrivo) non
  /// deve sentirsi dire che il segnale è perso: l'avviso parte solo se anche
  /// la richiesta diretta fallisce.
  void _restartGpsWatchdog() {
    _gpsWatchdog?.cancel();
    if (_navigationUpdate?.hasArrived ?? false) return;
    _gpsWatchdog = Timer(_gpsSilenceLimit, () async {
      if (!mounted || !_isNavigating || _gpsSignalLost) return;
      final check = await _locationService.getCurrentLocation();
      if (!mounted || !_isNavigating) return;
      if (check.position != null && !check.isApproximate) {
        _restartGpsWatchdog();
        return;
      }
      setState(() => _gpsSignalLost = true);
      _ttsService.speak(
        _voiceLanguage == 'it'
            ? 'Segnale GPS perso. Cerco la posizione.'
            : 'GPS signal lost. Searching.',
        _voiceLanguage,
      );
    });
  }

  /// Ricalcola il percorso da [from]. Con [leftAt], il punto in cui si è
  /// lasciato il percorso, chiede poi se la deviazione era per un ostacolo.
  Future<void> _recalculate(LatLng from, {LatLng? leftAt}) async {
    // Con i mezzi pubblici niente ricalcolo automatico: il viaggio dipende
    // dagli orari e Transitous chiede di fare poche richieste.
    if (_travelMode == TravelMode.transit) return;
    _isRecalculating = true;
    try {
      final routes = await _getRoutes(
        from,
        _endPoint!,
        _travelMode,
        duringNavigation: true,
      );
      if (mounted &&
          routes.isNotEmpty &&
          routes.first.steps.isNotEmpty &&
          _isNavigating) {
        setState(() {
          _routes = routes;
          _selectedRouteIndex = 0;
          _routePoints = routes.first.points;
        });
        _followRoute(routes.first);
        if (leftAt != null) _maybeAskAboutDeviation(leftAt);
      }
    } catch (_) {
      // Si riprova al prossimo aggiornamento di posizione.
    } finally {
      _isRecalculating = false;
    }
  }

  /// Durante la navigazione lo schermo resta acceso (dove il browser lo
  /// consente).
  void _keepScreenOn(bool enable) {
    unawaited(WakelockPlus.toggle(enable: enable).catchError((Object _) {}));
  }

  /// La rete è caduta o tornata.
  void _onConnectivity(bool online) {
    if (!mounted || _isOffline == !online) return;
    setState(() => _isOffline = !online);
    if (!_isNavigating) {
      _showSnack(
        online
            ? 'Connessione tornata.'
            : 'Sei senza rete: ricerche e nuovi percorsi non sono disponibili.',
        icon: online ? Icons.wifi_rounded : Icons.cloud_off_rounded,
      );
      return;
    }
    _ttsService.speak(
      online
          ? (_voiceLanguage == 'it' ? 'Connessione tornata' : 'Back online')
          : (_voiceLanguage == 'it'
                ? 'Sei senza rete. Continua a seguire il percorso.'
                : 'You are offline. Keep following the route.'),
      _voiceLanguage,
    );
    final update = _navigationUpdate;
    if (online &&
        update != null &&
        update.isOffRoute &&
        !_isRecalculating &&
        _endPoint != null) {
      _recalculate(update.position);
    }
  }

  /// "Salva per l'uso senza rete" nella scheda dei percorsi.
  Future<void> _saveRouteOffline() async {
    final points = _routePoints;
    if (points.isEmpty || _offlineProgress != null) return;
    setState(() => _offlineProgress = (0, 0));
    final result = await _offlineRoute.saveRoute(
      points,
      highDensity: isHighDensity(context),
      onProgress: (done, total) {
        if (mounted) setState(() => _offlineProgress = (done, total));
      },
    );
    if (!mounted) return;
    setState(() {
      _offlineProgress = null;
      if (result == OfflineSaveResult.saved ||
          result == OfflineSaveResult.partial) {
        _offlineSavedFor = points;
      }
    });
    final colors = AppColors.of(context);
    switch (result) {
      case OfflineSaveResult.saved:
        _showSnack(
          'Mappa del percorso salvata: se la rete cade resta visibile, e la '
          'navigazione continua.',
          iconColor: colors.success,
          icon: Icons.offline_pin_rounded,
        );
      case OfflineSaveResult.partial:
        _showSnack(
          'Mappa salvata in parte: senza rete potrebbe mancare qualche zona.',
          icon: Icons.offline_pin_outlined,
        );
      case OfflineSaveResult.tooLong:
        _showError(
          'Percorso troppo lungo da salvare: si salvano al massimo pochi '
          'chilometri.',
          Icons.info_outline_rounded,
        );
      case OfflineSaveResult.failed:
        _showError(
          'Non è stato possibile salvare la mappa. Controlla la connessione.',
          Icons.error_outline_rounded,
        );
    }
  }

  /// Metri e secondi che mancano all'arrivo, stimati dall'avanzamento.
  (double, double)? _remaining(NavigationUpdate? update) {
    if (_routes.isEmpty) return null;
    final route = _routes[_selectedRouteIndex.clamp(0, _routes.length - 1)];
    final left = 1 - (update?.progress ?? 0).clamp(0.0, 1.0);
    // Con i mezzi pubblici conta l'orario d'arrivo vero, attese comprese.
    final arrives = route.arrivalTime;
    if (route.usesTransit && arrives != null) {
      final seconds = arrives.difference(DateTime.now()).inSeconds;
      return (route.distance * left, seconds < 0 ? 0.0 : seconds.toDouble());
    }
    return (route.distance * left, route.duration * left);
  }

  /// "Condividi il viaggio" durante la navigazione, come "Share trip
  /// progress" di Google Maps.
  Future<void> _shareTrip() async {
    if (_tripShare?.isSharing ?? false) {
      final action = await showShareTripOptions(context);
      if (!mounted || action == null) return;
      if (action == ShareTripAction.copyLink) {
        await _copyTripLink(_tripShare!.activeId!);
      } else {
        await _tripShare!.stop();
        if (!mounted) return;
        setState(() {});
        _showSnack(
          'Condivisione interrotta: il link non mostra più la tua posizione.',
          icon: Icons.location_off_outlined,
        );
      }
      return;
    }
    final destination = _endPoint;
    final userId = Backend.userId;
    if (userId == null && _isGuest) {
      _askToSignIn();
      return;
    }
    if (destination == null || userId == null) return;
    final name = _endController.text.isEmpty
        ? 'destinazione'
        : _endController.text;
    if (!await showShareTripConsent(context, name) || !mounted) return;
    final position =
        _navigationUpdate?.position ?? _userLocation ?? _startPoint;
    if (position == null) {
      _showError(
        'Serve la tua posizione per condividere il viaggio.',
        Icons.location_disabled_rounded,
      );
      return;
    }
    final remaining = _remaining(_navigationUpdate);
    try {
      final id = await _tripShare!.start(
        userId: userId,
        position: position,
        accuracy: _userAccuracy ?? 0,
        destination: destination,
        destinationName: name,
        remainingMeters: remaining?.$1,
        remainingSeconds: remaining?.$2,
      );
      if (!mounted) return;
      setState(() {});
      await _copyTripLink(id);
    } catch (_) {
      if (!mounted) return;
      _showError(
        'Non è stato possibile condividere il viaggio. Riprova.',
        Icons.error_outline_rounded,
      );
    }
  }

  Future<void> _copyTripLink(String id) async {
    final link = TripShareService.linkFor(id, Uri.base).toString();
    try {
      await Clipboard.setData(ClipboardData(text: link));
      if (!mounted) return;
      _showSnack(
        'Link copiato: invialo a chi vuoi, per esempio su WhatsApp.',
        iconColor: AppColors.of(context).success,
        icon: Icons.check_circle_rounded,
      );
    } catch (_) {
      if (!mounted) return;
      _showSnack('Link del viaggio: $link', icon: Icons.link_rounded);
    }
  }

  void _stopNavigation() {
    _keepScreenOn(false);
    if (_tripShare?.isSharing ?? false) unawaited(_tripShare!.stop());
    unawaited(_tripResume.clear());
    _gpsWatchdog?.cancel();
    _gpsSignalLost = false;
    _ttsService.stop();
    _ttsService.reset();
    _navigationSubscription?.cancel();
    _navigationSubscription = null;
    _navigationService.stop();
    _verifyTimer?.cancel();
    setState(() {
      _isNavigating = false;
      _navigationUpdate = null;
      _navigationFirstStep = null;
      _verifyPrompt = null;
      _passPrompt = null;
      _closeDeviationPromptInState();
      _clearRouteAlert();
    });
    // Senza navigazione la mappa segue la bussola o torna con il nord in
    // alto.
    _applyMapRotation();
    _fitRoute();
  }

  // --- Posizione -----------------------------------------------------------

  Future<void> _locateUser({bool showErrors = false}) async {
    setState(() => _isLocatingUser = true);
    final result = await _locationService.getCurrentLocation();
    if (!mounted) return;
    setState(() => _isLocatingUser = false);
    final position = result.position;
    if (position != null &&
        !_userFix.accept(
          PositionFix(position, result.accuracy ?? 0, DateTime.now()),
        )) {
      // Resta la posizione precedente, più precisa e ancora recente.
      final kept = _userLocation;
      if (kept != null) _animateCamera(kept, 16);
      return;
    }
    if (position != null) {
      setState(() {
        _userLocation = _center = position;
        _userAccuracy = result.accuracy;
      });
      _animateCamera(_center, 16);
      if (showErrors && result.isApproximate) {
        _showError(
          'Posizione approssimativa, stimata dalla rete. Il cerchio azzurro '
          'mostra dove potresti essere.',
          Icons.gps_not_fixed_rounded,
        );
      }
    } else if (showErrors) {
      _showError(
        result.error ?? 'Posizione non disponibile',
        Icons.location_disabled_rounded,
      );
    }
  }

  /// "La tua posizione" come partenza o arrivo, come in Google Maps.
  Future<void> _useMyLocation({required bool isStart}) async {
    _geocodingService.cancelSearch();
    FocusScope.of(context).unfocus();
    final known = _userLocation;
    if (known != null) {
      setState(() => _setPoint(isStart, known, 'La tua posizione'));
    } else {
      setState(() => isStart ? _isLocatingStart = true : _isLocatingEnd = true);
      final result = await _locationService.getCurrentLocation();
      if (!mounted) return;
      setState(
        () => isStart ? _isLocatingStart = false : _isLocatingEnd = false,
      );
      final position = result.position;
      if (position == null) {
        _showError(
          result.error ?? 'Posizione non disponibile',
          Icons.location_disabled_rounded,
        );
        return;
      }
      setState(() {
        _center = _userLocation = position;
        _userAccuracy = result.accuracy;
        _setPoint(isStart, position, 'La tua posizione');
      });
      if (result.isApproximate) {
        _showError(
          'Posizione rilevata dalla rete. Per il GPS preciso consenti la '
          'posizione dal lucchetto nella barra del browser.',
          Icons.gps_not_fixed_rounded,
        );
      }
    }
    if (_startPoint != null && _endPoint != null) {
      _calculateRoute();
    } else {
      (isStart ? _endFocus : _startFocus).requestFocus();
    }
  }

  // --- Ostacoli ------------------------------------------------------------

  /// Intervalli minimi imposti anche dalle regole di Firestore.
  static const Duration _reportInterval = Duration(seconds: 30);
  static const Duration _removalInterval = Duration(seconds: 10);
  DateTime? _lastReportAt;
  DateTime? _lastRemovalAt;

  /// Secondi da attendere prima della prossima azione, o `null` se si può.
  int? _secondsToWait(DateTime? last, Duration interval) {
    if (last == null) return null;
    final left = interval - DateTime.now().difference(last);
    return left > Duration.zero ? left.inSeconds + 1 : null;
  }

  /// Segnala un ostacolo in [point]. Con [preset] (per esempio un tipo
  /// detto a voce) non si apre la scheda per sceglierlo.
  Future<void> _reportObstacle(LatLng point, {ReportDraft? preset}) async {
    // L'ospite lo scopre subito, non dopo aver compilato la scheda.
    if (_isGuest) {
      _askToSignIn();
      return;
    }
    final wait = _secondsToWait(_lastReportAt, _reportInterval);
    if (wait != null) {
      _showError(
        'Puoi fare una segnalazione ogni 30 secondi: riprova tra $wait s.',
        Icons.hourglass_bottom_rounded,
      );
      return;
    }
    if (preset != null) {
      // Tipo detto a voce: niente scheda, si invia direttamente.
      await _submitReport(point, preset);
      return;
    }
    // Prima il tipo, poi la mappa piccola con «Conferma»: la scheda resta
    // aperta finché la segnalazione non è inviata (o salvata sul telefono),
    // così se non parte si può riprovare senza ricompilarla. Foto, gravità e
    // nota si aggiungono dopo, dall'avviso di 30 secondi.
    final a11y = MapA11yPolicy(
      isWeb: kIsWeb,
      accessibleNavigation: MediaQuery.accessibleNavigationOf(context),
      screenReaderPref: _screenReaderPref,
      arrowsPref: _arrowsPref,
      navigating: false,
    );
    await showQuickReportSheet(
      context,
      types: quickReportTypes(_allObstacles, point),
      point: point,
      tileLayer: _tileLayer(context),
      showPanArrows: a11y.showPanArrows,
      onSubmit: (draft, confirmedPoint) =>
          _submitReport(confirmedPoint, draft, quick: true),
      // Il percorso completo di sempre: tutti i tipi, gravità e foto insieme.
      onFullDetails: () {
        if (!mounted) return;
        unawaited(
          showReportObstacleSheet(
            context,
            onSubmit: (draft) => _submitReport(point, draft),
          ),
        );
      },
    );
  }

  /// Invia la segnalazione [draft] in [point]: controlla i duplicati e la
  /// posizione e la salva. `true` se la scheda può chiudersi (inviata, salvata
  /// sul telefono perché senza rete, o scelta un'altra strada); `false` se
  /// non è partita e la scheda resta aperta. Con [quick] (scheda rapida), a
  /// segnalazione salvata compare l'avviso di 30 secondi e il «grazie» non si
  /// ripete: lo dice l'avviso.
  Future<bool> _submitReport(
    LatLng point,
    ReportDraft draft, {
    bool quick = false,
  }) async {
    if (!mounted) return true;
    final type = draft.type;
    final userId = Backend.userId;
    if (userId == null) {
      if (_isGuest) _askToSignIn();
      return true;
    }

    final duplicate = findDuplicate(_visibleDocs, point, type);
    if (duplicate != null) {
      // «Conferma quella» conferma tutto il gruppo di cui fa parte.
      final group = groupContaining(_obstacles, duplicate.id) ?? duplicate;
      final canConfirm = group.canBeConfirmedBy(userId);
      final choice = await showDuplicateDialog(
        context,
        duplicate,
        haversineDistance(duplicate.position, point),
        canConfirm: canConfirm,
      );
      if (choice == null || !mounted) return true;
      if (choice == DuplicateChoice.confirmExisting) {
        await _confirmObstacle(group, userId);
        return true;
      }
    }

    // Lontano dal punto scelto: la segnalazione resta «Segnalata da remoto»
    // finché qualcuno non la conferma sul posto.
    final remote = await _voteBand(point) == VoteBand.remote;
    if (!mounted) return true;
    final before = _myContributions();
    final SaveWait saved;
    // Scelto prima di salvare: serve ad «Annulla» e a fermare la foto.
    final flow = quick
        ? QuickReportFlow(id: _obstacleService!.newReportId())
        : null;
    final id = flow?.id;
    try {
      // C'è un utente, quindi c'è anche il servizio dati. Senza rete la
      // conferma non arriva: dopo ObstacleService.confirmTimeout la
      // segnalazione si dice salvata sul telefono.
      saved = await _obstacleService!.add(
        point,
        type,
        userId,
        photo: draft.photo,
        impact: draft.impact,
        remote: remote,
        id: id,
        // Dopo «Annulla» la foto non parte.
        skipPhoto: flow == null ? null : () => flow.skipPhoto,
        onLateError: (error) {
          if (!mounted) return;
          _showError(
            'La segnalazione non è stata accettata: '
            '${ObstacleService.rejectedReason(error)}',
            Icons.error_outline_rounded,
          );
        },
        // La foto parte alla conferma: se poi non riesce, lo si dice.
        onLatePhotoProblem: (problem) {
          if (!mounted) return;
          _showError(
            'La foto non è stata salvata. Motivo: $problem',
            Icons.no_photography_outlined,
          );
        },
      );
      _lastReportAt = DateTime.now();
    } on ArgumentError catch (error) {
      // Foto che ha ancora l'Exif: non è partito niente.
      if (!mounted) return false;
      _showError('${error.message}', Icons.error_outline_rounded);
      return false;
    } on FirebaseException catch (error) {
      if (!mounted) return false;
      _showError(
        error.code == 'permission-denied'
            ? 'Hai appena fatto una segnalazione: riprova tra qualche secondo.'
            : 'Non è stato possibile salvare la segnalazione. Riprova.',
        Icons.error_outline_rounded,
      );
      return false;
    } catch (_) {
      if (!mounted) return false;
      _showError(
        'Non è stato possibile salvare la segnalazione. Riprova.',
        Icons.error_outline_rounded,
      );
      return false;
    }
    if (!mounted) return true;
    if (flow != null) {
      flow.begin(
        type: type,
        point: point,
        userId: userId,
        photoInDraft: draft.photo != null,
        queued: saved.queued,
      );
      setState(() => _quickFlow = flow);
      _startQuickTimer();
    }
    final message = QuickReportFlow.submitMessage(
      quick: quick,
      queued: saved.queued,
      hasPhoto: draft.photo != null,
      photoProblem: saved.photoProblem,
      remote: remote,
      located: _lastVoteLocated,
    );
    switch (message.kind) {
      case SubmitKind.queued:
        _showSnack(
          message.text!,
          iconColor: AppColors.of(context).info,
          icon: Icons.cloud_upload_outlined,
        );
      case SubmitKind.photoProblem:
        _showThanks(
          message.text!,
          before,
          iconColor: AppColors.of(context).warning,
          icon: Icons.no_photography_outlined,
        );
      case SubmitKind.remote:
        _showThanks(
          message.text!,
          before,
          iconColor: AppColors.of(context).info,
          icon: Icons.info_outline_rounded,
        );
      case SubmitKind.thanks:
        _showThanks(message.text!, before);
      case SubmitKind.none:
        // Lo dice l'avviso; resta solo il premio delle tappe, se c'è.
        _showThanks('', before, milestoneOnly: true);
    }
    return true;
  }

  // --- Avviso dopo la segnalazione rapida ------------------------------------

  void _startQuickTimer() {
    _quickTimer?.cancel();
    _quickTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      final session = _quickReport;
      if (!mounted || session == null) {
        timer.cancel();
        return;
      }
      if (_quickFlow?.tick() == QuickTick.close) {
        timer.cancel();
        setState(() => _quickFlow = null);
        return;
      }
      setState(() {});
    });
  }

  /// Chiude l'avviso senza annullare la segnalazione.
  void _clearQuickReport() {
    _quickTimer?.cancel();
    if (mounted) setState(() => _quickFlow = null);
  }

  /// «Aggiungi foto»: lista di controllo, fotocamera o galleria, poi la foto
  /// parte verso il server delle foto. Il tempo si ferma finché si sceglie.
  Future<void> _quickAddPhoto() async {
    final flow = _quickFlow;
    if (flow == null ||
        !flow.beginOperation((s) => s.canAddPhoto && !s.queued)) {
      return;
    }
    setState(() {});
    try {
      if (!await photoChecklistGate(context) || !mounted) return;
      final source = await showPhotoSourceSheet(context);
      if (source == null || !mounted) return;
      final Uint8List? bytes;
      try {
        bytes = await pickReportPhoto(source);
      } catch (_) {
        if (mounted) {
          _showError(
            'Non è stato possibile aprire la foto.',
            Icons.no_photography_outlined,
          );
        }
        return;
      }
      if (bytes == null || !mounted) return;
      if (!ObstacleService.photoFits(bytes)) {
        _showError(
          "La foto è troppo grande: prova con un'altra.",
          Icons.no_photography_outlined,
        );
        return;
      }
      final String? problem;
      try {
        // Da qui la foto potrebbe stare sul server: «Annulla» la cancella.
        flow.photoUploadStarted();
        problem = await _obstacleService!.attachPhoto(flow.id, bytes);
      } on ArgumentError catch (error) {
        if (mounted) {
          _showError('${error.message}', Icons.error_outline_rounded);
        }
        return;
      }
      if (!mounted) return;
      if (problem == null) {
        // Se intanto è stata annullata non si dice «Foto aggiunta».
        if (flow.photoUploaded()) {
          _showSnack('Foto aggiunta.', icon: Icons.check_circle_rounded);
        }
      } else if (!flow.skipPhoto) {
        _showError(
          'La foto non è stata salvata. Motivo: $problem',
          Icons.no_photography_outlined,
        );
      }
    } finally {
      flow.endOperation();
      if (mounted) setState(() {});
    }
  }

  /// «Aggiungi gravità»: la scheda «Si passa?» e poi un solo `update`.
  Future<void> _quickAddImpact() async {
    final flow = _quickFlow;
    if (flow == null || !flow.beginOperation((s) => s.canAddImpact)) return;
    setState(() {});
    try {
      final impact = await showQuickImpactSheet(context, flow.session!.type);
      if (impact == null || !mounted) return;
      await _saveQuickDetails(flow, impact: impact);
    } finally {
      flow.endOperation();
      if (mounted) setState(() {});
    }
  }

  /// «Aggiungi nota»: la scheda con il campo e poi un solo `update`.
  Future<void> _quickAddNote() async {
    final flow = _quickFlow;
    if (flow == null || !flow.beginOperation((s) => s.canAddNote)) return;
    setState(() {});
    try {
      final note = await showQuickNoteSheet(context);
      if (note == null || !mounted) return;
      await _saveQuickDetails(flow, note: note);
    } finally {
      flow.endOperation();
      if (mounted) setState(() {});
    }
  }

  /// Salva gravità o nota. Chi chiama ha già segnato l'operazione «in corso»
  /// (`beginOperation`), quindi fino alla fine le azioni dell'avviso sono
  /// spente e un secondo tocco non manda un secondo `update`.
  Future<void> _saveQuickDetails(
    QuickReportFlow flow, {
    ObstacleImpact? impact,
    String? note,
  }) async {
    const denied =
        'Non è più possibile aggiungere dettagli a questa '
        'segnalazione.';
    try {
      final saved = await _obstacleService!.addDetails(
        flow.id,
        impact: impact,
        note: note,
        // Le regole la rifiutano quando torna la rete (per esempio oltre 10
        // minuti dall'invio).
        onLateError: (_) {
          if (mounted) _showError(denied, Icons.error_outline_rounded);
        },
      );
      if (!mounted) return;
      // Una nota che, pulita, è vuota non è stata scritta.
      final noteSaved = note != null && ObstacleService.cleanNote(note) != null;
      if (impact == null && !noteSaved) return;
      flow.detailsSaved(impact: impact != null, noteSaved: noteSaved);
      if (saved.queued) {
        _showSnack(
          'Salvato sul telefono: partirà quando torni online',
          iconColor: AppColors.of(context).info,
          icon: Icons.cloud_upload_outlined,
        );
      } else {
        _showSnack(
          impact != null ? 'Gravità aggiunta.' : 'Nota aggiunta.',
          icon: Icons.check_circle_rounded,
        );
      }
    } on FirebaseException catch (error) {
      if (!mounted) return;
      _showError(
        error.code == 'permission-denied'
            ? denied
            : 'Non è stato possibile aggiungere il dettaglio. Riprova.',
        Icons.error_outline_rounded,
      );
    } catch (_) {
      if (!mounted) return;
      _showError(
        'Non è stato possibile aggiungere il dettaglio. Riprova.',
        Icons.error_outline_rounded,
      );
    }
  }

  /// «Annulla»: toglie la segnalazione appena inviata (e il file della foto,
  /// se può essere già sul server). Senza conferma: è l'annullamento. Senza
  /// rete dopo 5 secondi dice che si applica quando si torna online (la
  /// cancellazione resta in coda sul telefono).
  Future<void> _quickCancel() async {
    final flow = _quickFlow;
    final plan = flow?.cancel();
    if (plan == null) return;
    _clearQuickReport();
    final outcome = await QuickReportFlow.runCancel(
      () => _obstacleService!.remove(
        plan.id,
        plan.userId,
        hasPhoto: false,
        photoOnServer: plan.photoOnServer,
      ),
    );
    if (!mounted) return;
    final text = QuickReportFlow.cancelText(outcome);
    if (outcome == CancelOutcome.failed) {
      _showError(text, Icons.error_outline_rounded);
    } else {
      _showSnack(
        text,
        icon: outcome == CancelOutcome.queued
            ? Icons.cloud_upload_outlined
            : Icons.undo_rounded,
      );
    }
  }

  /// La posizione recente, se c'è, senza chiederne una nuova.
  PositionFix? get _recentFix {
    final fix = _userFix.last;
    if (fix == null) return null;
    return DateTime.now().difference(fix.time) > kFixMaxAge ? null : fix;
  }

  /// Se un voto su [target] è «sul posto» o «da remoto» (vedi
  /// `vote_band.dart`). Con una posizione vecchia o assente si chiede una
  /// sola posizione GPS (niente stima dall'indirizzo IP, nessuna nuova
  /// richiesta di permesso, al massimo [kVoteGpsTimeout]); senza, il voto
  /// vale da remoto. La posizione non viene salvata, conta solo la banda.
  Future<VoteBand> _voteBand(LatLng target) async {
    var fix = _recentFix;
    if (fix == null) {
      _showSnack(
        'Controllo la posizione…',
        iconColor: AppColors.of(context).info,
        icon: Icons.my_location_rounded,
      );
      final result = await _locationService.currentGpsFix();
      if (mounted) ScaffoldMessenger.of(context).hideCurrentSnackBar();
      final position = result?.position;
      if (position != null) {
        final candidate = PositionFix(
          position,
          result?.accuracy ?? 0,
          DateTime.now(),
        );
        // Solo una posizione che il filtro accetta: quella scartata non si
        // usa né per il voto né sulla mappa.
        if (_userFix.accept(candidate)) {
          fix = candidate;
          if (mounted) {
            setState(() {
              _userLocation = position;
              _userAccuracy = result?.accuracy;
            });
          }
        }
      }
    }
    _lastVoteLocated = fix != null;
    return voteBandFor(target: target, fix: fix, now: DateTime.now());
  }

  /// L'ultima banda calcolata da [_voteBand] aveva una posizione: senza, i
  /// messaggi dicono «Senza posizione il voto vale da lontano» invece di
  /// «Sei lontano».
  bool _lastVoteLocated = true;

  /// Inizio dei messaggi dopo un voto da lontano.
  String get _remoteLead =>
      _lastVoteLocated ? 'Sei lontano' : 'Senza posizione il voto vale da lontano';

  /// Segnala un ostacolo nella posizione dell'utente o, se non è nota, al
  /// centro della mappa. Alternativa alla pressione prolungata, più comoda da
  /// tastiera, con un lettore di schermo o con difficoltà motorie.
  Future<void> _reportHere() async {
    final location = _userLocation;
    final point = location ?? _mapController.camera.center;
    if (location == null) {
      _showSnack(
        'Posizione non disponibile: la segnalazione andrà al centro della mappa.',
        iconColor: AppColors.of(context).info,
        icon: Icons.info_outline_rounded,
      );
    }
    await _reportObstacle(point);
  }

  /// Filtri di accessibilità della ricerca: cerca su OpenStreetMap nella
  /// zona inquadrata dalla mappa. Con `null` il filtro si toglie.
  Future<void> _searchNearby(NearbyFilter? filter) async {
    final request = ++_nearbyRequest;
    if (filter == null) {
      setState(() => _nearby = const NearbySearch());
      return;
    }
    setState(() => _nearby = NearbySearch(filter: filter, isLoading: true));
    final results = await _nearbyService.search(
      filter,
      _mapController.camera.center,
    );
    if (!mounted || request != _nearbyRequest) return;
    setState(() => _nearby = NearbySearch(filter: filter, results: results));
  }

  /// "Segnala a voce": si dice il tipo di ostacolo ("gradino", "auto sul
  /// marciapiede") e l'app chiede conferma prima di salvarlo nella
  /// posizione in cui ci si trovava quando si è parlato.
  Future<void> _reportByVoice() async {
    if (_isListening) {
      _speechInput.cancel();
      return;
    }
    if (Backend.userId == null) {
      if (_isGuest) _askToSignIn();
      return;
    }
    final point = _userLocation ?? _mapController.camera.center;
    _ttsService.stop();
    setState(() {
      _isListening = true;
      _voiceReport = null;
    });
    _showSnack(
      _voiceLanguage == 'it'
          ? 'Ti ascolto: di\' il tipo di ostacolo, per esempio «gradino» o '
                '«auto sul marciapiede».'
          : 'Listening: say the obstacle, for example "step" or "parked car".',
      iconColor: AppColors.of(context).info,
      icon: Icons.mic_rounded,
    );
    final heard = await _speechInput.listen(_voiceLanguage);
    if (!mounted) return;
    setState(() => _isListening = false);
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    for (final text in heard) {
      final type = matchObstacleType(text);
      if (type != null) {
        setState(() => _voiceReport = (point: point, heard: text, type: type));
        return;
      }
    }
    if (heard.isEmpty) {
      _showError(
        'Non ho sentito nulla. Controlla che il microfono sia consentito e '
        'riprova.',
        Icons.mic_off_rounded,
      );
      return;
    }
    _showError(
      'Non ho riconosciuto il tipo di ostacolo in «${heard.first}». '
      "Sceglilo dall'elenco.",
      Icons.help_outline_rounded,
    );
    await _reportObstacle(point);
  }

  Future<void> _confirmVoiceReport({required bool fromList}) async {
    final report = _voiceReport;
    setState(() => _voiceReport = null);
    if (report == null) return;
    await _reportObstacle(
      report.point,
      preset: fromList ? null : ReportDraft(report.type),
    );
  }

  Future<void> _confirmObstacle(Obstacle obstacle, String userId) async {
    final band = await _voteBand(obstacle.position);
    if (!mounted) return;
    final remote = band == VoteBand.remote;
    if (!obstacle.canBeConfirmedBy(userId, remote: remote)) {
      _showSnack(
        'Hai già confermato questo ostacolo. Grazie!',
        icon: Icons.info_outline_rounded,
      );
      return;
    }
    final before = _myContributions();
    try {
      await _obstacleService?.confirm(obstacle, userId, band: band);
      await _logHelp(userId, HelpKind.confirm, obstacle);
      if (!mounted) return;
      _showThanks(
        remote
            ? 'Grazie! $_remoteLead: la conferma si vede ma non allunga la '
                  'durata della segnalazione.'
            : "Grazie! Hai confermato che l'ostacolo c'è ancora.",
        before,
      );
    } catch (_) {
      if (!mounted) return;
      _showError(
        'Non è stato possibile registrare la conferma. Riprova.',
        Icons.error_outline_rounded,
      );
    }
  }

  /// I propri contributi come li vede la scheda "Le tue segnalazioni".
  Contributions? _myContributions() {
    final userId = Backend.userId;
    return userId == null ? null : Contributions.of(_allObstacles, userId);
  }

  Future<void> _logHelp(String userId, HelpKind kind, Obstacle obstacle) =>
      _contributionLog.add(
        userId,
        HelpEntry(kind, obstacle.id, DateTime.now()),
      );

  /// Ringrazia per un contributo dicendo i punti guadagnati e quanti ne
  /// mancano al livello dopo, o il nuovo livello o badge, con "Vedi" per
  /// aprire "Le tue segnalazioni". [before] sono i contributi di prima:
  /// Firestore aggiorna subito le segnalazioni lette con la scrittura
  /// appena fatta, quindi quelli di adesso la contano già.
  void _showThanks(
    String message,
    Contributions? before, {
    Color? iconColor,
    IconData? icon,
    bool milestoneOnly = false,
  }) {
    final after = _myContributions();
    final reward = before == null || after == null
        ? null
        : ContributionReward.between(before, after);
    // Nel flusso rapido l'avviso sostituisce «grazie» e punti: resta solo il
    // premio di una nuova tappa (livello o badge).
    if (milestoneOnly && !(reward?.isMilestone ?? false)) return;
    final extra = reward?.message ?? '';
    _showSnack(
      extra.isEmpty
          ? message
          : message.isEmpty
          ? extra
          : '$message $extra',
      iconColor: iconColor ?? AppColors.of(context).success,
      icon:
          icon ??
          (reward?.isMilestone ?? false
              ? Icons.emoji_events_rounded
              : Icons.check_circle_rounded),
      action: extra.isEmpty
          ? null
          : SnackBarAction(
              label: 'Vedi',
              textColor: AppPalette.accent,
              onPressed: _openContributions,
            ),
    );
  }

  /// Un ostacolo entro 1 km da te che nessuno conferma da 30 giorni.
  VerifySuggestion? _verifySuggestion(String userId) {
    final location = _userLocation;
    if (location == null) return null;
    return findVerifySuggestion(
      _obstacles,
      userId,
      DateTime.now(),
      (o) => haversineDistance(location, o.position),
    );
  }

  /// All'apertura, una volta a settimana, "La tua settimana" con i
  /// contributi della settimana prima, se ce ne sono stati.
  Future<void> _maybeShowWeeklyReview() async {
    final userId = Backend.userId;
    if (_weeklyReviewChecked ||
        userId == null ||
        !_obstaclesLoaded ||
        !_contributionLogLoaded) {
      return;
    }
    _weeklyReviewChecked = true;
    final week = DateRange.previousWeek(DateTime.now());
    final contributions = Contributions.of(_allObstacles, userId);
    final review = WeeklyReview.of(
      contributions,
      _contributionLog.helps,
      week,
      userId,
    );
    if (review.isEmpty) return;
    if (await _contributionLog.wasWeekShown(userId, week)) return;
    if (!mounted || _isNavigating) return;
    await _contributionLog.markWeekShown(userId, week);
    if (!mounted) return;
    final suggestion = _verifySuggestion(userId);
    final action = await showWeeklyReviewSheet(
      context,
      review: review,
      contributions: contributions,
      suggestion: suggestion,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case WeeklyReviewAction.contribute:
        await _reportHere();
      case WeeklyReviewAction.verify:
        if (suggestion == null) return;
        _animateCamera(suggestion.obstacle.position, 18);
        await _openObstacle(suggestion.obstacle);
      case WeeklyReviewAction.showAll:
        await _openContributions();
    }
  }

  /// "Le tue segnalazioni": toccandone una la mappa la mostra.
  Future<void> _openContributions() async {
    final userId = Backend.userId;
    if (userId == null) {
      if (_isGuest) _askToSignIn();
      return;
    }
    final picked = await showContributionsSheet(
      context,
      Contributions.of(_allObstacles, userId),
      suggestion: _verifySuggestion(userId),
    );
    if (picked == null || !mounted) return;
    _animateCamera(picked.position, 18);
    final group = groupContaining(_obstacles, picked.id);
    if (group != null) {
      await _openObstacle(group);
    } else {
      _showSnack(
        'Questa segnalazione non è più sulla mappa: '
        '${ReportStatus.of(picked, DateTime.now()).label.toLowerCase()}.',
        icon: Icons.visibility_off_outlined,
      );
    }
  }

  Future<void> _openObstacle(Obstacle obstacle) async {
    final userId = Backend.userId;
    // Con una posizione recente la scheda dice se si vota da lontano; senza,
    // lo si decide al momento del voto.
    final fix = _recentFix;
    final action = await showObstacleDetailsSheet(
      context,
      obstacle,
      currentUserId: userId,
      loadPhoto: _obstacleService?.loadPhoto,
      band: fix == null
          ? null
          : voteBandFor(
              target: obstacle.position,
              fix: fix,
              now: DateTime.now(),
            ),
      distance: fix == null
          ? null
          : haversineDistance(fix.position, obstacle.position),
      isAdmin: _isAdmin,
    );
    if (action == null || !mounted) return;
    // L'ospite vede la scheda ma non vota né segnala.
    if (userId == null) {
      if (_isGuest) _askToSignIn();
      return;
    }
    if (action == ObstacleAction.flag) {
      await _flagObstacle(obstacle, userId);
      return;
    }
    if (action == ObstacleAction.confirm) {
      await _confirmObstacle(obstacle, userId);
      return;
    }
    if (action == ObstacleAction.thank) {
      await _thankReporter(obstacle, userId);
      return;
    }
    final vote = action.passVote;
    if (vote != null) {
      await _votePass(obstacle, userId, vote);
      return;
    }
    if (action == ObstacleAction.delete) {
      await _deleteOwnReport(obstacle, userId);
      return;
    }
    await _removeObstacle(obstacle, userId);
  }

  /// «Segnala un problema»: chiede il motivo e lo salva (vedi
  /// `moderation_service.dart`), al massimo una volta ogni 30 secondi.
  Future<void> _flagObstacle(Obstacle obstacle, String userId) async {
    final moderation = _moderation;
    if (moderation == null) return;
    final wait = _secondsToWait(_lastFlagAt, ModerationService.flagInterval);
    if (wait != null) {
      _showError(
        'Puoi fare una segnalazione ogni 30 secondi: riprova tra $wait s.',
        Icons.hourglass_bottom_rounded,
      );
      return;
    }
    final reason = await showFlagSheet(
      context,
      canFlagPhoto: obstacle.canFlagPhotoBy(userId),
      canFlagReport: obstacle.canFlagReportBy(userId),
    );
    if (reason == null || !mounted) return;
    final guest = FirebaseAuth.instance.currentUser?.isAnonymous ?? true;
    try {
      final outcome = await moderation.flag(
        obstacle,
        userId,
        reason,
        guest: guest,
      );
      _lastFlagAt = DateTime.now();
      if (!mounted) return;
      _showSnack(
        switch (outcome) {
          FlagOutcome.photoHidden =>
            'Grazie: la foto resta nascosta finché non viene controllata.',
          FlagOutcome.photoNeedsAnother =>
            "Grazie: se anche un'altra persona la segnala, la foto viene "
                'nascosta finché non viene controllata.',
          FlagOutcome.lessReliable =>
            'Grazie: la segnalazione ora risulta meno affidabile.',
        },
        iconColor: AppColors.of(context).success,
        icon: Icons.check_circle_rounded,
      );
    } on FlagTooSoonException {
      if (!mounted) return;
      _showError(
        "Aspetta qualche secondo prima di un'altra segnalazione.",
        Icons.hourglass_bottom_rounded,
      );
    } on FlagConflictException {
      // Riletta e riprovata una volta: è cambiata davvero (per esempio
      // un'altra persona ha appena nascosto la foto).
      if (!mounted) return;
      _showError(
        'Non è stato possibile inviare la segnalazione: nel frattempo è '
        'cambiata. Riapri la scheda e riprova.',
        Icons.sync_problem_rounded,
      );
    } catch (_) {
      if (!mounted) return;
      _showError(
        'Non è stato possibile inviare la segnalazione. Riprova.',
        Icons.error_outline_rounded,
      );
    }
  }

  /// «Da controllare» (solo amministratori): le segnalazioni con foto
  /// nascoste o segnalate e quelle dette non affidabili, già lette dalla
  /// mappa.
  Future<void> _openModeration() async {
    final moderation = _moderation;
    final userId = Backend.userId;
    if (moderation == null || userId == null || !_isAdmin) return;
    await showModerationSheet(
      context,
      reports: ModerationService.toReview(_allObstacles),
      service: moderation,
      adminUid: userId,
      loadPhoto: _obstacleService?.loadPhoto,
    );
  }

  /// La propria segnalazione era sbagliata: si cancella davvero e non conta
  /// più nei punti (diverso da "L'ostacolo non c'è più", che la risolve).
  Future<void> _deleteOwnReport(Obstacle obstacle, String userId) async {
    // In un gruppo si cancellano solo le proprie segnalazioni.
    final own = [
      for (final d in obstacle.documents)
        if (d.isReportedBy(userId)) d,
    ];
    if (own.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      animationStyle: AppMotion.routeStyle(context),
      builder: (context) => AlertDialog(
        title: const Text('Eliminare la segnalazione?'),
        content: const Text(
          'Usalo solo se la segnalazione era sbagliata: sparisce e non conta '
          "più nei tuoi punti. Se l'ostacolo è stato tolto, scegli invece "
          "\"L'ostacolo non c'è più\": i punti restano.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Annulla'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Elimina'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      for (final d in own) {
        await _obstacleService?.remove(
          d.id,
          userId,
          hasPhoto: d.hasPhoto,
          photoOnServer: d.photoFile != null,
        );
      }
      if (!mounted) return;
      _showSnack(
        own.length == 1 ? 'Segnalazione eliminata.' : 'Segnalazioni eliminate.',
        iconColor: AppColors.of(context).success,
        icon: Icons.check_circle_rounded,
      );
    } catch (_) {
      if (!mounted) return;
      _showError(
        'Non è stato possibile eliminare la segnalazione. Riprova tra '
        'qualche secondo.',
        Icons.error_outline_rounded,
      );
    }
  }

  /// Un ospite può togliere solo le proprie segnalazioni (regole Firestore).
  bool _canRemove(Obstacle obstacle, String? userId) {
    if (userId == null) return false;
    final user = FirebaseAuth.instance.currentUser;
    return !(user?.isAnonymous ?? false) || obstacle.isReportedBy(userId);
  }

  Future<void> _removeObstacle(Obstacle obstacle, String userId) async {
    // Sulle segnalazioni altrui il "non c'è più" di un ospite, o di chiunque
    // sia lontano dall'ostacolo, diventa un voto: con due voti sul posto
    // l'ostacolo sparisce, quelli da lontano si vedono soltanto.
    if (!obstacle.isReportedBy(userId)) {
      final band = await _voteBand(obstacle.position);
      if (!mounted) return;
      if (!_canRemove(obstacle, userId) || band == VoteBand.remote) {
        await _voteNotThere(obstacle, userId, band: band);
        return;
      }
    }
    final wait = _secondsToWait(_lastRemovalAt, _removalInterval);
    if (wait != null) {
      _showError(
        'Puoi rimuovere una segnalazione ogni 10 secondi: riprova tra $wait s.',
        Icons.hourglass_bottom_rounded,
      );
      return;
    }
    try {
      await _obstacleService?.resolve(obstacle, userId);
      _lastRemovalAt = DateTime.now();
      if (!obstacle.isReportedBy(userId)) {
        await _logHelp(userId, HelpKind.gone, obstacle);
      }
      if (!mounted) return;
      // In un gruppo di tipi diversi si risolve solo il tipo principale.
      final othersStay = obstacle.documents.any((d) => d.type != obstacle.type);
      _showSnack(
        othersStay
            ? 'Rimosso dalla mappa «${obstacle.type}»: le altre segnalazioni '
                  'di questo punto restano.'
            : 'Ostacolo rimosso dalla mappa.',
        iconColor: AppColors.of(context).success,
        icon: Icons.check_circle_rounded,
      );
      // Durante la navigazione il percorso resta quello in corso.
      if (!_isNavigating && _startPoint != null && _endPoint != null) {
        _calculateRoute();
      }
    } on FirebaseException catch (error) {
      if (!mounted) return;
      _showError(
        error.code == 'permission-denied'
            ? 'Hai appena rimosso una segnalazione: riprova tra qualche secondo.'
            : "Non è stato possibile rimuovere l'ostacolo.",
        Icons.error_outline_rounded,
      );
    } catch (_) {
      if (!mounted) return;
      _showError(
        "Non è stato possibile rimuovere l'ostacolo.",
        Icons.error_outline_rounded,
      );
    }
  }

  Future<void> _voteNotThere(
    Obstacle obstacle,
    String userId, {
    required VoteBand band,
  }) async {
    final remote = band == VoteBand.remote;
    if (!obstacle.canVoteNotThereBy(userId, remote: remote)) {
      _showSnack(
        "Hai già detto che questo ostacolo non c'è più. Grazie!",
        icon: Icons.info_outline_rounded,
      );
      return;
    }
    try {
      await _obstacleService?.voteNotThere(obstacle, userId, band: band);
      await _logHelp(userId, HelpKind.gone, obstacle);
      if (!mounted) return;
      final hides =
          obstacle.notThereBy.length + 1 >= Obstacle.notThereVotesToHide;
      _showSnack(
        remote
            ? (_lastVoteLocated
                  ? "Grazie! Sei lontano dall'ostacolo: il tuo voto si vede, "
                        'ma non lo toglie dalla mappa. Conta chi lo verifica '
                        'sul posto.'
                  : 'Grazie! Senza posizione il voto vale da lontano: si '
                        'vede, ma non toglie l\'ostacolo dalla mappa. Conta '
                        'chi lo verifica sul posto.')
            : hides
            ? "Grazie! Anche altri l'avevano segnalato: l'ostacolo è stato "
                  'tolto dalla mappa.'
            : 'Grazie! Se anche un\'altra persona lo conferma, l\'ostacolo '
                  'sparisce dalla mappa.',
        iconColor: AppColors.of(context).success,
        icon: Icons.check_circle_rounded,
      );
    } catch (_) {
      if (!mounted) return;
      _showError(
        'Non è stato possibile registrare la risposta. Riprova.',
        Icons.error_outline_rounded,
      );
    }
  }

  // --- Domande e avvisi durante la navigazione ------------------------------

  /// Come Google Maps chiede "Is construction still there?", passando vicino
  /// a un ostacolo segnalato si chiede se c'è ancora.
  void _maybeAskAboutObstacle(LatLng position) {
    final current = _verifyPrompt;
    if (current != null) {
      // Ostacolo superato da un pezzo: la domanda non serve più.
      if (haversineDistance(position, current.position) >
          kVerifyDismissRadius) {
        _closeVerifyPrompt();
      }
      return;
    }
    final userId = Backend.userId;
    final obstacle = obstacleToVerify(
      position,
      _obstacles,
      _askedObstacleIds,
      userId,
    );
    if (obstacle == null) return;
    _askedObstacleIds.add(obstacle.id);
    setState(() => _verifyPrompt = obstacle);
    _ttsService.speak(
      _voiceLanguage == 'it'
          ? (obstacle.isOutOfService
                ? "È ancora fuori servizio? ${obstacle.type}"
                : "C'è ancora questo ostacolo? ${obstacle.type}")
          : (obstacle.isOutOfService
                ? 'Is the lift or ramp still out of service?'
                : 'Is this obstacle still there?'),
      _voiceLanguage,
    );
    // Senza risposta la domanda sparisce da sola.
    _verifyTimer?.cancel();
    _verifyTimer = Timer(const Duration(seconds: 45), _closeVerifyPrompt);
  }

  /// All'arrivo chiede com'era l'ingresso, una volta per viaggio e non
  /// più di qualche volta al giorno (vedi [ArrivalQuestionPolicy]).
  Future<void> _maybeAskAboutEntrance() async {
    if (_arrivalHandled) return;
    _arrivalHandled = true;
    final destination = _endPoint;
    if (destination == null || Backend.userId == null) {
      return;
    }
    if (!await _arrivalPolicy.tryAsk() || !mounted) return;
    setState(() => _arrivalPrompt = destination);
    // Prima si lascia finire l'annuncio dell'arrivo.
    Timer(const Duration(seconds: 4), () {
      if (!mounted || _arrivalPrompt == null || _voiceLanguage != 'it') return;
      _ttsService.speak("Com'era l'ingresso?", _voiceLanguage);
    });
    _arrivalTimer?.cancel();
    _arrivalTimer = Timer(const Duration(seconds: 60), _closeArrivalPrompt);
  }

  /// Dopo un ricalcolo per uscita dal percorso chiede se si è cambiata
  /// strada per un ostacolo, una volta per viaggio e solo se lì vicino non
  /// c'è già una segnalazione.
  void _maybeAskAboutDeviation(LatLng leftAt) {
    if (_deviationAsked ||
        Backend.userId == null ||
        !shouldAskAboutDeviation(leftAt, _obstacles)) {
      return;
    }
    _deviationAsked = true;
    setState(() => _deviationPrompt = leftAt);
    _ttsService.speak(
      _voiceLanguage == 'it'
          ? 'Hai cambiato strada per un ostacolo?'
          : 'Did you change route because of an obstacle?',
      _voiceLanguage,
    );
    _deviationTimer?.cancel();
    _deviationTimer = Timer(const Duration(seconds: 45), _closeDeviationPrompt);
  }

  /// Da chiamare dentro setState.
  void _closeDeviationPromptInState() {
    _deviationTimer?.cancel();
    _deviationPrompt = null;
  }

  void _closeDeviationPrompt() {
    if (mounted && _deviationPrompt != null) {
      setState(_closeDeviationPromptInState);
    }
  }

  Future<void> _reportDeviation() async {
    final point = _deviationPrompt;
    _closeDeviationPrompt();
    if (point != null) await _reportObstacle(point);
  }

  /// Da chiamare dentro setState.
  void _closeArrivalPromptInState() {
    _arrivalTimer?.cancel();
    _arrivalPrompt = null;
  }

  void _closeArrivalPrompt() {
    if (mounted && _arrivalPrompt != null) {
      setState(_closeArrivalPromptInState);
    }
  }

  Future<void> _answerArrivalPrompt(EntranceAnswer answer) async {
    final destination = _arrivalPrompt;
    final userId = Backend.userId;
    _closeArrivalPrompt();
    if (destination == null || userId == null) return;
    try {
      await _entranceService?.add(destination, answer, userId);
      if (!mounted) return;
      _showSnack(
        "Grazie! La tua risposta aiuta chi andrà lì dopo di te.",
        iconColor: AppColors.of(context).success,
        icon: Icons.check_circle_rounded,
      );
    } catch (_) {
      if (!mounted) return;
      _showError(
        'Non è stato possibile salvare la risposta. Riprova più tardi.',
        Icons.error_outline_rounded,
      );
    }
  }

  void _closePassPrompt() {
    if (mounted && _passPrompt != null) setState(() => _passPrompt = null);
  }

  Future<void> _answerPassPrompt(PassVote vote) async {
    final obstacle = _passPrompt;
    final userId = Backend.userId;
    _closePassPrompt();
    if (obstacle != null && userId != null) {
      await _votePass(obstacle, userId, vote);
    }
  }

  Future<void> _thankReporter(Obstacle obstacle, String userId) async {
    try {
      await _obstacleService?.thank(obstacle, userId);
      if (!mounted) return;
      _showSnack(
        'Grazie inviato a chi ha segnalato questo ostacolo.',
        iconColor: AppColors.of(context).success,
        icon: Icons.favorite_rounded,
      );
    } catch (_) {
      if (!mounted) return;
      _showError(
        'Non è stato possibile inviare il grazie. Riprova.',
        Icons.error_outline_rounded,
      );
    }
  }

  /// Se le proprie segnalazioni hanno ricevuto nuovi grazie, lo dice.
  Future<void> _announceNewThanks(List<Obstacle> obstacles) async {
    final userId = Backend.userId;
    if (userId == null) return;
    final fresh = await _thanksNotifier.newThanks(
      userId,
      thanksReceived(obstacles, userId),
    );
    if (fresh == 0 || !mounted) return;
    _showSnack(
      fresh == 1
          ? 'Una persona ti ha ringraziato per una tua segnalazione.'
          : '$fresh persone ti hanno ringraziato per le tue segnalazioni.',
      iconColor: AppColors.of(context).success,
      icon: Icons.favorite_rounded,
    );
  }

  Future<void> _votePass(
    Obstacle obstacle,
    String userId,
    PassVote vote,
  ) async {
    final band = await _voteBand(obstacle.position);
    if (!mounted) return;
    final remote = band == VoteBand.remote;
    if (!obstacle.canVotePassBy(userId, remote: remote)) {
      _showSnack(
        'Hai già risposto per questo ostacolo. Grazie!',
        icon: Icons.info_outline_rounded,
      );
      return;
    }
    final before = _myContributions();
    try {
      await _obstacleService?.votePass(obstacle, userId, vote, band: band);
      await _logHelp(userId, HelpKind.pass, obstacle);
      if (!mounted) return;
      _showThanks(
        remote
            ? 'Grazie! $_remoteLead: la tua risposta si vede, ma contano '
                  'solo quelle date sul posto.'
            : 'Grazie! La tua risposta aiuta a scegliere i percorsi.',
        before,
      );
    } catch (_) {
      if (!mounted) return;
      _showError(
        'Non è stato possibile salvare la risposta. Riprova.',
        Icons.error_outline_rounded,
      );
    }
  }

  void _closeVerifyPrompt() {
    _verifyTimer?.cancel();
    if (mounted && _verifyPrompt != null) setState(() => _verifyPrompt = null);
  }

  Future<void> _answerVerifyPrompt({required bool stillThere}) async {
    final obstacle = _verifyPrompt;
    final userId = Backend.userId;
    _closeVerifyPrompt();
    if (obstacle == null || userId == null) return;
    if (stillThere) {
      await _confirmObstacle(obstacle, userId);
      // Poi una domanda di dettaglio, se non ha già risposto.
      if (mounted && _isNavigating && obstacle.canVotePassBy(userId)) {
        setState(() => _passPrompt = obstacle);
        _verifyTimer?.cancel();
        _verifyTimer = Timer(const Duration(seconds: 45), _closePassPrompt);
      }
    } else {
      await _removeObstacle(obstacle, userId);
    }
  }

  /// Gli id delle segnalazioni dietro agli ostacoli [obstacles].
  static Iterable<String> _documentIds(Iterable<Obstacle> obstacles) =>
      obstacles.expand((o) => o.documents.map((d) => d.id));

  /// Gli ostacoli per cui avvisare in navigazione: in sedia a rotelle (anche
  /// dopo il parcheggio, in auto) solo quelli che l'utente non può superare.
  List<Obstacle> _alertableObstacles(Iterable<Obstacle> obstacles) =>
      _travelMode == TravelMode.wheelchair || _travelMode == TravelMode.car
      ? blockingFor(obstacles, _routePrefs.blockingTypes)
      : obstacles.toList();

  /// Un ostacolo appena segnalato sul tratto ancora da fare: si avvisa e si
  /// cerca un percorso che lo eviti ("Rerouting to avoid road closure").
  Future<void> _checkNewObstaclesOnRoute(List<Obstacle> active) async {
    if (!_isNavigating || _routes.isEmpty || _endPoint == null) {
      return;
    }
    final userId = Backend.userId;
    // Un gruppo è nuovo solo se nessuna delle sue segnalazioni era nota: una
    // segnalazione in più su un ostacolo già visto non è una sorpresa.
    final fresh = active
        .where((o) => !o.documents.any((d) => _knownObstacleIds.contains(d.id)))
        // Le proprie segnalazioni non sono una sorpresa.
        .where((o) => !o.isReportedBy(userId))
        .toList();
    final relevant = _alertableObstacles(fresh);
    // Si ricordano solo quelli per cui si avvisa: un ostacolo che oggi si
    // supera e poi diventa bloccante (per esempio con i voti «No») viene
    // ancora segnalato, una volta sola.
    _knownObstacleIds.addAll(_documentIds(relevant));
    if (relevant.isEmpty || _routeAlertObstacle != null) return;

    final position = _navigationUpdate?.position ?? _userLocation;
    if (position == null) return;
    final route = _routes[_selectedRouteIndex];
    final blocking = obstaclesAhead(route.points, position, relevant);
    if (blocking.isEmpty) return;

    final obstacle = blocking.first;
    setState(() {
      _routeAlertObstacle = obstacle;
      _routeAlertSearching = true;
      _routeAlertRoutes = null;
    });
    _ttsService.speak(
      _voiceLanguage == 'it'
          ? 'Attenzione: nuovo ostacolo sul percorso. ${obstacle.type}'
          : 'Warning: new obstacle on your route.',
      _voiceLanguage,
    );

    List<RouteOption> routes = const [];
    try {
      routes = await _getRoutes(
        position,
        _endPoint!,
        _travelMode,
        duringNavigation: true,
      );
    } catch (_) {
      routes = const [];
    }
    if (!mounted || !_isNavigating || _routeAlertObstacle != obstacle) return;
    final avoiding = routes
        .where((r) => r.steps.isNotEmpty)
        .where((r) => !blocking.any((o) => routePassesNear(r.points, o)))
        .toList();
    final remaining = route.duration * (1 - (_navigationUpdate?.progress ?? 0));
    setState(() {
      _routeAlertSearching = false;
      _routeAlertRoutes = avoiding.isEmpty ? null : avoiding;
      _routeAlertExtraMinutes = avoiding.isEmpty
          ? 0
          : ((avoiding.first.duration - remaining) / 60).round();
    });
  }

  void _clearRouteAlert() {
    _routeAlertObstacle = null;
    _routeAlertRoutes = null;
    _routeAlertSearching = false;
    _routeAlertExtraMinutes = 0;
  }

  void _useAlternativeRoute() {
    final routes = _routeAlertRoutes;
    if (routes == null || routes.isEmpty) return;
    setState(() {
      _routes = routes;
      _selectedRouteIndex = 0;
      _routePoints = routes.first.points;
      _clearRouteAlert();
    });
    _followRoute(routes.first);
    _ttsService.speak(
      _voiceLanguage == 'it' ? 'Nuovo percorso' : 'New route',
      _voiceLanguage,
    );
  }

  // --- Movimenti della mappa ---------------------------------------------

  /// Gesti con cui l'utente muove la mappa: fermano l'animazione in corso.
  static const Set<MapEventSource> _userGestures = {
    MapEventSource.dragStart,
    MapEventSource.multiFingerGestureStart,
    MapEventSource.doubleTap,
    MapEventSource.doubleTapHold,
    MapEventSource.scrollWheel,
    MapEventSource.keyboard,
    MapEventSource.cursorKeyboardRotation,
  };

  /// Porta la mappa su [center] a [zoom] con un movimento breve
  /// ([AppMotion.camera]). Salta direttamente se l'utente ha chiesto di
  /// ridurre le animazioni o se la meta è lontana (vedi
  /// [shouldAnimateCamera]).
  void _animateCamera(LatLng center, double zoom) {
    _cameraAnimation?.stop();
    MapCamera? camera;
    try {
      camera = _mapController.camera;
    } catch (_) {
      // La mappa non è ancora pronta: niente da animare.
    }
    if (camera == null) return;
    final from = CameraStep(camera.center, camera.zoom);
    final to = CameraStep(center, zoom);
    final size = camera.nonRotatedSize;
    if (!mounted ||
        AppMotion.reduced(context) ||
        !shouldAnimateCamera(from, to, size.width, size.height)) {
      _mapController.move(center, zoom);
      return;
    }
    final controller = AnimationController(
      vsync: this,
      duration: AppMotion.camera,
    );
    final progress = CurvedAnimation(
      parent: controller,
      curve: AppMotion.curve,
    );
    controller.addListener(() {
      final step = interpolateCamera(from, to, progress.value);
      _mapController.move(step.center, step.zoom);
    });
    _cameraAnimation = controller;
    // Finita o fermata (nuovo movimento, gesto, chiusura), si libera.
    controller.forward().whenCompleteOrCancel(() {
      if (identical(_cameraAnimation, controller)) _cameraAnimation = null;
      progress.dispose();
      controller.dispose();
    });
  }

  /// Come [_animateCamera], verso l'inquadratura che mostra [fit].
  void _animateFit(CameraFit fit) {
    MapCamera? target;
    try {
      target = fit.fit(_mapController.camera);
    } catch (_) {
      // La mappa non è ancora pronta.
    }
    if (target == null) return;
    _animateCamera(target.center, target.zoom);
  }

  /// Gira la mappa fino a [target] gradi dalla parte più corta, con la
  /// stessa durata e curva degli altri movimenti; subito se l'utente ha
  /// chiesto di ridurre le animazioni.
  void _animateRotationTo(double target) {
    _cameraAnimation?.stop();
    double from;
    try {
      from = _mapController.camera.rotation;
    } catch (_) {
      return;
    }
    void apply(double angle) {
      try {
        _mapController.rotate(angle);
      } catch (_) {
        // La mappa non è ancora pronta.
      }
    }

    if (!mounted || AppMotion.reduced(context) || !isRotated(from - target)) {
      apply(target);
      return;
    }
    final controller = AnimationController(
      vsync: this,
      duration: AppMotion.camera,
    );
    final progress = CurvedAnimation(
      parent: controller,
      curve: AppMotion.curve,
    );
    controller.addListener(
      () => apply(interpolateRotation(from, target, progress.value)),
    );
    _cameraAnimation = controller;
    controller.forward().whenCompleteOrCancel(() {
      if (identical(_cameraAnimation, controller)) _cameraAnimation = null;
      progress.dispose();
      controller.dispose();
    });
  }

  /// Bussola: con la mappa orientata nella direzione dell'utente torna al
  /// nord; con la mappa girata a mano la riporta al nord; con il nord già in
  /// alto orienta la mappa nella direzione dell'utente (se c'è la bussola).
  void _onCompassPressed() {
    if (_headingUp) {
      _toggleHeadingUp();
    } else if (isRotated(_mapRotation)) {
      _animateRotationTo(0);
    } else {
      _toggleHeadingUp();
    }
  }

  /// Aggiorna rotazione e livello di zoom noti. Se l'utente la gira con le
  /// dita o con Ctrl + trascinamento, la mappa smette di seguire la sua
  /// direzione, come su Google Maps (in navigazione resta com'è).
  void _onMapRotated(MapEvent event) {
    final rotation = event.camera.rotation;
    final userTurned =
        event is MapEventRotate &&
        event.source != MapEventSource.mapController;
    final level = event.camera.zoom.round();
    final canZoomIn = zoomInAllowed(event.camera.zoom, _maxZoom);
    final canZoomOut = zoomOutAllowed(event.camera.zoom, _minZoom);
    final changed =
        (rotation - _mapRotation).abs() >= 1 ||
        isRotated(rotation) != isRotated(_mapRotation) ||
        level != _zoomLevel ||
        canZoomIn != _canZoomIn ||
        canZoomOut != _canZoomOut;
    _mapRotation = rotation;
    _zoomLevel = level;
    _canZoomIn = canZoomIn;
    _canZoomOut = canZoomOut;
    if (userTurned && _headingUp && !_isNavigating) {
      setState(() => _headingUp = false);
      SharedPreferences.getInstance()
          .then((prefs) => prefs.setBool(_headingUpKey, false))
          .catchError((_) => false);
    } else if (changed) {
      // L'ago della bussola, la sua comparsa e il livello di zoom letto dal
      // lettore di schermo seguono la mappa. Gli eventi della mappa possono
      // arrivare durante il disegno di un frame: allora si aggiorna dopo.
      if (SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() {});
        });
      } else {
        setState(() {});
      }
    }
  }

  /// Pizzico con due dita sul touchpad o Ctrl + rotellina: il browser li
  /// manda come scala (flutter_map gestisce solo la rotellina normale).
  /// Lo zoom tiene fermo il punto sotto il cursore.
  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScaleEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (resolved) {
      final scale = (resolved as PointerScaleEvent).scale;
      MapCamera camera;
      try {
        camera = _mapController.camera;
      } catch (_) {
        return;
      }
      final zoom = zoomAfterScale(camera.zoom, scale, _minZoom, _maxZoom);
      if (zoom == camera.zoom) return;
      _cameraAnimation?.stop();
      _mapController.move(
        camera.focusedZoomCenter(resolved.localPosition, zoom),
        zoom,
      );
    });
  }

  /// Tocchi sullo schermo per il tocco con due dita (allontana).
  void _onPointerDown(PointerDownEvent event) {
    // Con un dito (o il mouse) premuto la mappa non è ferma: niente annunci.
    _mapPointers.add(event.pointer);
    _mapAnnouncer.holding = true;
    if (!_mapFocus.hasFocus) _mapFocus.requestFocus();
    if (event.kind != PointerDeviceKind.touch) return;
    _twoFingerTap.down(event.pointer, event.localPosition, event.timeStamp);
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.kind != PointerDeviceKind.touch) return;
    _twoFingerTap.move(event.pointer, event.localPosition);
  }

  void _onPointerUp(PointerUpEvent event) {
    _mapPointers.remove(event.pointer);
    _mapAnnouncer.holding = _mapPointers.isNotEmpty;
    if (event.kind != PointerDeviceKind.touch) return;
    final focus = _twoFingerTap.up(event.pointer, event.timeStamp);
    if (focus == null) return;
    MapCamera camera;
    try {
      camera = _mapController.camera;
    } catch (_) {
      return;
    }
    final zoom = (camera.zoom - 1).clamp(_minZoom, _maxZoom).toDouble();
    _animateCamera(camera.focusedZoomCenter(focus, zoom), zoom);
  }

  /// Tasti + e − (anche del tastierino) quando la mappa ha il focus; le
  /// frecce la spostano già (flutter_map). Si guarda il carattere, non il
  /// tasto: «+» è in posti diversi sulle tastiere italiana e americana.
  static final Map<ShortcutActivator, Intent> _zoomKeys = {
    const CharacterActivator('+'): const _ZoomIntent(1),
    const CharacterActivator('='): const _ZoomIntent(1),
    const CharacterActivator('-'): const _ZoomIntent(-1),
  };

  // --- Zoom ----------------------------------------------------------------

  static const double _minZoom = 3;
  static const double _maxZoom = 19;

  void _onPointerCancel(PointerCancelEvent event) {
    _mapPointers.remove(event.pointer);
    _mapAnnouncer.holding = _mapPointers.isNotEmpty;
    _twoFingerTap.cancel(event.pointer);
  }

  void _zoomIn() {
    _zoom = (_zoom + 1).clamp(_minZoom, _maxZoom).toDouble();
    _mapAnnouncer.buttonMoved();
    _animateCamera(_center, _zoom);
  }

  void _zoomOut() {
    _zoom = (_zoom - 1).clamp(_minZoom, _maxZoom).toDouble();
    _mapAnnouncer.buttonMoved();
    _animateCamera(_center, _zoom);
  }

  /// Frecce della mappa: un quinto dello schermo verso [direction], con lo
  /// stesso movimento degli altri spostamenti (subito con «Riduci
  /// movimento»).
  void _pan(PanDirection direction) {
    MapCamera camera;
    try {
      camera = _mapController.camera;
    } catch (_) {
      return; // La mappa non è ancora pronta.
    }
    final size = camera.nonRotatedSize;
    final to = panCenter(
      camera.center,
      camera.zoom,
      direction,
      size.width,
      size.height,
    );
    if (haversineDistance(camera.center, to) < 1) {
      _mapAnnouncer.announceNow(panBlockedAnnouncement(direction));
      return;
    }
    _mapAnnouncer.panned(direction, camera.center);
    _animateCamera(to, camera.zoom);
  }

  /// Quello che si vede ora: centro, zoom, ostacoli e luoghi accessibili
  /// (bagni lungo il percorso, luoghi accessibili vicini) dentro lo schermo;
  /// `null` se la mappa non è pronta.
  MapViewSnapshot? _readMapView() {
    if (!mounted) return null;
    MapCamera camera;
    try {
      camera = _mapController.camera;
    } catch (_) {
      return null;
    }
    final bounds = camera.visibleBounds;
    final south = bounds.southWest.latitude;
    final west = bounds.southWest.longitude;
    final north = bounds.northEast.latitude;
    final east = bounds.northEast.longitude;
    bool inView(LatLng p) =>
        p.latitude >= south &&
        p.latitude <= north &&
        p.longitude >= west &&
        p.longitude <= east;
    return MapViewSnapshot(
      center: camera.center,
      zoom: camera.zoom,
      obstacles: _filteredObstacles.where((o) => inView(o.position)).length,
      accessiblePlaces: accessiblePlacesInView(
        inView,
        along: _along,
        nearbyFilter: _nearby.filter,
        nearbyResults: _nearby.results,
      ),
    );
  }

  /// Fa leggere [message] al lettore di schermo: annuncio diretto sul web e
  /// su iOS, regione live su Android.
  void _announce(String message) {
    if (!mounted) return;
    final live = announceToScreenReader(
      context,
      message,
      previousLive: _liveRegion.message,
    );
    if (live != null) _liveRegion.show(live);
  }

  /// Il punto coincide (entro 15 m) con un luogo salvato.
  bool _isSavedPoint(LatLng point) {
    for (final saved in _saved) {
      final lat = double.tryParse('${saved.place['lat']}');
      final lon = double.tryParse('${saved.place['lon']}');
      if (lat == null || lon == null) continue;
      if (haversineDistance(LatLng(lat, lon), point) <= 15) return true;
    }
    return false;
  }

  /// Dopo il disegno: dove finisce la barra in alto e dove comincia una
  /// scheda in basso a sinistra (coordinate dello schermo). Ridisegna solo se
  /// cambiano di più di un pixel.
  void _measureOverlays() {
    if (!mounted) return;
    final stack = _stackKey.currentContext?.findRenderObject();
    if (stack is! RenderBox || !stack.hasSize) return;
    double? edge(GlobalKey key, {required bool bottom}) {
      final box = key.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) return null;
      final top = box.localToGlobal(Offset.zero, ancestor: stack).dy;
      return bottom ? top + box.size.height : top;
    }

    // In alto c'è la ricerca oppure la barra di «Scegli sulla mappa».
    final topPanel =
        edge(_topPanelKey, bottom: true) ?? edge(_chooseBarKey, bottom: true);
    final prompt = edge(_promptCardKey, bottom: false);
    final trip = edge(_tripCardKey, bottom: false);
    final card = prompt == null
        ? trip
        : trip == null
        ? prompt
        : math.min(prompt, trip);
    bool differs(double? a, double? b) =>
        (a == null) != (b == null) ||
        (a != null && b != null && (a - b).abs() > 1);
    if (differs(topPanel, _topPanelBottom) || differs(card, _bottomCardTop)) {
      setState(() {
        _topPanelBottom = topPanel;
        _bottomCardTop = card;
      });
    }
  }

  /// «Accessibilità della mappa» dal menu in alto.
  void _openMapAccessibility() {
    showMapAccessibilitySheet(
      context,
      arrows: _arrowsPref,
      screenReader: _screenReaderPref,
      onArrowsChanged: (value) {
        setState(() => _arrowsPref = value);
        unawaited(_mapA11yPrefs.setArrows(value));
      },
      onScreenReaderChanged: (value) {
        setState(() => _screenReaderPref = value);
        unawaited(_mapA11yPrefs.setScreenReader(value));
      },
    );
  }

  /// Altezza dell'elenco delle difficoltà: 32 px per avviso, 16 in più per
  /// quelli lunghi che vanno a capo su un telefono stretto (come «Cordolo da
  /// scendere di 4 cm (il tuo limite è 3 cm)»).
  double get _selectedRouteWarningsHeight {
    if (_selectedRouteIndex >= _routes.length) return 0;
    return _routes[_selectedRouteIndex].warnings.fold(
      0.0,
      (acc, w) => acc + (w.label.length > 32 ? 48 : 32),
    );
  }

  // --- UI ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final a11y = MapA11yPolicy(
      isWeb: kIsWeb,
      accessibleNavigation: MediaQuery.accessibleNavigationOf(context),
      screenReaderPref: _screenReaderPref,
      arrowsPref: _arrowsPref,
      navigating: _isNavigating,
    );
    _mapAnnouncer
      ..enabled = a11y.announceMapChanges
      ..streetNames = a11y.lookUpStreetNames;
    final hasRoutes = _routes.isNotEmpty;
    final choosing = _choosingOnMapFor;
    final showPlaceSheet =
        _stage == SearchPhase.place &&
        _selectedPlace != null &&
        _endPoint != null &&
        !hasRoutes &&
        !_isNavigating &&
        choosing == null;
    final searchFocused = _startFocus.hasFocus || _endFocus.hasFocus;
    final double controlsBottom = _isNavigating
        ? 32
        : choosing != null
        ? 96
        : hasRoutes
        ? _routeSheetHeight
        : showPlaceSheet
        ? 196 +
              22.0 *
                  (_isLoadingAccessibility
                      ? 1
                      : AccessibilityFacts.rowCount(_placeAccessibility))
        : (_showReportHint ? 80 : 32);

    // Controlli a destra della mappa, e quanto spazio resta per le frecce.
    final showCompass =
        choosing == null &&
        (_isNavigating ||
            _deviceHeading != null ||
            _headingUp ||
            isRotated(_mapRotation));
    final VoidCallback? onReport =
        _isNavigating || choosing != null || !Backend.available
        ? null
        : _reportHere;
    final VoidCallback? onToggleParking = choosing != null
        ? null
        : _toggleParkingLayer;
    // A voce si segnala anche durante la navigazione, senza mani.
    final VoidCallback? onVoiceReport =
        _speechInput.isSupported && choosing == null && Backend.userId != null
        ? _reportByVoice
        : null;
    final panPlacement = a11y.showPanArrows
        ? placePanPad(
            screen: MediaQuery.sizeOf(context),
            topReserved:
                (_topPanelBottom ?? MediaQuery.paddingOf(context).top + 200) +
                8,
            controlsBottom: controlsBottom,
            compass: showCompass,
            buttons:
                1 +
                (onToggleParking == null ? 0 : 1) +
                (onReport == null ? 0 : 1) +
                (onVoiceReport == null ? 0 : 1),
            bottomCardTop: _bottomCardTop,
          )
        : const PanPadPlacement(PanPadLayout.hidden, 64);
    if (a11y.showPanArrows) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _measureOverlays());
    }

    final children = <Widget>[
      _buildMap(context),
      const Positioned(left: 12, bottom: 4, child: OsmAttribution()),
    ];

    if (choosing != null) {
      children.addAll(_buildChooseOnMap(choosing));
    } else if (!_isNavigating) {
      final Widget search = _isSearchExpanded
          ? SearchPanel(
              key: ValueKey('search-${_stage.name}'),
              stage: _stage,
              startController: _startController,
              endController: _endController,
              startFocus: _startFocus,
              endFocus: _endFocus,
              startItems: _startItems,
              endItems: _endItems,
              recentPlaces: _recents,
              home: _savedPlaces.home,
              work: _savedPlaces.work,
              savedPlaces: [
                for (final saved in _saved)
                  if (saved.kind == SavedKind.other) saved,
              ],
              onSavedShortcut: _openSavedShortcut,
              onRemoveSaved: _removeSaved,
              noResultsForStart: _noResultsStart,
              noResultsForEnd: _noResultsEnd,
              userLocation: _userLocation,
              isLocatingStart: _isLocatingStart,
              isLocatingEnd: _isLocatingEnd,
              isCalculating: _isCalculating,
              canCalculate:
                  _startPoint != null && _endPoint != null && !hasRoutes,
              hasStartPoint: _startPoint != null,
              hasEndPoint: _endPoint != null,
              travelMode: _travelMode,
              onStartChanged: (q) => _onSearchChanged(q, true),
              onEndChanged: (q) => _onSearchChanged(q, false),
              onSubmitted: _onSubmitted,
              onSelectSuggestion: _selectSuggestion,
              onRemoveRecent: _removeRecent,
              onUseMyLocation: _useMyLocation,
              onChooseOnMap: _chooseOnMap,
              onPaste: _pasteAddress,
              nearby: _nearby,
              onNearbyFilter: _searchNearby,
              onClear: _clearPoint,
              onSwap: _swapPoints,
              onCalculate: _calculateRoute,
              onTravelModeChanged: _setTravelMode,
              onOpenDirections: _openDirections,
              onCloseDirections: _closeDirections,
              onClosePlace: _closePlace,
            )
          : Column(
              key: const ValueKey('search-collapsed'),
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                CollapsedSearchBar(
                  startText: _startController.text,
                  endText: _endController.text,
                  travelMode: _travelMode,
                  onTap: () => setState(() => _isSearchExpanded = true),
                ),
                // Come in Google Maps il mezzo si cambia anche con i
                // percorsi già sullo schermo.
                if (hasRoutes || _isCalculating)
                  TravelModeBar(
                    selected: _travelMode,
                    onSelected: _setTravelMode,
                    padding: const EdgeInsets.only(top: 8),
                  ),
              ],
            );

      children.add(
        SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: Column(
              key: _topPanelKey,
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    TopBar(
                      onLogout: Backend.available && !_isGuest
                          ? () => FirebaseAuth.instance.signOut()
                          : null,
                      onOpenContributions: Backend.available && !_isGuest
                          ? _openContributions
                          : null,
                      onSignIn: _isGuest ? GuestSession.leave : null,
                      onOpenMapAccessibility: _openMapAccessibility,
                      onOpenModeration: _isAdmin ? _openModeration : null,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                // Sugli schermi larghi il pannello resta stretto e a sinistra,
                // come la casella di ricerca di Google Maps.
                Align(
                  alignment: Alignment.centerLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: kSearchPanelMaxWidth,
                    ),
                    child: SizedBox(
                      width: double.infinity,
                      child: AnimatedSwitcher(
                        duration: AppMotion.of(context, AppMotion.standard),
                        switchInCurve: AppMotion.curve,
                        child: search,
                      ),
                    ),
                  ),
                ),
                // Mentre si cerca, i filtri non coprono i suggerimenti.
                if (!searchFocused) ...[
                  const SizedBox(height: 12),
                  CategoryFilterBar(
                    categories: _categories,
                    selected: _selectedCategory,
                    countFor: _countForCategory,
                    onSelected: (category) =>
                        setState(() => _selectedCategory = category),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    if (_isNavigating) {
      children.add(
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: NavigationPanel(
            update: _navigationUpdate,
            firstStep: _navigationFirstStep!,
            gpsFailed: _navigationGpsFailed,
            signalLost: _gpsSignalLost,
            language: _voiceLanguage,
            isMuted: _ttsService.muted,
            onStop: _stopNavigation,
            onToggleMute: () => setState(() {
              _ttsService.muted = !_ttsService.muted;
              if (_ttsService.muted) _ttsService.stop();
            }),
            onLanguageChanged: (language) =>
                setState(() => _voiceLanguage = language),
            onOpenVoiceSettings: () => showVoiceSettingsSheet(
              context,
              tts: _ttsService,
              language: _voiceLanguage,
              onLanguageChanged: (language) =>
                  setState(() => _voiceLanguage = language),
              onMutedChanged: (_) => setState(() {}),
            ),
            onRepeat: _ttsService.repeat,
            onShareTrip: _tripShare == null ? null : _shareTrip,
            isSharingTrip: (_tripShare?.isSharing ?? false),
            isOffline: _isOffline,
            remainingSeconds: _remaining(_navigationUpdate)?.$2,
          ),
        ),
      );
    }

    if (_isNavigating ||
        _arrivalPrompt != null ||
        _voiceReport != null ||
        _quickReport != null) {
      final alertObstacle = _isNavigating ? _routeAlertObstacle : null;
      final voiceReport = _voiceReport;
      final verify = _isNavigating ? _verifyPrompt : null;
      final deviation = _isNavigating ? _deviationPrompt : null;
      final pass = _isNavigating ? _passPrompt : null;
      final Widget? prompt = voiceReport != null
          ? VoiceReportCard(
              heard: voiceReport.heard,
              type: voiceReport.type,
              onConfirm: () => _confirmVoiceReport(fromList: false),
              onChooseFromList: () => _confirmVoiceReport(fromList: true),
              onCancel: () => setState(() => _voiceReport = null),
            )
          : _quickReport != null
          ? TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: AppMotion.of(context, AppMotion.standard),
              curve: AppMotion.curve,
              builder: (context, opacity, child) =>
                  Opacity(opacity: opacity, child: child),
              child: QuickReportCard(
                session: _quickReport!,
                onAddPhoto: _quickAddPhoto,
                onAddImpact: _quickAddImpact,
                onAddNote: _quickAddNote,
                onCancel: _quickCancel,
              ),
            )
          : _arrivalPrompt != null
          ? ArrivalEntranceCard(
              onAnswer: _answerArrivalPrompt,
              onSkip: _closeArrivalPrompt,
            )
          : alertObstacle != null
          ? RouteAlertCard(
              obstacle: alertObstacle,
              isSearching: _routeAlertSearching,
              hasAlternative: _routeAlertRoutes != null,
              extraMinutes: _routeAlertExtraMinutes,
              onUseAlternative: _useAlternativeRoute,
              onKeepRoute: () => setState(_clearRouteAlert),
            )
          : verify != null
          ? ObstacleVerifyCard(
              obstacle: verify,
              // Chi non può rimuovere vota: "Non c'è più" c'è sempre.
              canRemove: true,
              onStillThere: () => _answerVerifyPrompt(stillThere: true),
              onGone: () => _answerVerifyPrompt(stillThere: false),
              onSkip: _closeVerifyPrompt,
            )
          : pass != null
          ? PassabilityCard(
              obstacle: pass,
              onVote: _answerPassPrompt,
              onSkip: _closePassPrompt,
            )
          : deviation != null
          ? DeviationObstacleCard(
              onReport: _reportDeviation,
              onDismiss: _closeDeviationPrompt,
            )
          : null;
      if (prompt != null) {
        children.add(
          Positioned(
            left: 12,
            right: panPlacement.cardRightInset,
            bottom: 24,
            child: SafeArea(
              top: false,
              child: Align(
                alignment: Alignment.bottomLeft,
                child: ConstrainedBox(
                  key: _promptCardKey,
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: prompt,
                ),
              ),
            ),
          ),
        );
      }
    }

    children.add(
      AnimatedPositioned(
        right: 12,
        bottom: controlsBottom,
        duration: AppMotion.of(context, AppMotion.standard),
        curve: AppMotion.curve,
        child: MapControls(
          // Il pulsante della bussola compare quando serve: in navigazione,
          // con la bussola che risponde o con la mappa già ruotata.
          compass: showCompass
              ? CompassButton(
                  mapRotation: _mapRotation,
                  headingUp: _headingUp,
                  rotated: isRotated(_mapRotation),
                  onPressed: _onCompassPressed,
                )
              : null,
          onZoomIn: _zoomIn,
          onZoomOut: _zoomOut,
          zoomLevel: _zoomLevel,
          canZoomIn: _canZoomIn,
          canZoomOut: _canZoomOut,
          // Frecce anche mentre si sceglie un punto sulla mappa: portano il
          // segnaposto al centro senza trascinare. Sugli schermi bassi in
          // una riga, o nascoste se non c'è posto.
          showPanArrows: panPlacement.layout != PanPadLayout.hidden,
          compactPanArrows: panPlacement.layout == PanPadLayout.row,
          onPan: _pan,
          mapRotation: _mapRotation,
          onLocate: () => _locateUser(showErrors: true),
          isLocating: _isLocatingUser,
          onReport: onReport,
          onToggleParking: onToggleParking,
          showsParking: _showParkingLayer,
          isLoadingParking: _isLoadingParkings,
          onVoiceReport: onVoiceReport,
          isListening: _isListening,
        ),
      ),
    );

    final pendingTrip = _pendingTrip;
    final showTripCard =
        pendingTrip != null &&
        !hasRoutes &&
        !_isNavigating &&
        !showPlaceSheet &&
        choosing == null;
    if (showTripCard) {
      children.add(
        Positioned(
          left: 12,
          right: panPlacement.cardRightInset,
          bottom: 24,
          child: SafeArea(
            top: false,
            child: Align(
              alignment: Alignment.bottomLeft,
              child: ConstrainedBox(
                key: _tripCardKey,
                constraints: const BoxConstraints(maxWidth: 480),
                child: ResumeTripCard(
                  destination: pendingTrip.label,
                  onResume: _resumeTrip,
                  onDismiss: _dismissTrip,
                ),
              ),
            ),
          ),
        ),
      );
    }

    if (!hasRoutes &&
        !_isNavigating &&
        !showPlaceSheet &&
        !showTripCard &&
        choosing == null &&
        _showReportHint) {
      children.add(
        Positioned(
          left: 12,
          right: 60,
          bottom: 24,
          // Allineato a sinistra: la pillola è larga quanto il suo testo
          // invece di occupare tutta la larghezza dello schermo.
          child: Align(
            alignment: Alignment.bottomLeft,
            child: ReportHint(
              onClose: () => setState(() => _showReportHint = false),
            ),
          ),
        ),
      );
    }

    if (showPlaceSheet) {
      final place = _selectedPlace!;
      final label = formatPlace(place);
      final location = _userLocation;
      children.add(
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: PlaceSheet(
                title: label.title,
                subtitle: label.subtitle,
                distanceText: location == null
                    ? null
                    : 'a ${formatDistance(haversineDistance(location, _endPoint!))} da te',
                nearbyObstacles: _obstaclesNear(_endPoint!),
                accessibility: _placeAccessibility,
                isLoadingAccessibility: _isLoadingAccessibility,
                entranceSummary: _entranceSummary,
                onDirections: _openDirections,
                onStart: _startFromPlace,
                onShare: _sharePlace,
                onClose: _closePlace,
                onSave: _savePlace,
                savedLabels: [
                  for (final saved in _savedPlaces.savedAs(place)) saved.label,
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (hasRoutes && !_isNavigating && choosing == null) {
      children.add(
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: RouteOptionsSheet(
            routes: _routes,
            selectedIndex: _selectedRouteIndex,
            onSelect: _selectRoute,
            onStart: _startNavigation,
            onClose: _closeRoutes,
            onSearchAlong: _searchAlong,
            alongCounts: {
              for (final entry in _along.entries) entry.key: entry.value.length,
            },
            alongLoading: _alongLoading,
            stops: [for (final stop in _stops) stop.name],
            weatherWarning: _weatherWarning,
            onRemoveStop: _removeStop,
            onSaveOffline: _saveRouteOffline,
            onOpenPreferences: _openRoutePreferences,
            preferencesSummary: _routePrefsSummary,
            onShowSteps: _showRouteSteps,
            onShowWorstStretch: _showWorstStretch,
            offlineProgress: _offlineProgress,
            isSavedOffline: identical(_offlineSavedFor, _routePoints),
            arrivalWarning: _arrivalWarning,
            ignoredPreferencesText: _travelMode == TravelMode.walking
                ? kStepsNotAvoidedText
                : kIgnoredPreferencesText,
          ),
        ),
      );
    }

    // Annunci per TalkBack (vuota sul web e su iOS, che li ricevono subito).
    children.add(
      Positioned(
        left: 0,
        top: 0,
        width: 1,
        height: 1,
        child: ListenableBuilder(
          listenable: _liveRegion,
          builder: (context, _) =>
              ScreenReaderLiveRegion(message: _liveRegion.message),
        ),
      ),
    );

    return Scaffold(
      backgroundColor: colors.background,
      resizeToAvoidBottomInset: false,
      body: Stack(key: _stackKey, children: children),
    );
  }

  /// Segnaposto fisso al centro, barra in alto e pulsante "Fatto".
  List<Widget> _buildChooseOnMap(bool isStart) {
    final color = isStart ? AppPalette.startGreen : AppPalette.primary;
    return [
      // La punta del segnaposto indica il centro della mappa.
      IgnorePointer(
        child: Center(
          child: Transform.translate(
            offset: const Offset(0, -24),
            child: RouteEndpointMarker(
              color: color,
              icon: isStart ? Icons.trip_origin_rounded : Icons.flag_rounded,
              label: isStart ? 'Partenza' : 'Arrivo',
            ),
          ),
        ),
      ),
      SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: Align(
            alignment: Alignment.topLeft,
            child: ConstrainedBox(
              key: _chooseBarKey,
              constraints: const BoxConstraints(maxWidth: kSearchPanelMaxWidth),
              child: ChooseOnMapBar(
                isStart: isStart,
                onCancel: () => setState(() => _choosingOnMapFor = null),
              ),
            ),
          ),
        ),
      ),
      Positioned(
        left: 16,
        right: 16,
        bottom: 28,
        child: SafeArea(
          top: false,
          child: Center(
            child: FilledButton.icon(
              onPressed: _confirmChooseOnMap,
              icon: const Icon(Icons.check_rounded),
              label: const Text('Fatto'),
              style: FilledButton.styleFrom(minimumSize: const Size(160, 48)),
            ),
          ),
        ),
      ),
    ];
  }

  /// Il percorso scelto; in auto il tratto da guidare è blu scuro e quello
  /// in sedia a rotelle dopo il parcheggio ha il colore solito.
  List<Polyline<Object>> _selectedRoutePolylines() {
    if (_routePoints.isEmpty) return const [];
    final route = _selectedRouteIndex < _routes.length
        ? _routes[_selectedRouteIndex]
        : null;
    // Mezzi pubblici: i tratti sui mezzi pieni, quelli a piedi a puntini.
    if (route != null &&
        route.usesTransit &&
        identical(route.points, _routePoints)) {
      return [
        for (final leg in route.transitLegs)
          if (leg.points.length > 1)
            Polyline(
              points: leg.points,
              strokeWidth: leg.isWalk ? 6 : 8,
              color: leg.isWalk ? AppPalette.primary : AppPalette.driveRoute,
              borderColor: Colors.white,
              borderStrokeWidth: leg.isWalk ? 1.5 : 2.5,
              pattern: leg.isWalk
                  ? const StrokePattern.dotted(spacingFactor: 1.6)
                  : const StrokePattern.solid(),
            ),
      ];
    }
    final split =
        route != null && route.usesCar && identical(route.points, _routePoints)
        ? route.driveEndIndex
        : 0;
    if (split <= 0) {
      return [
        Polyline(
          points: _routePoints,
          strokeWidth: 8,
          color: AppPalette.primary,
          borderColor: Colors.white,
          borderStrokeWidth: 2.5,
        ),
      ];
    }
    return [
      Polyline(
        points: _routePoints.sublist(0, split + 1),
        strokeWidth: 8,
        color: AppPalette.driveRoute,
        borderColor: Colors.white,
        borderStrokeWidth: 2.5,
      ),
      if (split < _routePoints.length - 1)
        Polyline(
          points: _routePoints.sublist(split),
          strokeWidth: 8,
          color: AppPalette.primary,
          borderColor: Colors.white,
          borderStrokeWidth: 2.5,
        ),
    ];
  }

  /// Le tile della mappa (anche per la mappa piccola della scheda rapida).
  TileLayer _tileLayer(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return TileLayer(
      urlTemplate: _mapTiles.templateFor(brightness),
      userAgentPackageName: 'it.enactusunibs.freeway',
      // Con le tile CARTO, sui telefoni ad alta densità quelle @2x.
      retinaMode: _mapTiles.retinaFor(context),
      maxNativeZoom: _mapTiles.maxNativeZoom,
      maxZoom: _maxZoom,
      // Annulla il download delle tile uscite dallo schermo: mappa più
      // reattiva sul web e meno richieste ai server delle tile.
      // Le tile salvate per il percorso si leggono dall'archivio, anche
      // senza rete; le altre arrivano dalla rete annullando quelle uscite
      // dallo schermo.
      tileBuilder: _mapTiles.builderFor(brightness),
      tileProvider: RouteTileProvider(_offlineRoute),
    );
  }

  Widget _buildMap(BuildContext context) {
    final layers = <Widget>[_tileLayer(context)];

    if (_routes.isNotEmpty) {
      final polylines = <Polyline<Object>>[
        for (var i = 0; i < _routes.length; i++)
          if (i != _selectedRouteIndex)
            Polyline(
              points: _routes[i].points,
              strokeWidth: 7,
              color: AppPalette.alternativeRoute.withValues(alpha: 0.55),
              borderStrokeWidth: 1,
              borderColor: Colors.white.withValues(alpha: 0.4),
            ),
        ..._selectedRoutePolylines(),
      ];
      layers.add(PolylineLayer(polylines: polylines));
    } else if (_routePoints.isNotEmpty) {
      layers.add(
        PolylineLayer(
          polylines: [
            Polyline(
              points: _routePoints,
              strokeWidth: 7,
              color: AppPalette.primary,
              borderColor: Colors.white,
              borderStrokeWidth: 2.5,
            ),
          ],
        ),
      );
    }

    // Cerchio di incertezza intorno alla posizione, come in Google Maps.
    final accuracy = _userAccuracy;
    if (_userLocation != null && accuracy != null && accuracy > 15) {
      layers.add(
        CircleLayer(
          circles: [
            CircleMarker(
              point: _userLocation!,
              radius: accuracy,
              useRadiusInMeter: true,
              color: AppPalette.userBlue.withValues(alpha: 0.12),
              borderColor: AppPalette.userBlue.withValues(alpha: 0.4),
              borderStrokeWidth: 1,
            ),
          ],
        ),
      );
    }

    layers.add(
      MarkerClusterLayerWidget(
        options: MarkerClusterLayerOptions(
          maxClusterRadius: 45,
          rotate: true,
          size: const Size(40, 40),
          alignment: Alignment.center,
          padding: const EdgeInsets.all(50),
          markers: _filteredObstacles
              .map(
                (obstacle) => Marker(
                  point: obstacle.position,
                  width: 40,
                  height: 40,
                  rotate: true,
                  child: ObstacleMarker(
                    color: obstacle.color,
                    icon: obstacle.icon,
                    count: obstacle.reporterCount,
                    label: obstacleMarkerLabel(obstacle, DateTime.now()),
                    pending: obstacle.pending,
                    onTap: () => _openObstacle(obstacle),
                  ),
                ),
              )
              .toList(),
          builder: (context, markers) => ClusterBadge(count: markers.length),
        ),
      ),
    );

    layers.add(
      MarkerLayer(
        // Con la mappa ruotata le icone restano dritte.
        rotate: true,
        markers: [
          if (_startPoint != null && _choosingOnMapFor != true)
            Marker(
              point: _startPoint!,
              width: 44,
              height: 48,
              alignment: Alignment.bottomCenter,
              child: RouteEndpointMarker(
                color: AppPalette.startGreen,
                icon: Icons.trip_origin_rounded,
                label: 'Partenza',
                saved: _isSavedPoint(_startPoint!),
              ),
            ),
          if (_endPoint != null && _choosingOnMapFor != false)
            Marker(
              point: _endPoint!,
              width: 44,
              height: 48,
              alignment: Alignment.bottomCenter,
              child: _stage == SearchPhase.directions
                  ? RouteEndpointMarker(
                      color: AppPalette.primary,
                      icon: Icons.flag_rounded,
                      label: 'Arrivo',
                      saved: _isSavedPoint(_endPoint!),
                    )
                  : RouteEndpointMarker(
                      color: AppPalette.primary,
                      icon: Icons.place_rounded,
                      label: 'Luogo cercato',
                      selected: _stage == SearchPhase.place,
                      saved: _isSavedPoint(_endPoint!),
                    ),
            ),
          if (_stage != SearchPhase.search && _choosingOnMapFor == null)
            for (final entrance
                in _placeAccessibility?.entrances ?? const <PlaceEntrance>[])
              // Nelle indicazioni l'ingresso scelto è già la bandierina.
              if (_stage != SearchPhase.directions ||
                  entrance.position != _endPoint)
                Marker(
                  point: entrance.position,
                  width: 30,
                  height: 30,
                  child: EntranceMarker(
                    entrance: entrance,
                    isDestination: _endPoint == entrance.position,
                    onTap: () => _chooseEntrance(entrance),
                  ),
                ),
          for (final places in _along.values)
            for (final place in places)
              if (!_stops.any((s) => s.position == place.position))
                Marker(
                  point: place.position,
                  width: 28,
                  height: 28,
                  child: AlongPlaceMarker(
                    place: place,
                    onTap: () => _openAlongPlace(place),
                  ),
                ),
          if (_showParkingLayer)
            for (final parking in _layerParkings)
              Marker(
                point: parking.position,
                width: 28,
                height: 28,
                child: ParkingMarker(
                  label: 'Parcheggio per disabili: ${parking.summary}',
                  onTap: () => _openParking(parking),
                ),
              ),
          for (final route in _routes)
            if (route.parking != null &&
                !_layerParkings.any((p) => p.id == route.parking!.id))
              Marker(
                point: route.parking!.position,
                width: 30,
                height: 30,
                child: ParkingMarker(
                  label: 'Parcheggio per disabili: ${route.parking!.summary}',
                  isSelected: route == _routes[_selectedRouteIndex],
                  onTap: () => _openParking(route.parking!),
                ),
              ),
          for (var i = 0; i < _stops.length; i++)
            Marker(
              point: _stops[i].position,
              width: 30,
              height: 30,
              child: StopMarker(number: i + 1, label: _stops[i].name),
            ),
          if (_userLocation != null)
            Marker(
              point: _userLocation!,
              width: 72,
              height: 72,
              // Gira con la mappa: il cono punta così nella direzione vera.
              rotate: false,
              child: UserLocationDot(heading: _coneHeading),
            ),
        ],
      ),
    );

    final map = FlutterMap(
      mapController: _mapController,
      options: MapOptions(
        initialCenter: _center,
        initialZoom: _zoom,
        minZoom: _minZoom,
        maxZoom: _maxZoom,
        onTap: (_, _) => FocusScope.of(context).unfocus(),
        onLongPress: (_, point) {
          if (_choosingOnMapFor != null) return;
          if (!Backend.available) {
            _showSnack(kSharedFeaturesOff, icon: Icons.info_outline_rounded);
            return;
          }
          _reportObstacle(point);
        },
        onPositionChanged: (_, _) => _onMapMoved(),
        // Rotazione con due dita solo dopo 20° di torsione: se il pizzico
        // per lo zoom parte prima, quel gesto resta uno zoom (come su Google
        // Maps). Su PC si ruota con Ctrl + trascinamento.
        interactionOptions: const InteractionOptions(
          enableMultiFingerGestureRace: true,
          rotationThreshold: 20,
        ),
      ),
      children: layers,
    );
    return Listener(
      onPointerSignal: _onPointerSignal,
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: _onPointerUp,
      onPointerCancel: _onPointerCancel,
      child: Shortcuts(
        shortcuts: _zoomKeys,
        child: Actions(
          actions: {
            _ZoomIntent: CallbackAction<_ZoomIntent>(
              onInvoke: (intent) {
                intent.levels > 0 ? _zoomIn() : _zoomOut();
                return null;
              },
            ),
          },
          child: Focus(focusNode: _mapFocus, child: map),
        ),
      ),
    );
  }
}

/// Zoom da tastiera: un livello avanti (+1) o indietro (-1).
class _ZoomIntent extends Intent {
  const _ZoomIntent(this.levels);

  final int levels;
}
