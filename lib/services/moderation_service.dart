import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../models/obstacle.dart';
import 'obstacle_service.dart' show withUpdatedAt;

// Segnalazione di foto e segnalazioni non affidabili (punti 33 e 59).
//
// Chi segnala scrive un documento `moderazione/{idSegnalazione}_{uid}` col
// motivo e, nella stessa scrittura, aggiunge il proprio uid alla
// segnalazione (photoFlaggedBy o unreliableBy) e aggiorna `limiti/{uid}`
// (una segnalazione di contenuti ogni 30 secondi). Le regole di Firestore
// controllano che le tre scritture siano coerenti.
//
// - «Persona o targa riconoscibile» e «Contenuto offensivo» nascondono la
//   foto alla prima segnalazione se chi segnala ha un account registrato,
//   finché l'amministratore non l'ha già controllata e tenuta (photoReview
//   'ok'): da lì ne servono due. Da un ospite contano come una delle due.
// - «Non pertinente» e «Non aggiornata» la nascondono con due persone
//   diverse, di cui almeno una con un account registrato (D1).
// - Una foto già nascosta non si segnala più.
// - «Falsa o non affidabile» abbassa l'affidabilità mostrata (peso 0,5) e
//   non nasconde nulla.
//
// L'amministratore è chi ha un documento `amministratori/{uid}`, creato a
// mano dalla console di Firebase (vedi docs/firebase-setup.md).

/// Motivo di una segnalazione di contenuti.
enum FlagReason {
  person(
    'persona',
    'Si riconosce una persona o una targa',
    photo: true,
    immediate: true,
  ),
  offensive('offensiva', 'Contenuto offensivo', photo: true, immediate: true),
  unrelated('non_pertinente', "La foto non c'entra con l'ostacolo", photo: true),
  outdated('non_aggiornata', 'La foto non è aggiornata', photo: true),
  unreliable(
    'falsa',
    'La segnalazione è falsa o non affidabile',
    photo: false,
  );

  const FlagReason(
    this.id,
    this.label, {
    required this.photo,
    this.immediate = false,
  });

  /// Valore salvato in `moderazione` (campo `reason`).
  final String id;
  final String label;

  /// Riguarda la foto (altrimenti la segnalazione).
  final bool photo;

  /// Nasconde la foto già alla prima segnalazione.
  final bool immediate;

  static FlagReason? fromId(Object? id) {
    for (final reason in values) {
      if (reason.id == id) return reason;
    }
    return null;
  }
}

/// Esito di [ModerationService.flag].
enum FlagOutcome {
  /// La foto è nascosta ora, in attesa di controllo.
  photoHidden,

  /// La foto resta visibile finché un'altra persona non la segnala.
  photoNeedsAnother,

  /// La segnalazione risulta meno affidabile.
  lessReliable,
}

/// La segnalazione è cambiata mentre si inviava la segnalazione di
/// contenuti (per esempio un'altra persona ha nascosto la foto), anche
/// dopo aver riletto il documento e riprovato.
class FlagConflictException implements Exception {
  const FlagConflictException();

  @override
  String toString() => 'La segnalazione è cambiata nel frattempo';
}

/// Le regole hanno rifiutato la segnalazione di contenuti perché la
/// precedente è di meno di 30 secondi fa (`limiti/{uid}.lastFlagAt`).
class FlagTooSoonException implements Exception {
  const FlagTooSoonException();

  @override
  String toString() => 'Segnalazione di contenuti troppo ravvicinata';
}

/// Una segnalazione da controllare nella vista dell'amministratore.
typedef ModerationFlag = ({
  String userId,
  FlagReason? reason,
  DateTime? at,
  bool guest,
});

class ModerationService {
  ModerationService(this._firestore);

  final FirebaseFirestore _firestore;

  /// Intervallo minimo tra due segnalazioni di contenuti, come nelle regole.
  static const Duration flagInterval = Duration(seconds: 30);

  /// Al massimo così tante segnalazioni di un gruppo si dicono non
  /// affidabili in una volta: le regole fanno alcune letture per ognuna, e
  /// una scrittura ne ammette al massimo 20.
  static const int maxUnreliableTargets = 3;

  CollectionReference<Map<String, dynamic>> get _flags =>
      _firestore.collection('moderazione');

  CollectionReference<Map<String, dynamic>> get _reports =>
      _firestore.collection('segnalazioni');

  /// Id del documento di moderazione: uno per segnalazione e persona.
  static String flagId(String reportId, String uid) => '${reportId}_$uid';

