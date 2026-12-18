import 'package:flutter/services.dart';

/// Nell'APK apre [url] con il browser, tramite il canale `freeway/link`
/// (MainActivity). Dove il canale non c'è (test, desktop) non fa nulla.
const MethodChannel _channel = MethodChannel('freeway/link');

void openLink(String url) {
  _open(url);
}

Future<void> _open(String url) async {
  try {
    await _channel.invokeMethod<void>('open', url);
  } catch (_) {
    // MissingPluginException o nessun browser: il link resta consultabile.
  }
}
