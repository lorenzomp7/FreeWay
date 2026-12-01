import 'package:firebase_auth/firebase_auth.dart';

import 'backend.dart';

/// Fornisce il token di accesso da mandare al Worker, o `null` se non c'è.
typedef TokenProvider = Future<String?> Function();

/// Il token di Firebase di chi ha fatto l'accesso con un account (email o
/// Google). `null` per l'ospite senza account, per i vecchi account anonimi
/// e senza servizio dati: il Worker (traffico e servizi HERE) risponde solo
/// a chi ha un account.
Future<String?> accountToken() async {
  if (!Backend.available) return null;
  final user = FirebaseAuth.instance.currentUser;
  if (user == null || user.isAnonymous) return null;
  try {
    return await user.getIdToken();
  } catch (_) {
    return null;
  }
}
