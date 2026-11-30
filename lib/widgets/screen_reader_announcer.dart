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
