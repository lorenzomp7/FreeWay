import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'account_token.dart';
import 'api_endpoints.dart';

/// Le foto delle segnalazioni sul server API (`/api/foto/<id>`, vedi
/// `tools/traffic-worker/foto.mjs`): i file stanno sulla VM, non su Firestore.
/// Si invia e si cancella solo sulla VM ([kApiUrl]): Render non ha disco. La
/// lettura passa da [ApiEndpoints] come gli altri servizi.
class PhotoApi {
  PhotoApi({
    String baseUrl = kApiUrl,
    String backupUrl = kApiBackupUrl,
    http.Client? client,
    TokenProvider token = accountToken,
    ApiEndpoints? endpoints,
    this.uploadTimeout = const Duration(seconds: 30),
    this.downloadTimeout = const Duration(seconds: 15),
  }) : _baseUrl = baseUrl,
       _endpoints =
           endpoints ??
           ApiEndpoints.forUrls(baseUrl, backupUrl, probeClient: client),
       _client = client ?? http.Client(),
       _token = token;

  /// Motivo quando il server delle foto non risponde o è spento.
  static const String unavailable = 'foto non disponibili ora';

  /// Tempo massimo dell'invio di una foto.
  final Duration uploadTimeout;

  /// Tempo massimo per ogni server nella lettura di una foto.
  final Duration downloadTimeout;

  final String _baseUrl;
  final ApiEndpoints _endpoints;
  final http.Client _client;
  final TokenProvider _token;

  static Uri _uri(String base, String id) =>
      Uri.parse(base).replace(path: '/api/foto/$id');

  /// Invia la foto [bytes] (JPEG già ripulito) della segnalazione [id]. `null`
  /// se il server l'ha salvata; altrimenti il motivo per cui non è stata
  /// salvata. Senza account non parte nessuna richiesta.
  Future<String?> upload(String id, Uint8List bytes) async {
    if (_baseUrl.isEmpty) return unavailable;
    final token = await _token();
    if (token == null) return 'serve un account per inviare la foto';
    try {
      final response = await _client
          .post(
            _uri(_baseUrl, id),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'image/jpeg',
            },
            body: bytes,
          )
          .timeout(uploadTimeout);
      if (response.statusCode == 201 || response.statusCode == 200) return null;
      final reason = utf8
          .decode(response.bodyBytes, allowMalformed: true)
          .trim();
      if (reason.isNotEmpty) return reason;
      return response.statusCode == 429 || response.statusCode == 503
          ? unavailable
          : 'la foto non è stata accettata dal server';
    } catch (_) {
      return unavailable;
    }
  }

  /// La foto della segnalazione [id], o `null` se non c'è, il server non la
  /// dà (503: per esempio la riserva senza disco) o non si riesce a leggere.
  /// Il token, se c'è, serve per le foto nascoste in attesa di controllo.
  Future<Uint8List?> download(String id) async {
    if (!_endpoints.isEnabled) return null;
    try {
      final token = await _token();
      final response = await _endpoints.get(
        _client,
        (base) => _uri(base, id),
        headers: {if (token != null) 'Authorization': 'Bearer $token'},
        timeout: downloadTimeout,
      );
      return response.statusCode == 200 ? response.bodyBytes : null;
    } catch (_) {
      return null;
    }
  }

  /// Chiede alla VM di cancellare il file della foto di [id]; il server lo fa
  /// solo se la segnalazione non ha più la foto attiva. `true` se il file non
  /// c'è più.
  Future<bool> delete(String id) async {
    if (_baseUrl.isEmpty) return false;
    final token = await _token();
    if (token == null) return false;
    try {
      final response = await _client
          .delete(
            _uri(_baseUrl, id),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(uploadTimeout);
      return response.statusCode == 200 ||
          response.statusCode == 204 ||
          response.statusCode == 404;
    } catch (_) {
      return false;
    }
  }

  void dispose() => _client.close();
}
