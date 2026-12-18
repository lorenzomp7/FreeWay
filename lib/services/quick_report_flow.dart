import 'dart:async';

import 'package:latlong2/latlong.dart';

import '../models/obstacle.dart';
import 'obstacle_service.dart';
import 'quick_report.dart';

/// Cosa fare a ogni secondo con l'avviso di 30 secondi.
enum QuickTick { redraw, close }

/// Com'è finito «Annulla».
enum CancelOutcome { done, queued, failed }

/// Che tipo di messaggio dare dopo l'invio.
enum SubmitKind { queued, photoProblem, remote, thanks, none }

/// Messaggio dopo l'invio: [text] è `null` quando non serve dirne nessuno
/// (nel flusso rapido lo dice già l'avviso «Segnalazione inviata»).
class SubmitMessage {
  const SubmitMessage(this.kind, this.text);
  final SubmitKind kind;
  final String? text;
}

/// Le decisioni del flusso rapido (id scelto prima, foto dopo «Annulla»,
/// passaggio da «in coda» a «confermata», chiusura a 30 secondi, operazioni
/// in corso, messaggi) senza widget: `map_screen.dart` le usa e i test le
/// provano da soli.
class QuickReportFlow {
  QuickReportFlow({required this.id});

  /// Scelto prima di salvare: serve ad «Annulla» e a fermare la foto.
  final String id;
  QuickReportSession? session;

  /// Per `ObstacleService.add(skipPhoto:)`: dopo «Annulla» la foto non parte.
  bool get skipPhoto => session?.cancelled ?? false;

  /// Apre l'avviso a segnalazione salvata.
  QuickReportSession begin({
    required String type,
    required LatLng point,
    required String userId,
    required bool photoInDraft,
    required bool queued,
    DateTime Function()? clock,
  }) => session = QuickReportSession(
    id: id,
    type: type,
    point: point,
    userId: userId,
    photoInDraft: photoInDraft,
    queued: queued,
    clock: clock,
  );

  /// Con i dati nuovi: se la segnalazione in coda è stata confermata dal
  /// server non è più «in coda». `true` se è cambiato qualcosa.
  bool onObstacles(Iterable<Obstacle> obstacles) {
    final current = session;
    if (current == null || !current.queued) return false;
    for (final o in obstacles) {
      if (o.id == id) {
        if (o.pending) return false;
        current.queued = false;
        return true;
      }
    }
    return false;
  }

  /// Un secondo: a 30 secondi scaduti (e non in pausa) l'avviso si chiude.
  QuickTick tick() =>
      (session?.expired ?? true) ? QuickTick.close : QuickTick.redraw;

  /// Inizia un'operazione (foto, gravità, nota): `false` se non si può o se
  /// ce n'è già una in corso. Mette in pausa il conto dei secondi.
  bool beginOperation(bool Function(QuickReportSession s) allowed) {
    final current = session;
    if (current == null || current.busy || !allowed(current)) return false;
    current.busy = true;
    current.pause();
    return true;
  }

  void endOperation() {
    final current = session;
    if (current == null) return;
    current.busy = false;
    current.resume();
  }

  /// La foto sta per partire: da ora potrebbe stare sul server.
  void photoUploadStarted() => session?.photoUploadStarted = true;

  /// Foto arrivata sul server. `false` se nel frattempo la segnalazione è
  /// stata annullata: allora non si dice «Foto aggiunta».
  bool photoUploaded() {
    final current = session;
    if (current == null || current.cancelled) return false;
    current.photoAdded = true;
    return true;
  }

  /// Gravità e/o nota salvate. La nota conta solo se, pulita, non è vuota
  /// ([noteSaved]).
  void detailsSaved({bool impact = false, bool noteSaved = false}) {
    final current = session;
    if (current == null) return;
    if (impact) current.impactAdded = true;
    if (noteSaved) current.noteAdded = true;
  }

  /// «Annulla»: segna annullata e dice cosa chiedere a `remove`. `null` se
  /// non si può annullare.
  ({String id, String userId, bool photoOnServer})? cancel() {
    final current = session;
    if (current == null || !current.canCancel) return null;
    current.markCancelled();
    return (
      id: id,
      userId: current.userId,
      photoOnServer: current.photoMayBeOnServer,
    );
  }

  /// Esegue [remove] e aspetta al massimo [wait]: senza rete la conferma non
  /// arriva e la cancellazione resta in coda sul telefono (`queued`).
  static Future<CancelOutcome> runCancel(
    Future<void> Function() remove, {
    Duration wait = ObstacleService.confirmTimeout,
  }) {
    final result = Completer<CancelOutcome>();
    final timer = Timer(wait, () {
      if (!result.isCompleted) result.complete(CancelOutcome.queued);
    });
    remove().then(
      (_) {
        timer.cancel();
        if (!result.isCompleted) result.complete(CancelOutcome.done);
      },
      onError: (Object _) {
        timer.cancel();
        if (!result.isCompleted) result.complete(CancelOutcome.failed);
      },
    );
    return result.future;
  }

  static String cancelText(CancelOutcome outcome) => switch (outcome) {
    CancelOutcome.done => 'Segnalazione annullata.',
    CancelOutcome.queued => 'Annullata: si applica quando torni online.',
    CancelOutcome.failed =>
      "Non è stato possibile annullare. Puoi eliminarla dalla scheda "
          "dell'ostacolo.",
  };

  /// Quale messaggio dare dopo l'invio. [quick]: scheda rapida (il «grazie»
  /// lo dice l'avviso).
  static SubmitMessage submitMessage({
    required bool quick,
    required bool queued,
    required bool hasPhoto,
    String? photoProblem,
    required bool remote,
    required bool located,
  }) {
    if (queued) {
      return SubmitMessage(
        SubmitKind.queued,
        hasPhoto
            ? 'Segnalazione salvata sul telefono: verrà inviata quando torni '
                  "online (la foto, solo con l'app aperta)"
            : 'Segnalazione salvata sul telefono: verrà inviata quando torni '
                  'online',
      );
    }
    if (photoProblem != null) {
      return SubmitMessage(
        SubmitKind.photoProblem,
        'Ostacolo segnalato, ma la foto non è stata salvata. Motivo: '
        '$photoProblem. Grazie per il contributo!',
      );
    }
    if (remote) {
      return SubmitMessage(
        SubmitKind.remote,
        located
            ? 'Ostacolo segnalato. Eri lontano dal punto scelto: resterà '
                  '"Segnalata da remoto" finché qualcuno non la conferma sul '
                  'posto.'
            : 'Ostacolo segnalato. Senza posizione la segnalazione vale da '
                  'lontano: resterà "Segnalata da remoto" finché qualcuno non '
                  'la conferma sul posto.',
      );
    }
    return quick
        ? const SubmitMessage(SubmitKind.none, null)
        : const SubmitMessage(
            SubmitKind.thanks,
            'Ostacolo segnalato. Grazie per il contributo!',
          );
  }
}
