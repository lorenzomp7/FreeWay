import 'dart:async';

import 'package:http/http.dart' as http;

/// Server API principale di FreeWay: la VM Oracle
/// (`tools/traffic-worker/`, workflow «Deploy backend»). L'indirizzo arriva
/// con `--dart-define=TRAFFIC_URL=...`: i workflow pages.yml e build-apk.yml lo
/// costruiscono dal secret VM_HOST, così l'IP della VM non è scritto nella
/// repo. Vuoto (build locale senza TRAFFIC_URL): traffico e HERE spenti.
const String kApiUrl = String.fromEnvironment('TRAFFIC_URL');

/// Server di riserva su Render (`render.yaml`), usato quando la VM non
/// risponde. Si cambia con `--dart-define=API_BACKUP_URL=...`; vuoto: nessuna
/// riserva.
const String _envBackup = String.fromEnvironment('API_BACKUP_URL');
const String kApiBackupUrl = _envBackup.length > 0
    ? _envBackup
    : 'https://freeway-api-dld9.onrender.com';

/// Server principale e riserva, nell'ordine in cui provarli.
///
/// Se il principale (la VM) non risponde (errore di rete, tempo scaduto, 500,
/// 502, 504) la stessa richiesta va al successivo. I rifiuti veri (accesso
/// mancante, tetti raggiunti, parametri sbagliati, 503 della staffetta) non
/// passano alla riserva: lì la risposta sarebbe la stessa e consumerebbe la
/// sua quota.
///
/// - **Pausa della VM**: dopo un errore della VM, per [primaryRetry] non la si
///   riprova a ogni richiesta: si va dritti alle riserve e, se nessuna è
///   utilizzabile, l'errore arriva subito, senza attese. Poi si riprova.
/// - **Preferenza**: una riserva che risponde davvero (codice sotto 500) resta
///   la prima per [stick], poi si riprova il principale. Un 503 di Render
///   (staffetta in attesa, tetto del mese) non la fa preferire.
/// - **Risveglio** (solo con [wakeTimeout], come WAKE_TIMEOUT_MS di BoatRadar):
///   Render Free dorme dopo 15 minuti senza richieste e si sveglia in circa un
///   minuto. Una riserva che non ha risposto bene negli ultimi [awakeFor] è
///   «forse addormentata»: prima di usarla parte un solo `GET /health` alla
///   volta con tempo massimo [wakeTimeout]. La richiesta lo aspetta al massimo
///   [wakeWait]: se Render risponde (era già sveglio) prosegue, altrimenti
///   salta la riserva subito (l'app usa i servizi gratuiti di sempre) mentre
///   il risveglio continua in sottofondo. Riuscito il risveglio, la riserva è
///   sveglia per [awakeFor], rinnovati da ogni risposta riuscita. Con la VM
///   che risponde Render non si contatta mai, nemmeno la /health.
///
/// [shared] è l'istanza unica per gli indirizzi predefiniti, usata sia da
/// TrafficService sia da HereService ([ApiEndpoints.forUrls]): la VM giù o
/// Render sveglio, scoperti da uno, valgono anche per l'altro.
class ApiEndpoints {
  ApiEndpoints(
    Iterable<String> urls, {
    this.stick = const Duration(minutes: 5),
    this.primaryTimeout = const Duration(seconds: 4),
    this.primaryRetry = ApiEndpoints.defaultPrimaryRetry,
    this.wakeTimeout,
    this.wakeWait = ApiEndpoints.defaultWakeWait,
    this.awakeFor = ApiEndpoints.defaultAwakeFor,
    DateTime Function()? clock,
  }) : urls = [
         for (final u in urls)
           if (u.isNotEmpty) u,
       ],
       _clock = clock ?? DateTime.now;

  /// Gli indirizzi predefiniti ([kApiUrl], [kApiBackupUrl]) con il risveglio
  /// di Render acceso. Senza TRAFFIC_URL è spenta, come prima.
  static final ApiEndpoints shared = ApiEndpoints(
    kApiUrl.isEmpty ? const <String>[] : const [kApiUrl, kApiBackupUrl],
    wakeTimeout: ApiEndpoints.defaultWakeTimeout,
  );

  /// [shared] per gli indirizzi predefiniti; per altri indirizzi (i test)
  /// un'istanza nuova, senza risveglio, come prima.
  factory ApiEndpoints.forUrls(String baseUrl, String backupUrl) =>
      baseUrl == kApiUrl && backupUrl == kApiBackupUrl
      ? shared
      : ApiEndpoints(baseUrl.isEmpty ? const [] : [baseUrl, backupUrl]);

  /// Quanto si lascia stare la VM dopo un suo errore.
  static const Duration defaultPrimaryRetry = Duration(seconds: 60);

  /// Tempo massimo del risveglio di Render (si sveglia in circa un minuto).
  static const Duration defaultWakeTimeout = Duration(seconds: 60);

  /// Quanto una richiesta aspetta il risveglio prima di saltare la riserva.
  static const Duration defaultWakeWait = Duration(milliseconds: 1500);

  /// Per quanto una riserva che ha risposto bene si considera sveglia (Render
  /// Free dorme dopo 15 minuti senza richieste).
  static const Duration defaultAwakeFor = Duration(minutes: 10);

  final List<String> urls;

  /// Quanto resta in uso la riserva dopo che ha risposto.
  final Duration stick;

  /// Tempo massimo per il principale quando c'è una riserva da provare.
  final Duration primaryTimeout;

