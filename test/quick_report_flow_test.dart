// Le decisioni del flusso rapido (QuickReportFlow): id scelto prima, foto dopo
// «Annulla», in coda → confermata, chiusura a 30 secondi, operazioni in corso,
// messaggi. Nessun dato reale: solo punti e id di prova.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/obstacle.dart';
import 'package:freeway/services/obstacle_service.dart';
import 'package:freeway/services/quick_report_flow.dart';
import 'package:latlong2/latlong.dart';

const point = LatLng(45.5, 10.2);

QuickReportFlow started({
  bool queued = false,
  bool photoInDraft = false,
  DateTime Function()? clock,
}) {
  final flow = QuickReportFlow(id: 'r1');
  flow.begin(
    type: 'Gradino che rende impossibile il passaggio',
    point: point,
    userId: 'utente',
    photoInDraft: photoInDraft,
    queued: queued,
    clock: clock,
  );
  return flow;
}

Obstacle doc({bool pending = false, String id = 'r1'}) => Obstacle(
  id: id,
  position: point,
  type: 'Gradino che rende impossibile il passaggio',
  reportedAt: DateTime(2026),
  pending: pending,
);

void main() {
  group('id e foto', () {
    test("l'id è quello scelto prima e la sessione lo usa", () {
      final flow = started();
      expect(flow.id, 'r1');
      expect(flow.session!.id, 'r1');
    });

    test('skipPhoto: falso finché non si annulla, vero dopo «Annulla»', () {
      final flow = QuickReportFlow(id: 'r1');
      expect(flow.skipPhoto, isFalse); // la sessione non c'è ancora
      flow.begin(
        type: 't',
        point: point,
        userId: 'u',
        photoInDraft: true,
        queued: false,
      );
      expect(flow.skipPhoto, isFalse);
      flow.cancel();
      expect(flow.skipPhoto, isTrue);
    });

    test('foto partita: Annulla chiede di cancellare il file sul server', () {
      final flow = started();
      flow.beginOperation((s) => s.canAddPhoto);
      flow.photoUploadStarted(); // il caricamento è in corso, non finito
      final plan = flow.cancel()!;
      expect(plan.photoOnServer, isTrue);
      expect(plan.id, 'r1');
      expect(plan.userId, 'utente');
    });

    test('senza foto Annulla non tocca il server delle foto', () {
      expect(started().cancel()!.photoOnServer, isFalse);
    });

    test('foto nella bozza: potrebbe essere sul server', () {
      expect(started(photoInDraft: true).cancel()!.photoOnServer, isTrue);
    });

    test('foto arrivata dopo «Annulla»: niente «Foto aggiunta»', () {
      final flow = started();
      flow.beginOperation((s) => s.canAddPhoto);
      flow.photoUploadStarted();
      flow.cancel();
      expect(flow.photoUploaded(), isFalse);
      expect(flow.session!.photoAdded, isFalse);
    });

    test('foto arrivata su segnalazione viva: aggiunta', () {
      final flow = started();
      flow.photoUploadStarted();
      expect(flow.photoUploaded(), isTrue);
      expect(flow.session!.photoAdded, isTrue);
      expect(flow.session!.canAddPhoto, isFalse);
    });

    test('annullare due volte: la seconda non fa niente', () {
      final flow = started();
      expect(flow.cancel(), isNotNull);
      expect(flow.cancel(), isNull);
    });
  });

  group('in coda → confermata', () {
    test('un documento ancora in attesa la lascia in coda', () {
      final flow = started(queued: true);
      expect(flow.onObstacles([doc(pending: true)]), isFalse);
      expect(flow.session!.queued, isTrue);
    });

    test('il documento confermato la toglie dalla coda', () {
      final flow = started(queued: true);
      expect(
        flow.onObstacles([doc(pending: true, id: 'altro'), doc()]),
        isTrue,
      );
      expect(flow.session!.queued, isFalse);
    });

    test('un altro documento non la conferma', () {
      final flow = started(queued: true);
      expect(flow.onObstacles([doc(id: 'altro')]), isFalse);
      expect(flow.session!.queued, isTrue);
    });

    test('non in coda: niente da cambiare', () {
      expect(started().onObstacles([doc()]), isFalse);
    });
  });

  group('chiusura a 30 secondi', () {
    test('si ridisegna, poi chiude quando il tempo è finito', () {
      var now = DateTime(2026);
      final flow = started(clock: () => now);
      expect(flow.tick(), QuickTick.redraw);
      now = now.add(const Duration(seconds: 29));
      expect(flow.tick(), QuickTick.redraw);
      now = now.add(const Duration(seconds: 2));
      expect(flow.tick(), QuickTick.close);
    });

    test('in pausa (operazione in corso) il conto non avanza', () {
      var now = DateTime(2026);
      final flow = started(clock: () => now);
      expect(flow.beginOperation((s) => s.canAddNote), isTrue);
      now = now.add(const Duration(minutes: 5));
      expect(flow.tick(), QuickTick.redraw);
      flow.endOperation();
      expect(flow.tick(), QuickTick.redraw);
      now = now.add(const Duration(seconds: 31));
      expect(flow.tick(), QuickTick.close);
    });

    test('senza avviso chiude', () {
      expect(QuickReportFlow(id: 'x').tick(), QuickTick.close);
    });
  });

  group('operazioni in corso', () {
    test('una sola alla volta: la seconda è rifiutata', () {
      final flow = started();
      expect(flow.beginOperation((s) => s.canAddImpact), isTrue);
      expect(flow.beginOperation((s) => s.canAddNote), isFalse);
      expect(flow.beginOperation((s) => s.canAddImpact), isFalse);
      expect(flow.session!.paused, isTrue);
    });

    test('in corso le azioni dell\'avviso sono spente', () {
      final flow = started();
      flow.beginOperation((s) => s.canAddNote);
      final s = flow.session!;
      expect(s.canAddPhoto, isFalse);
      expect(s.canAddImpact, isFalse);
      expect(s.canAddNote, isFalse);
      flow.endOperation();
      expect(s.canAddImpact, isTrue);
      expect(s.paused, isFalse);
    });

    test('«Annulla» resta possibile durante il caricamento della foto', () {
      final flow = started();
      flow.beginOperation((s) => s.canAddPhoto);
      expect(flow.session!.canCancel, isTrue);
    });

    test('operazione non ammessa: non parte e non mette in pausa', () {
      final flow = started();
      flow.detailsSaved(impact: true);
      expect(flow.beginOperation((s) => s.canAddImpact), isFalse);
      expect(flow.session!.busy, isFalse);
      expect(flow.session!.paused, isFalse);
    });

    test('una nota vuota dopo la pulizia non conta come aggiunta', () {
      final flow = started();
      flow.detailsSaved(noteSaved: false);
      expect(flow.session!.noteAdded, isFalse);
      flow.detailsSaved(noteSaved: true);
      expect(flow.session!.noteAdded, isTrue);
    });
  });

  group('«Annulla» senza rete', () {
    test('la cancellazione finisce subito: fatto', () async {
      final outcome = await QuickReportFlow.runCancel(() async {});
      expect(outcome, CancelOutcome.done);
    });

    test('errore: non riuscito', () async {
      final outcome = await QuickReportFlow.runCancel(
        () => Future.error(StateError('no')),
      );
      expect(outcome, CancelOutcome.failed);
    });

    test(
      'senza risposta entro l\'attesa: in coda, con il messaggio giusto',
      () async {
        final never = Completer<void>();
        final outcome = await QuickReportFlow.runCancel(
          () => never.future,
          wait: const Duration(milliseconds: 20),
        );
        expect(outcome, CancelOutcome.queued);
        expect(
          QuickReportFlow.cancelText(outcome),
          'Annullata: si applica quando torni online.',
        );
        // Quando torna la rete la cancellazione parte da sola: niente da fare.
        never.complete();
      },
    );

    test('l\'attesa predefinita è di 5 secondi come waitForSave', () {
      expect(ObstacleService.confirmTimeout, const Duration(seconds: 5));
    });
  });

  group('scelta del messaggio', () {
    SubmitMessage msg({
      bool quick = true,
      bool queued = false,
      bool hasPhoto = false,
      String? photoProblem,
      bool remote = false,
      bool located = true,
    }) => QuickReportFlow.submitMessage(
      quick: quick,
      queued: queued,
      hasPhoto: hasPhoto,
      photoProblem: photoProblem,
      remote: remote,
      located: located,
    );

    test('in coda, con e senza foto', () {
      expect(msg(queued: true).kind, SubmitKind.queued);
      expect(msg(queued: true).text, isNot(contains('foto')));
      expect(msg(queued: true, hasPhoto: true).text, contains('la foto'));
    });

    test('foto non salvata', () {
      final m = msg(photoProblem: 'troppo grande');
      expect(m.kind, SubmitKind.photoProblem);
      expect(m.text, contains('troppo grande'));
    });

    test('da remoto, con e senza posizione', () {
      expect(msg(remote: true).text, contains('Eri lontano'));
      expect(
        msg(remote: true, located: false).text,
        contains('Senza posizione'),
      );
    });

    test('la coda vince sul resto', () {
      expect(msg(queued: true, remote: true).kind, SubmitKind.queued);
    });

    test('flusso rapido: niente «grazie» (lo dice l\'avviso)', () {
      final m = msg();
      expect(m.kind, SubmitKind.none);
      expect(m.text, isNull);
    });

    test('percorso completo: «grazie»', () {
      final m = msg(quick: false);
      expect(m.kind, SubmitKind.thanks);
      expect(m.text, 'Ostacolo segnalato. Grazie per il contributo!');
    });
  });

  group('operazioni sovrapposte (QA secondo giro)', () {
    test('una seconda operazione mentre ce n\'è una in corso è rifiutata', () {
      final flow = started();
      expect(flow.beginOperation((s) => true), isTrue);
      expect(flow.beginOperation((s) => true), isFalse);
      flow.endOperation();
      expect(flow.beginOperation((s) => true), isTrue);
    });

    test('un rifiuto di allowed non lascia l\'operazione in corso', () {
      final flow = started();
      expect(flow.beginOperation((s) => false), isFalse);
      expect(flow.session!.busy, isFalse);
      expect(flow.session!.paused, isFalse);
    });
  });
}