  /// Campi di `moderazione/{flagId}`. [timestamp] serve ai test: di norma è
  /// l'ora del server.
  @visibleForTesting
  static Map<String, Object?> flagData(
    String reportId,
    String uid,
    FlagReason reason, {
    required bool guest,
    Object? timestamp,
  }) => {
    'reportId': reportId,
    'userId': uid,
    'reason': reason.id,
    'timestamp': timestamp ?? FieldValue.serverTimestamp(),
    'guest': guest,
  };

  /// Se la segnalazione della foto di [doc] per [reason] la nasconde subito:
  /// un motivo grave da un account registrato non ancora controllato (D1,
  /// D2), oppure la seconda persona con almeno un account tra le due (D1).
  /// Il motivo grave di un ospite conta come una segnalazione normale.
  @visibleForTesting
  static bool hidesPhotoNow(
    Obstacle doc,
    FlagReason reason, {
    required bool guest,
  }) {
    if (!reason.photo) return false;
    if (reason.immediate && !guest && doc.photoReview != 'ok') return true;
    final flaggers = doc.photoFlaggedBy.length + 1;
    final registered = doc.photoFlagRegistered || !guest;
    return flaggers >= 2 && registered;
  }

  /// [uid] segnala [obstacle] per [reason] (ospite se [guest]). Un motivo
  /// della foto va alla segnalazione con la foto ([Obstacle.photoDocument]);
  /// «falsa» a ognuna delle segnalazioni altrui del gruppo, con un documento
  /// di moderazione ciascuna. Tutto in una scrittura.
  ///
  /// Se le regole rifiutano la scrittura (di solito perché nel frattempo la
  /// segnalazione è cambiata), rilegge i documenti e riprova una volta; se
  /// non si può più segnalare o la scrittura viene rifiutata di nuovo,
  /// lancia [FlagConflictException].
  Future<FlagOutcome> flag(
    Obstacle obstacle,
    String uid,
    FlagReason reason, {
    required bool guest,
  }) async {
    try {
      return await _flagOnce(obstacle, uid, reason, guest: guest);
    } on FirebaseException catch (error) {
      if (error.code != 'permission-denied') rethrow;
    }
    // Il rifiuto per il limite di 30 secondi non è un conflitto.
    if (isTooSoon(await _lastFlagAt(uid), DateTime.now())) {
      throw const FlagTooSoonException();
    }
    final fresh = await _reread(obstacle);
    if (fresh == null ||
        !(reason.photo
            ? fresh.canFlagPhotoBy(uid)
            : fresh.canFlagReportBy(uid))) {
      throw const FlagConflictException();
    }
    try {
      return await _flagOnce(fresh, uid, reason, guest: guest);
    } on FirebaseException catch (error) {
      if (error.code != 'permission-denied') rethrow;
      if (isTooSoon(await _lastFlagAt(uid), DateTime.now())) {
        throw const FlagTooSoonException();
      }
      throw const FlagConflictException();
    }
  }

  /// L'ultima segnalazione di contenuti di [uid] secondo `limiti/{uid}`
  /// (`null` se non c'è o non si legge).
  Future<DateTime?> _lastFlagAt(String uid) async {
    try {
      final snapshot = await _firestore.collection('limiti').doc(uid).get();
      final value = snapshot.data()?['lastFlagAt'];
      return value is Timestamp ? value.toDate() : null;
    } catch (_) {
      return null;
    }
  }

  /// Con l'ultima segnalazione di contenuti a [last] le regole rifiutano
  /// adesso ([now]) per il limite di [flagInterval]. Un secondo di margine
  /// per la differenza tra l'orologio del dispositivo e quello del server.
  @visibleForTesting
  static bool isTooSoon(DateTime? last, DateTime now) =>
      last != null &&
      now.difference(last) < flagInterval + const Duration(seconds: 1);

  /// Le segnalazioni di [obstacle] come sono ora su Firestore (`null` se
  /// non ne resta nessuna).
  Future<Obstacle?> _reread(Obstacle obstacle) async {
    final docs = <Obstacle>[];
    for (final d in obstacle.documents) {
      final snapshot = await _reports.doc(d.id).get();
      final data = snapshot.data();
      // Una segnalazione rimossa non si segnala più.
      if (data != null && data['stato'] != 'rimossa') {
        docs.add(Obstacle.fromMap(d.id, data));
      }
    }
    return docs.isEmpty ? null : Obstacle.merged(docs);
  }

