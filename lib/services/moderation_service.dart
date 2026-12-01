import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../models/obstacle.dart';

// Segnalazione di foto e segnalazioni non affidabili (punti 33 e 59).
//
// Chi segnala scrive un documento `moderazione/{idSegnalazione}_{uid}` col
// motivo e, nella stessa scrittura, aggiunge il proprio uid alla
// segnalazione (photoFlaggedBy o unreliableBy) e aggiorna `limiti/{uid}`
// (una segnalazione di contenuti ogni 30 secondi). Le regole di Firestore
// controllano che le tre scritture siano coerenti.
//
// - «Persona o targa riconoscibile» e «Contenuto offensivo» nascondono la
//   foto alla prima segnalazione, finché l'amministratore non l'ha già
//   controllata e tenuta (photoReview 'ok'): da lì ne servono due.
// - «Non pertinente» e «Non aggiornata» la nascondono con due persone
//   diverse, di cui almeno una con un account registrato.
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
  /// la foto è già nascosta; oppure un motivo grave non ancora controllato
  /// (D2); oppure è la seconda persona e almeno una ha un account (D1).
  @visibleForTesting
  static bool hidesPhotoNow(
    Obstacle doc,
    FlagReason reason, {
    required bool guest,
  }) {
    if (doc.photoHidden) return true;
    if (!reason.photo) return false;
    if (reason.immediate && doc.photoReview != 'ok') return true;
    final flaggers = doc.photoFlaggedBy.length + 1;
    final registered = doc.photoFlagRegistered || !guest;
    return flaggers >= 2 && registered;
  }

  /// [uid] segnala [obstacle] per [reason] (ospite se [guest]). Un motivo
  /// della foto va alla segnalazione con la foto ([Obstacle.photoDocument]);
  /// «falsa» a ognuna delle segnalazioni altrui del gruppo, con un documento
  /// di moderazione ciascuna. Tutto in una scrittura.
  Future<FlagOutcome> flag(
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
        ..update(_reports.doc(doc.id), {
          'photoFlaggedBy': FieldValue.arrayUnion([uid]),
          'photoFlagRegistered': doc.photoFlagRegistered || !guest,
          'photoHidden': hides,
        });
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
          ..update(_reports.doc(doc.id), {
            'unreliableBy': FieldValue.arrayUnion([uid]),
          });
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

  /// «Mostra di nuovo la foto» su [doc]: la foto torna visibile e le
  /// segnalazioni della foto ripartono da zero (si cancellano anche i loro
  /// documenti di moderazione, così chi l'aveva segnalata può farlo di
  /// nuovo); da qui ne servono due anche per i motivi gravi (D2).
  Future<void> keepPhoto(Obstacle doc) {
    final batch = _firestore.batch();
    for (final uid in doc.photoFlaggedBy) {
      batch.delete(_flags.doc(flagId(doc.id, uid)));
    }
    batch.update(_reports.doc(doc.id), {
      'photoHidden': false,
      'photoFlaggedBy': <String>[],
      'photoFlagRegistered': false,
      ..._review('ok'),
    });
    return batch.commit();
  }

  /// «Elimina la foto»: la foto si cancella, la segnalazione resta.
  Future<void> deletePhoto(String reportId) {
    final batch = _firestore.batch()
      ..delete(_firestore.collection('foto').doc(reportId))
      ..update(_reports.doc(reportId), {
        'hasPhoto': false,
        'photoHidden': false,
        ..._review('rimossa'),
      });
    return batch.commit();
  }

  /// «Togli la segnalazione dalla mappa»: diventa risolta a nome
  /// dell'amministratore, come «L'ostacolo non c'è più».
  Future<void> dismissReport(String reportId, String adminUid) =>
      _reports.doc(reportId).update({
        'resolvedAt': FieldValue.serverTimestamp(),
        'resolvedBy': adminUid,
      });

  /// «Archivia le segnalazioni»: cancella i documenti di moderazione di
  /// [reportId] e azzera gli elenchi di chi ha segnalato; se la foto è
  /// nascosta resta nascosta.
  Future<void> clearFlags(String reportId) async {
    final snapshot = await _flags.where('reportId', isEqualTo: reportId).get();
    // A gruppi di 10: per ognuno le regole leggono se si è amministratori.
    final docs = snapshot.docs;
    for (var i = 0; i < docs.length; i += 10) {
      final chunk = _firestore.batch();
      for (final d in docs.skip(i).take(10)) {
        chunk.delete(d.reference);
      }
      await chunk.commit();
    }
    final batch = _firestore.batch();
    batch.update(_reports.doc(reportId), {
      'photoFlaggedBy': <String>[],
      'photoFlagRegistered': false,
      'unreliableBy': <String>[],
    });
    await batch.commit();
  }

  /// Le segnalazioni da controllare tra [reports] (già lette dalla mappa,
  /// nessuna lettura in più): foto nascosta o segnalata, o almeno due
  /// persone che la dicono non affidabile. Le più segnalate per prime.
  static List<Obstacle> toReview(Iterable<Obstacle> reports) {
    final list = [
      for (final r in reports)
        if (!r.isResolved &&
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
