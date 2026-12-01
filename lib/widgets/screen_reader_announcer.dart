import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

/// Spazio non separabile: rende diverso un messaggio uguale al precedente,
/// così la regione live lo annuncia di nuovo.
const String _nbsp = ' ';

/// Fa leggere [message] al lettore di schermo.
///
/// Sul web e su iOS ([MediaQueryData.supportsAnnounce]) lo manda subito e
/// restituisce `null`. Su Android l'annuncio diretto non è più supportato:
/// restituisce il testo da mettere nella [ScreenReaderLiveRegion], che
/// TalkBack legge quando cambia. Se è uguale a [previousLive] gli aggiunge
/// uno spazio non separabile, altrimenti non cambierebbe nulla.
String? announceToScreenReader(
  BuildContext context,
  String message, {
  String? previousLive,
}) {
  if (MediaQuery.supportsAnnounceOf(context)) {
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        message,
        TextDirection.ltr,
      ),
    );
    return null;
  }
  return message == previousLive ? '$message$_nbsp' : message;
}

/// Dopo quanto tempo la regione live si svuota. Non è un'animazione: serve
/// solo a non far rileggere a TalkBack un messaggio vecchio quando il fuoco
/// ci passa sopra.
const Duration kLiveRegionClearDelay = Duration(seconds: 5);

/// Il testo della [ScreenReaderLiveRegion], che si svuota da solo dopo
/// [clearAfter].
class LiveRegionText extends ChangeNotifier {
  LiveRegionText({this.clearAfter = kLiveRegionClearDelay});

  final Duration clearAfter;
  String _message = '';
  Timer? _timer;

  String get message => _message;

  /// Mostra [message] nella regione live (TalkBack lo legge).
  void show(String message) {
    _message = message;
    _timer?.cancel();
    _timer = Timer(clearAfter, () {
      _timer = null;
      _message = '';
      notifyListeners();
    });
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }
}

/// Regione live di 1 x 1 pixel: quando [message] cambia, TalkBack lo legge.
/// Va posta in un `Positioned(left: 0, top: 0, width: 1, height: 1)`.
class ScreenReaderLiveRegion extends StatelessWidget {
  const ScreenReaderLiveRegion({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    if (message.isEmpty) return const SizedBox(width: 1, height: 1);
    return Semantics(
      container: true,
      liveRegion: true,
      label: message,
      child: const SizedBox(width: 1, height: 1),
    );
  }
}
