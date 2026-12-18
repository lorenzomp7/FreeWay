import 'package:http/http.dart' as http;

import 'account_token.dart';
import 'api_endpoints.dart';
import 'traffic_service.dart' show kTrafficUrl;

/// openrouteservice tramite il server API di FreeWay
/// (`tools/traffic-worker`, `POST /ors/{profilo}`): la chiave resta sul
/// server, mai nell'app né nel sito.
///
/// Solo con un account ([accountToken]): l'ospite non fa nessuna richiesta e
/// i percorsi arrivano da Valhalla e OSRM. Il server ha tetti per persona e
/// al mese; quando li raggiunge, o se openrouteservice non risponde, dà 503 e
/// il chiamante passa ai servizi di sempre.
class OrsProxy {
  /// Con gli indirizzi predefiniti usa [ApiEndpoints.shared], lo stesso stato
  /// di traffico e HERE (VM giù, Render sveglio); [endpoints] lo sostituisce
  /// (test).
  OrsProxy({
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

  /// Il server API è configurato (TRAFFIC_URL).
  bool get isEnabled => _endpoints.isEnabled;

  /// Il server c'è e chi usa l'app ha un account.
  Future<bool> available() async {
    if (!isEnabled) return false;
    try {
      return await _token() != null;
    } catch (_) {
      return false;
    }
  }

  /// La risposta del server per il [profile] (`wheelchair` o `foot-walking`)
  /// con il corpo JSON [body] di openrouteservice, così com'è; null se non si
  /// può chiedere (ospite, nessun server) o la rete non risponde.
  Future<http.Response?> directions(String profile, String body) async {
    if (!isEnabled) return null;
    try {
      final token = await _token();
      if (token == null) return null;
      return await _endpoints.post(
        _client,
        (base) => Uri.parse(base).replace(path: '/ors/$profile'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
          'Accept': 'application/geo+json, application/json',
        },
        body: body,
        timeout: const Duration(seconds: 10),
        // Il server aspetta ORS al massimo 7 s: la VM ha 8 s per rispondere
        // 503 prima che l'app la scambi per «giù» e passi a Render.
        primaryTimeout: const Duration(seconds: 8),
      );
    } catch (_) {
      return null;
    }
  }
}
