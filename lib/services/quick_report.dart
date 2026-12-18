import 'package:latlong2/latlong.dart';

/// Stato dell'avviso che resta aperto 30 secondi dopo l'invio rapido di una
/// segnalazione: quanto tempo manca, se è in pausa (mentre è aperta una
/// scheda per aggiungere un dettaglio) e cosa si può ancora fare.
class QuickReportSession {
  QuickReportSession({
    required this.id,
    required this.type,
    required this.point,
    required this.userId,
    this.photoInDraft = false,
    this.queued = false,
    this.window = const Duration(seconds: 30),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    _resumedAt = _clock();
  }

  final String id;
  final String type;
  final String userId;
  final LatLng point;

  /// La foto è partita insieme alla segnalazione.
  final bool photoInDraft;

  /// Salvata sul telefono, non ancora confermata dal server.
  bool queued;
  final Duration window;
  final DateTime Function() _clock;

  /// Foto, gravità e nota si aggiungono una volta sola ciascuna.
  bool photoAdded = false;
  bool impactAdded = false;
  bool noteAdded = false;

  /// Un'operazione (foto, gravità o nota) è in corso: le altre azioni
  /// dell'avviso restano spente finché non finisce.
  bool busy = false;

  /// La foto è partita (o sta partendo) verso il server: da qui «Annulla»
  /// deve chiedere di cancellare anche il file.
  bool photoUploadStarted = false;

  bool _cancelled = false;
  Duration _used = Duration.zero;
  DateTime? _resumedAt;

  bool get cancelled => _cancelled;
  bool get paused => _resumedAt == null;

  /// Ferma il conto: il tempo in pausa non conta.
  void pause() {
    final since = _resumedAt;
    if (since == null) return;
    _used += _clock().difference(since);
    _resumedAt = null;
  }

  void resume() {
    _resumedAt ??= _clock();
  }

  /// Tempo che resta, mai negativo.
  Duration get remaining {
    final since = _resumedAt;
    final used = since == null ? _used : _used + _clock().difference(since);
    final left = window - used;
    return left.isNegative ? Duration.zero : left;
  }

  /// Secondi che restano, per eccesso (per il testo).
  int get secondsLeft => (remaining.inMilliseconds + 999) ~/ 1000;

  bool get expired => remaining == Duration.zero && !paused;

  bool get _open => !cancelled && !expired;

  bool get canAddPhoto => _open && !busy && !photoInDraft && !photoAdded;
  bool get canAddImpact => _open && !busy && !impactAdded;
  bool get canAddNote => _open && !busy && !noteAdded;
  bool get canCancel => _open;

  /// Una foto può essere già sul server (da cancellare con la segnalazione).
  bool get photoMayBeOnServer =>
      photoInDraft || photoAdded || photoUploadStarted;

  void markCancelled() => _cancelled = true;
}
