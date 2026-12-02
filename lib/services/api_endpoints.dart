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
/// Se il principale non risponde (errore di rete, tempo scaduto, 500, 502,
/// 504) la stessa richiesta va al successivo; quello che ha risposto resta il
/// primo per [stick], poi si riprova il principale. I rifiuti veri (accesso
/// mancante, tetti raggiunti, parametri sbagliati) non passano alla riserva:
/// lì la risposta sarebbe la stessa e consumerebbe la sua quota.
class ApiEndpoints {
  ApiEndpoints(
    Iterable<String> urls, {
    this.stick = const Duration(minutes: 5),
    this.primaryTimeout = const Duration(seconds: 4),
    DateTime Function()? clock,
  }) : urls = [
         for (final u in urls)
           if (u.isNotEmpty) u,
       ],
       _clock = clock ?? DateTime.now;

  final List<String> urls;

  /// Quanto resta in uso la riserva dopo che ha risposto.
  final Duration stick;

  /// Tempo massimo per il principale quando c'è una riserva da provare.
  final Duration primaryTimeout;
  final DateTime Function() _clock;

  int _preferred = 0;
  DateTime? _until;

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

  /// Il server che ha risposto davvero. Il passaggio alla riserva dura
  /// [stick] da quando avviene: le risposte successive della riserva non lo
  /// allungano, così allo scadere si riprova il principale.
  void succeeded(String url) {
    final i = urls.indexOf(url);
    if (i <= 0) {
      _preferred = 0;
      _until = null;
    } else if (i != _preferred || _until == null) {
      _preferred = i;
      _until = _clock().add(stick);
    }
  }

  /// Codici per cui ha senso provare il server successivo.
  static bool isServerDown(int statusCode) =>
      statusCode == 500 || statusCode == 502 || statusCode == 504;

  /// GET con passaggio alla riserva. [build] fa l'indirizzo da un server.
  /// Lancia l'ultimo errore se nessun server risponde.
  Future<http.Response> get(
    http.Client client,
    Uri Function(String base) build, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final servers = order;
    if (servers.isEmpty) throw StateError('Nessun server API');
    Object error = StateError('Nessun server API');
    for (var i = 0; i < servers.length; i++) {
      final last = i == servers.length - 1;
      final wait = !last && primaryTimeout < timeout ? primaryTimeout : timeout;
      try {
        final response = await client
            .get(build(servers[i]), headers: headers)
            .timeout(wait);
        if (!last && isServerDown(response.statusCode)) {
          error = http.ClientException('HTTP ${response.statusCode}');
          continue;
        }
        if (!isServerDown(response.statusCode)) succeeded(servers[i]);
        return response;
      } catch (e) {
        error = e;
      }
    }
    throw error;
  }
}
