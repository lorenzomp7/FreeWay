import 'package:flutter/foundation.dart';

/// «Continua come ospite»: si usa FreeWay senza account.
///
/// Non crea nessun account, nemmeno anonimo: l'ospite vede mappa, percorsi e
/// segnalazioni (lettura pubblica nelle regole Firestore), ma per segnalare,
/// votare o condividere un viaggio deve accedere. Vale finché la pagina resta
/// aperta; «Accedi» la chiude e riporta alla schermata di accesso.
class GuestSession {
  GuestSession._();

  static final ValueNotifier<bool> active = ValueNotifier<bool>(false);

  static void enter() => active.value = true;

  static void leave() => active.value = false;
}

/// Messaggio per l'ospite che prova a scrivere qualcosa.
const String kGuestNeedsAccount =
    'Per segnalare, votare o condividere serve un account: accedi con email '
    'o con Google.';
