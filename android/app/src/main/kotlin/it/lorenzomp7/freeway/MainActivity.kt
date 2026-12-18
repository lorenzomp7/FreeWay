package it.lorenzomp7.freeway

import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Apre nel browser solo indirizzi https:// (informativa sulla privacy).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "freeway/link")
            .setMethodCallHandler { call, result ->
                val url = call.arguments as? String
                if (call.method == "open" && url != null && url.startsWith("https://")) {
                    try {
                        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("no_browser", "Nessun browser disponibile", null)
                    }
                } else {
                    result.notImplemented()
                }
            }
    }
}
