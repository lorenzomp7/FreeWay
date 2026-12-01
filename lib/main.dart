import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import 'firebase_options.dart';
import 'screens/login_screen.dart';
import 'screens/map_screen.dart';
import 'screens/trip_viewer_screen.dart';
import 'services/backend.dart';
import 'services/guest_session.dart';
import 'theme/app_theme.dart';
import 'widgets/common.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Sul web Flutter attiva il supporto ai lettori di schermo solo dopo un clic
  // su un pulsante nascosto: per un'app sull'accessibilità lo attiviamo subito.
  if (kIsWeb) SemanticsBinding.instance.ensureSemantics();
  // Senza un progetto Firebase l'app funziona lo stesso: mappa, percorsi e
  // navigazione non ne hanno bisogno; restano spente le funzioni condivise.
  if (DefaultFirebaseOptions.isConfigured) {
    try {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
      Backend.markAvailable();
      await _activateAppCheck();
    } catch (_) {
      // Se Firebase non parte, l'app resta usabile senza account.
    }
  }
  runApp(const FreeWayApp());
}

/// Chiave del sito reCAPTCHA Enterprise per Firebase App Check, passata in
/// fase di build con `--dart-define=RECAPTCHA_SITE_KEY=...`.
const String kRecaptchaSiteKey = String.fromEnvironment('RECAPTCHA_SITE_KEY');

/// App Check fa sì che Firestore e Auth accettino solo richieste che arrivano
/// davvero dall'app. Senza chiave l'app funziona come prima.
Future<void> _activateAppCheck() async {
  if (!kIsWeb || kRecaptchaSiteKey.isEmpty) return;
  try {
    await FirebaseAppCheck.instance.activate(
      providerWeb: ReCaptchaEnterpriseProvider(kRecaptchaSiteKey),
    );
  } catch (_) {
    // Se reCAPTCHA non si carica l'app parte comunque; con l'applicazione
    // forzata attiva in console le richieste verranno però rifiutate.
  }
}

/// Colore delle barre del telefono e del browser per il tema [brightness]:
/// lo sfondo dell'app. Sul web Flutter lo scrive nel meta `theme-color`; senza
/// questo userebbe il rosso del marchio e l'app installata avrebbe bordi rossi.
@visibleForTesting
Color systemBarColor(Brightness brightness) => brightness == Brightness.dark
    ? AppColors.dark.background
    : AppColors.light.background;

class FreeWayApp extends StatefulWidget {
  const FreeWayApp({super.key});

  @override
  State<FreeWayApp> createState() => _FreeWayAppState();
}

class _FreeWayAppState extends State<FreeWayApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Il tema segue quello del telefono: cambia anche il colore delle barre.
  @override
  void didChangePlatformBrightness() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final brightness =
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
    return MaterialApp(
      title: 'FreeWay',
      color: systemBarColor(brightness),
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(AppColors.light, Brightness.light),
      darkTheme: buildAppTheme(AppColors.dark, Brightness.dark),
      themeMode: ThemeMode.system,
      home: homeFor(
        backend: Backend.available,
        tripId: Uri.base.queryParameters['viaggio'],
      ),
    );
  }
}

/// La prima schermata. Con `?viaggio=id` si apre il viaggio condiviso, senza
/// accesso. Senza servizio dati non ci sono né account né viaggi condivisi:
/// si apre subito la mappa.
@visibleForTesting
Widget homeFor({required bool backend, String? tripId}) {
  if (!backend) return const MapScreen();
  if (tripId == null || tripId.isEmpty) return const AuthGate();
  return Builder(
    builder: (context) => TripViewerScreen(
      tripId: tripId,
      onOpenApp: () => Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => const AuthGate()),
      ),
    ),
  );
}

/// Mostra la mappa se l'utente ha effettuato l'accesso o è entrato come
/// ospite (senza account, vedi [GuestSession]), altrimenti il login.
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const SplashScreen();
        }
        // «Accedi» dall'ospite chiude prima la sessione ospite, quindi chi
        // accede non resta anche ospite.
        final signedIn = snapshot.data != null;
        return ValueListenableBuilder<bool>(
          valueListenable: GuestSession.active,
          builder: (context, guest, _) => gateScreen(
            signedIn: signedIn,
            guest: guest,
          ),
        );
      },
    );
  }
}

/// Mappa con l'accesso o da ospite, altrimenti la schermata di accesso.
@visibleForTesting
Widget gateScreen({required bool signedIn, required bool guest}) =>
    signedIn || guest ? const MapScreen() : const LoginScreen();

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Scaffold(
      backgroundColor: colors.background,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AppLogo(height: 70),
            const SizedBox(height: 24),
            SizedBox(
              width: 120,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  minHeight: 4,
                  backgroundColor: colors.surfaceMuted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