  Future<FlagOutcome> _flagOnce(
    Obstacle obstacle,
    String uid,
    FlagReason reason, {
    required bool guest,
  }) async {
    final batch = _firestore.batch();
    FlagOutcome outcome;
    if (reason.photo) {
      final doc = obstacle.photoDocument;
      if (doc == null) throw StateError('Nessuna foto da segnalare');
      final hides = hidesPhotoNow(doc, reason, guest: guest);
      batch
        ..set(
          _flags.doc(flagId(doc.id, uid)),
          flagData(doc.id, uid, reason, guest: guest),
        )
        ..update(
          _reports.doc(doc.id),
          withUpdatedAt({
            'photoFlaggedBy': FieldValue.arrayUnion([uid]),
            'photoFlagRegistered': doc.photoFlagRegistered || !guest,
            'photoHidden': hides,
          }),
        );
      outcome = hides ? FlagOutcome.photoHidden : FlagOutcome.photoNeedsAnother;
    } else {
      final targets = obstacle
          .unreliableTargetsFor(uid)
          .take(maxUnreliableTargets)
          .toList();
      if (targets.isEmpty) throw StateError('Niente da segnalare');
      for (final doc in targets) {
        batch
          ..set(
            _flags.doc(flagId(doc.id, uid)),
            flagData(doc.id, uid, reason, guest: guest),
          )
          ..update(
            _reports.doc(doc.id),
            withUpdatedAt({
              'unreliableBy': FieldValue.arrayUnion([uid]),
            }),
          );
      }
      outcome = FlagOutcome.lessReliable;
    }
    batch.set(
      _firestore.collection('limiti').doc(uid),
      {'lastFlagAt': FieldValue.serverTimestamp()},
      SetOptions(merge: true),
    );
    await batch.commit();
    return outcome;
  }

  /// [uid] è un amministratore (ha un documento `amministratori/{uid}`).
  Future<bool> isAdmin(String uid) async {
    try {
      final snapshot = await _firestore
          .collection('amministratori')
          .doc(uid)
          .get();
      return snapshot.exists;
    } catch (_) {
      return false;
    }
  }

  /// Le segnalazioni di contenuti fatte su [reportId] (solo per
  /// l'amministratore).
  Future<List<ModerationFlag>> flagsFor(String reportId) async {
    final snapshot = await _flags.where('reportId', isEqualTo: reportId).get();
    return [
      for (final d in snapshot.docs)
        (
          userId: d.data()['userId'] as String? ?? '',
          reason: FlagReason.fromId(d.data()['reason']),
          at: switch (d.data()['timestamp']) {
            final Timestamp t => t.toDate(),
            _ => null,
          },
          guest: d.data()['guest'] == true,
        ),
    ];
  }

  Map<String, Object?> _review(String review) => {
    'photoReview': review,
    'photoReviewedAt': FieldValue.serverTimestamp(),
  };

  /// Cancella, a gruppi di 10 (per ognuno le regole leggono se si è
  /// amministratori), i documenti di moderazione di [reportId]; con
  /// [photoOnly] solo quelli dei motivi della foto.
  Future<void> _deleteFlags(String reportId, {bool photoOnly = false}) async {
    final snapshot = await _flags.where('reportId', isEqualTo: reportId).get();
    final docs = [
      for (final d in snapshot.docs)
        if (!photoOnly ||
            (FlagReason.fromId(d.data()['reason'])?.photo ?? true))
          d,
    ];
    for (var i = 0; i < docs.length; i += 10) {
      final chunk = _firestore.batch();
      for (final d in docs.skip(i).take(10)) {
        chunk.delete(d.reference);
      }
      await chunk.commit();
    }
  }

  /// Gli elenchi di chi ha segnalato la foto, azzerati.
  static const Map<String, Object?> _noPhotoFlags = {
    'photoFlaggedBy': <String>[],
    'photoFlagRegistered': false,
  };

  /// «Mostra di nuovo la foto»: la foto torna visibile e le segnalazioni
  /// della foto ripartono da zero; poi si cancellano anche i loro documenti
  /// di moderazione, così chi l'aveva segnalata può farlo di nuovo. Da qui
  /// ne servono due anche per i motivi gravi (D2).
  Future<void> keepPhoto(String reportId) async {
    await _reports.doc(reportId).update(
      withUpdatedAt({
        'photoHidden': false,
        ..._noPhotoFlags,
        ..._review('ok'),
      }),
    );
    await _deleteFlags(reportId, photoOnly: true);
  }

  /// «Elimina la foto»: la foto si cancella, la segnalazione resta; poi le
  /// segnalazioni della foto si archiviano, così esce da «Da controllare».
  Future<void> deletePhoto(String reportId) async {
    final batch = _firestore.batch()
      ..delete(_firestore.collection('foto').doc(reportId))
      ..update(
        _reports.doc(reportId),
        withUpdatedAt({
          'hasPhoto': false,
          'photoHidden': false,
          ..._noPhotoFlags,
          ..._review('rimossa'),
        }),
      );
    await batch.commit();
    await _deleteFlags(reportId, photoOnly: true);
  }