  /// Dopo un errore della VM, per quanto si va dritti alle riserve.
  final Duration primaryRetry;

  /// Tempo massimo del `GET /health` di risveglio; null = nessun risveglio
  /// (le riserve si usano subito, come prima).
  final Duration? wakeTimeout;

  /// Quanto una richiesta aspetta un risveglio in corso.
  final Duration wakeWait;

  /// Per quanto una riserva resta sveglia dopo una risposta riuscita.
  final Duration awakeFor;
  final DateTime Function() _clock;

  int _preferred = 0;
  DateTime? _until;

  /// Ora dell'ultimo errore della VM; null quando la VM ha risposto.
  DateTime? _primaryFailedAt;

  /// Fino a quando ogni riserva si considera sveglia.
  final Map<String, DateTime> _awakeUntil = {};

  /// Risvegli in corso, uno per riserva.
  final Map<String, Future<bool>> _wakes = {};

  bool get isEnabled => urls.isNotEmpty;

  /// I server nell'ordine in cui provarli adesso.
  List<String> get order {
    final until = _until;
    if (until == null || !_clock().isBefore(until) || _preferred == 0) {
      _preferred = 0;
      _until = null;
      return urls;
    }
    return [urls[_preferred], for (final u in urls) if (u != urls[_preferred]) u];
  }

  /// La VM ha sbagliato da meno di [primaryRetry].
  bool get _primaryPaused {
    final failedAt = _primaryFailedAt;
    return failedAt != null && _clock().isBefore(failedAt.add(primaryRetry));
  }

  /// Il server che ha risposto davvero. Il passaggio alla riserva dura
  /// [stick] da quando avviene: le risposte successive della riserva non lo
  /// allungano, così allo scadere si riprova il principale. Una riserva che
  /// risponde resta sveglia per altri [awakeFor].
  void succeeded(String url) {
    final i = urls.indexOf(url);
    if (i <= 0) {
      _preferred = 0;
      _until = null;
      if (i == 0) _primaryFailedAt = null;
      return;
    }
    _awakeUntil[url] = _clock().add(awakeFor);
    if (i != _preferred || _until == null) {
      _preferred = i;
      _until = _clock().add(stick);
    }
  }

  /// Codici per cui ha senso provare il server successivo.
  static bool isServerDown(int statusCode) =>
      statusCode == 500 || statusCode == 502 || statusCode == 504;

  /// GET con passaggio alla riserva. [build] fa l'indirizzo da un server.
  /// Lancia l'ultimo errore se nessun server risponde, o subito
  /// `StateError` se adesso non c'è nessun server da provare.
  Future<http.Response> get(
    http.Client client,
    Uri Function(String base) build, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    if (urls.isEmpty) throw StateError('Nessun server API');
    final primary = urls.first;
    final paused = _primaryPaused;
    final servers = [
      for (final u in order)
        if (!paused || u != primary) u,
    ];
    Object error = StateError('Server API non disponibili per ora');
    for (var i = 0; i < servers.length; i++) {
      final url = servers[i];
      final isPrimary = url == primary;
      if (!isPrimary && !await _ready(client, url)) continue;
      final last = i == servers.length - 1;
      final wait = !last && primaryTimeout < timeout ? primaryTimeout : timeout;
      try {
        final response = await client
            .get(build(url), headers: headers)
            .timeout(wait);
        if (isServerDown(response.statusCode)) {
          if (isPrimary) _primaryFailedAt = _clock();
          if (!last) {
            error = http.ClientException('HTTP ${response.statusCode}');
            continue;
          }
          return response;
        }
        if (isPrimary) _primaryFailedAt = null;
        if (response.statusCode < 500) succeeded(url);
        return response;
      } catch (e) {
        if (isPrimary) _primaryFailedAt = _clock();
        error = e;
      }
    }
    throw error;
  }

  /// La riserva [url] si può usare adesso: senza risveglio sempre; se è
  /// sveglia subito; altrimenti aspetta al massimo [wakeWait] il risveglio in
  /// corso (avviandolo se non c'è).
  Future<bool> _ready(http.Client client, String url) {
    if (wakeTimeout == null) return Future.value(true);
    final awakeUntil = _awakeUntil[url];
    if (awakeUntil != null && _clock().isBefore(awakeUntil)) {
      return Future.value(true);
    }
    return _wakes[url] ??= _wake(client, url);
  }

  /// Un `GET <url>/health` di risveglio con tempo massimo [wakeTimeout].
  /// Usa il client della richiesta che l'ha avviato: se viene chiuso (dispose)
  /// il risveglio fallisce e la richiesta dopo ne avvia un altro.
  ///
  /// Il risultato si aspetta al massimo [wakeWait] da quando il risveglio
  /// parte, e quel risultato vale per tutti: chi arriva quando l'attesa è già
  /// finita trova false e salta la riserva subito. Il risveglio intanto
  /// continua; quando finisce si toglie da [_wakes]: se è riuscito la riserva
  /// è sveglia, se è fallito la richiesta dopo ne avvia un altro.
  Future<bool> _wake(http.Client client, String url) {
    final inner = client
        .get(Uri.parse('$url/health'))
        .timeout(wakeTimeout!)
        .then((r) => r.statusCode == 200, onError: (Object _) => false)
        .then((ok) {
          if (ok) _awakeUntil[url] = _clock().add(awakeFor);
          _wakes.remove(url);
          return ok;
        });
    return inner.timeout(wakeWait, onTimeout: () => false);
  }
}