  /// «Togli la segnalazione dalla mappa»: diventa risolta a nome
  /// dell'amministratore, come «L'ostacolo non c'è più»; poi le sue
  /// segnalazioni di contenuti si archiviano. Se è già risolta (per esempio
  /// a un nuovo tentativo dopo che la cancellazione dei documenti di
  /// moderazione si era fermata a metà) si passa subito a quella.
  Future<void> dismissReport(String reportId, String adminUid) async {
    final snapshot = await _reports.doc(reportId).get();
    if (needsDismissUpdate(snapshot.data())) {
      await _reports.doc(reportId).update(
        withUpdatedAt({
          'resolvedAt': FieldValue.serverTimestamp(),
          'resolvedBy': adminUid,
          ..._noPhotoFlags,
          'unreliableBy': <String>[],
        }),
      );
    }
    await _deleteFlags(reportId);
  }

  /// La segnalazione con i dati [data] va ancora risolta: esiste e non ha
  /// né `resolvedAt` né `resolvedBy` (le regole rifiutano una seconda
  /// risoluzione).
  @visibleForTesting
  static bool needsDismissUpdate(Map<String, dynamic>? data) =>
      data != null && data['resolvedAt'] == null && data['resolvedBy'] == null;

  /// I campi che «Archivia le segnalazioni» azzera, solo quelli che in
  /// [report] non sono già vuoti (vuoto se non c'è niente da cambiare).
  @visibleForTesting
  static Map<String, Object?> clearedFields(Obstacle report) => {
    if (report.photoFlaggedBy.isNotEmpty) 'photoFlaggedBy': <String>[],
    if (report.photoFlagRegistered) 'photoFlagRegistered': false,
    if (report.unreliableBy.isNotEmpty) 'unreliableBy': <String>[],
  };

  /// «Archivia le segnalazioni»: azzera gli elenchi di chi ha segnalato
  /// [report] (se c'è qualcosa da azzerare) e poi cancella i suoi documenti
  /// di moderazione; se la foto è nascosta resta nascosta.
  Future<void> clearFlags(Obstacle report) async {
    final fields = clearedFields(report);
    if (fields.isNotEmpty) {
      await _reports.doc(report.id).update(withUpdatedAt(fields));
    }
    await _deleteFlags(report.id);
  }

  /// Documenti di moderazione letti al massimo per la lista «Da controllare».
  static const int maxFlagsRead = 300;

  /// Gli id delle segnalazioni nominate dai documenti di moderazione
  /// [flags], senza doppioni e nell'ordine in cui compaiono.
  @visibleForTesting
  static List<String> reportIdsOf(Iterable<Map<String, dynamic>> flags) => [
    ...{
      for (final flag in flags)
        if (flag['reportId'] case final String id when id.isNotEmpty) id,
    },
  ];

  /// «Da controllare» (solo amministratori): la lista parte dalla raccolta
  /// `moderazione`, che le regole fanno leggere all'amministratore, e legge
  /// le segnalazioni per id; la mappa carica solo la zona che si vede e non
  /// le avrebbe tutte. Chi non c'è più (rimossa) o non serve più si salta
  /// ([toReview]).
  Future<List<Obstacle>> loadToReview() async {
    final snapshot = await _flags.limit(maxFlagsRead).get();
    final reports = <Obstacle>[];
    for (final id in reportIdsOf([for (final d in snapshot.docs) d.data()])) {
      final data = (await _reports.doc(id).get()).data();
      if (data == null || data['stato'] == 'rimossa') continue;
      reports.add(Obstacle.fromMap(id, data));
    }
    return toReview(reports);
  }

  /// Le segnalazioni da controllare tra [reports]: foto nascosta o
  /// segnalata, o almeno due persone che la dicono non affidabile. Le più
  /// segnalate per prime.
  static List<Obstacle> toReview(Iterable<Obstacle> reports) {
    final list = [
      for (final r in reports)
        if (!r.isRemoved &&
            !r.isResolved &&
            (r.photoHidden ||
                r.photoFlaggedBy.isNotEmpty ||
                r.unreliableBy.length >= 2))
          r,
    ];
    int weight(Obstacle r) =>
        (r.photoHidden ? 100 : 0) +
        r.photoFlaggedBy.length +
        r.unreliableBy.length;
    list.sort((a, b) => weight(b).compareTo(weight(a)));
    return list;
  }
}
