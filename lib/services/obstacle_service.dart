import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:latlong2/latlong.dart';

import '../models/obstacle.dart';
import 'geo_utils.dart';
import 'photo_privacy.dart';
import 'vote_band.dart';

/// Un tentativo di salvataggio di una segnalazione: con o senza foto, con
/// o senza la risposta a «Si passa?», con o senza il segno «da remoto».
typedef SaveAttempt = ({bool photo, bool impact, bool remote});

/// Tipo di voto su una segnalazione.
enum VoteKind { confirm, notThere, pass, thank, resolve }

/// Lettura e scrittura delle segnalazioni condivise su Firestore.
class ObstacleService {
  ObstacleService(this._firestore);

  final FirebaseFirestore _firestore;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _subscription;

  CollectionReference<Map<String, dynamic>> get _collection =>
      _firestore.collection('segnalazioni');

  /// Ascolta in tempo reale le segnalazioni, dalla più recente.
  void listen(void Function(List<Obstacle> obstacles) onChanged) {
    _subscription = _collection
        .orderBy('timestamp', descending: true)
        .snapshots()
        .listen((snapshot) {
      onChanged(snapshot.docs.map(Obstacle.fromDoc).toList());
    });
  }

  /// Documento con l'ora dell'ultima segnalazione e rimozione dell'utente,
  /// usato dalle regole di sicurezza per limitarne la frequenza.
  DocumentReference<Map<String, dynamic>> _limits(String userId) =>
      _firestore.collection('limiti').doc(userId);

  CollectionReference<Map<String, dynamic>> get _photos =>
      _firestore.collection('foto');

  /// Dimensione massima della foto (già ripulita e compressa) accettata dal
  /// server delle foto.
  static const int maxPhotoBytes = 1000000;

  /// Motivo del rifiuto di una foto che ha ancora l'Exif.
  static const String exifPhotoError =
      'La foto contiene ancora dati del telefono (Exif): sceglila di nuovo.';

  /// La foto [bytes] è abbastanza piccola per essere inviata.
  static bool photoFits(Uint8List bytes) => bytes.length <= maxPhotoBytes;

  /// Foto di una segnalazione, o `null` se non c'è o non si riesce a leggere.
  Future<Uint8List?> loadPhoto(String id) async {
    try {
      final snapshot = await _photos.doc(id).get();
      final data = snapshot.data()?['data'];
      return data is String ? base64Decode(data) : null;
    } catch (_) {
      return null;
    }
  }

  /// Campi del documento `segnalazioni/{id}`: [impact] è la risposta
  /// facoltativa di chi segnala a «Si passa?» (solo `'blocca'` o
  /// `'rallenta'`); [withCategory] e [withPhoto] aggiungono `category` e
  /// `hasPhoto`; [remote] aggiunge `remote: true` (segnalata da lontano).
  /// [timestamp] serve ai test: di norma è l'ora del server.
  @visibleForTesting
  static Map<String, Object?> reportData(
    LatLng position,
    String type,
    String userId, {
    ObstacleImpact? impact,
    bool withCategory = true,
    bool withPhoto = false,
    bool remote = false,
    Object? timestamp,
  }) => {
    'lat': position.latitude,
    'lng': position.longitude,
    'type': type,
    'timestamp': timestamp ?? FieldValue.serverTimestamp(),
    'userId': userId,
    if (withCategory) 'category': obstacleCategoryOf(type),
    if (withPhoto) 'hasPhoto': true,
    // «Da sapere» non è una risposta: si salvano solo blocca e rallenta.
    if (impact == ObstacleImpact.blocks || impact == ObstacleImpact.slows)
      'impact': impact!.id,
    // Solo true: senza il campo la segnalazione è fatta sul posto.
    if (remote) 'remote': true,
  };

  /// Salva una segnalazione insieme all'ora in `limiti/{uid}`, come chiedono
  /// le regole di firestore.rules. Se il database ha ancora regole più
  /// vecchie che non conoscono `limiti` o `category`, la scrittura combinata
  /// viene rifiutata: in quel caso si salva la segnalazione nel formato
  /// originale. Con le regole nuove anche questo secondo tentativo viene
  /// rifiutato, quindi il limite di frequenza resta valido.
  ///
  /// Con [photo] la foto va in `foto/{id}` nella stessa scrittura. Se le
  /// regole pubblicate non conoscono ancora le foto, la segnalazione si salva
  /// senza e il risultato è `false`; altrimenti `true`.
  ///
  /// Con [impact] (la risposta a «Si passa?») si salva anche il campo
  /// `impact`; se le regole pubblicate non lo conoscono ancora, la
  /// segnalazione si salva senza. Con [remote] (chi segnala è lontano dal
  /// punto) si salva `remote: true`; se le regole pubblicate non lo
  /// conoscono ancora, la segnalazione si salva senza. I tentativi, finché
  /// le regole rifiutano: tutto, senza «da remoto», solo foto, solo
  /// risposta, nessuna delle due, formato originale.
  Future<bool> add(
    LatLng position,
    String type,
    String userId, {
    Uint8List? photo,
    ObstacleImpact? impact,
    bool remote = false,
  }) async {
    // Prima di ogni scrittura: una foto con l'Exif (posizione, modello del
    // telefono) non parte mai.
    if (photo != null && hasExifSegment(photo)) {
      throw ArgumentError(exifPhotoError);
    }
    final doc = _collection.doc();
    final hasImpact =
        impact == ObstacleImpact.blocks || impact == ObstacleImpact.slows;
    WriteBatch combined({
      required bool withPhoto,
      required bool withImpact,
      required bool withRemote,
    }) {
      final batch = _firestore.batch()
        ..set(
          doc,
          reportData(
            position,
            type,
            userId,
            impact: withImpact ? impact : null,
            withPhoto: withPhoto,
            remote: withRemote,
          ),
        )
        ..set(
          _limits(userId),
          {'lastReportAt': FieldValue.serverTimestamp()},
          SetOptions(merge: true),
        );
      if (withPhoto) {
        batch.set(_photos.doc(doc.id), {
          'data': base64Encode(photo!),
          'userId': userId,
          'timestamp': FieldValue.serverTimestamp(),
        });
      }
      return batch;
    }

    return saveWithFallback(
      photo: photo != null,
      impact: hasImpact,
      remote: remote,
      commit: (attempt) => combined(
        withPhoto: attempt.photo,
        withImpact: attempt.impact,
        withRemote: attempt.remote,
      ).commit(),
      legacy: () =>
          doc.set(reportData(position, type, userId, withCategory: false)),
    );
  }

  /// I tentativi di salvataggio, dal più completo: tutto (anche «da
  /// remoto»), poi senza «da remoto» foto e risposta, solo foto, solo
  /// risposta, nessuna delle due (saltando quelli inutili). «Da remoto» si
  /// toglie per primo: è il campo più recente delle regole.
  @visibleForTesting
  static List<SaveAttempt> saveAttempts({
    required bool photo,
    required bool impact,
    bool remote = false,
  }) => [
    if (remote) (photo: photo, impact: impact, remote: true),
    if (photo && impact) (photo: true, impact: true, remote: false),
    if (photo) (photo: true, impact: false, remote: false),
    if (impact) (photo: false, impact: true, remote: false),
    (photo: false, impact: false, remote: false),
  ];

  /// Prova i [saveAttempts] con [commit] finché le regole pubblicate li
  /// rifiutano (`permission-denied`); se li rifiutano tutti salva con
  /// [legacy] nel formato originale. Ogni altro errore passa al chiamante.
  /// Restituisce `false` solo se c'era una foto ([photo]) e non è stata
  /// salvata.
  @visibleForTesting
  static Future<bool> saveWithFallback({
    required bool photo,
    required bool impact,
    bool remote = false,
    required Future<void> Function(SaveAttempt attempt) commit,
    required Future<void> Function() legacy,
  }) async {
    for (final attempt in saveAttempts(
      photo: photo,
      impact: impact,
      remote: remote,
    )) {
      try {
        await commit(attempt);
        return !photo || attempt.photo;
      } on FirebaseException catch (error) {
        if (error.code != 'permission-denied') rethrow;
      }
    }
    await legacy();
    return !photo;
  }

  /// Campi scritti da un voto di tipo [kind] dato da [band] (per «Si
  /// passa?» la risposta [pass]): l'elenco a cui si aggiunge il proprio uid,
  /// il campo con l'ora del server e gli elenchi da cui il proprio uid si
  /// toglie nella stessa scrittura.
  ///
  /// Un voto sul posto dopo uno da remoto dello stesso tipo sposta l'uid
  /// dall'elenco da remoto a quello sul posto (`demote`); i voti da remoto
  /// non toccano le ore dei voti sul posto, quindi non allungano la durata
  /// dell'ostacolo né battono le conferme. «Grazie» non dipende dalla
  /// distanza; per [VoteKind.resolve] l'«elenco» è `resolvedBy` e l'ora
  /// `resolvedAt`.
  @visibleForTesting
  static ({String list, String? stamp, List<String> demote}) voteFields(
    VoteKind kind,
    VoteBand band, {
    PassVote? pass,
  }) {
    final remote = band == VoteBand.remote;
    switch (kind) {
      case VoteKind.confirm:
        return remote
            ? (
                list: 'confirmedRemoteBy',
                stamp: 'lastRemoteVoteAt',
                demote: const <String>[],
              )
            : (
                list: 'confirmedBy',
                stamp: 'lastConfirmedAt',
                demote: const ['confirmedRemoteBy'],
              );
      case VoteKind.notThere:
        return remote
            ? (
                list: 'notThereRemoteBy',
                stamp: 'lastRemoteVoteAt',
                demote: const <String>[],
              )
            : (
                list: 'notThereBy',
                stamp: 'lastNotThereAt',
                demote: const ['notThereRemoteBy'],
              );
      case VoteKind.pass:
        final vote = pass ?? PassVote.yes;
        return remote
            ? (
                list: vote.remoteField,
                stamp: 'lastRemoteVoteAt',
                demote: const <String>[],
              )
            : (
                list: vote.field,
                stamp: 'lastPassVoteAt',
                demote: [for (final v in PassVote.values) v.remoteField],
              );
      case VoteKind.thank:
        return (
          list: 'thankedBy',
          stamp: 'lastThankAt',
          demote: const <String>[],
        );
      case VoteKind.resolve:
        return (
          list: 'resolvedBy',
          stamp: 'resolvedAt',
          demote: const <String>[],
        );
    }
  }

  /// Le segnalazioni di [obstacle] (una o un gruppo) su cui scrivere un voto
  /// di [uid] di tipo [kind] dato da [band]: non le proprie e non quelle su
  /// cui ha già votato (sul posto basta l'elenco sul posto: un voto da
  /// remoto si sposta). «Grazie» va a una segnalazione per autore;
  /// [VoteKind.resolve] prende tutte quelle del tipo principale, anche le
  /// proprie.
  @visibleForTesting
  static List<String> voteTargets(
    Obstacle obstacle,
    String uid,
    VoteKind kind, {
    VoteBand band = VoteBand.onSite,
  }) {
    final remote = band == VoteBand.remote;
    final List<Obstacle> docs = switch (kind) {
      VoteKind.confirm => obstacle.votableBy(
        uid,
        (d) =>
            d.confirmedBy.contains(uid) ||
            (remote && d.confirmedRemoteBy.contains(uid)),
      ),
      // Come la risoluzione: solo le segnalazioni del tipo principale.
      VoteKind.notThere => obstacle.votableBy(
        uid,
        (d) =>
            d.notThereBy.contains(uid) ||
            (remote && d.notThereRemoteBy.contains(uid)),
        principalOnly: true,
      ),
      VoteKind.pass => obstacle.votableBy(
        uid,
        (d) => d.hasPassVoteBy(uid, remote: remote),
      ),
      VoteKind.thank => () {
        final authors = <String>{};
        return [
          for (final d in obstacle.votableBy(
            uid,
            (x) => x.userId == null || x.thankedBy.contains(uid),
          ))
            if (authors.add(d.userId!)) d,
        ];
      }(),
      // «Non c'è più» risolve solo le segnalazioni del tipo principale: in
      // un gruppo di tipi diversi le altre restano sulla mappa.
      VoteKind.resolve => [
        for (final d in obstacle.documents)
          if (!d.isResolved && d.type == obstacle.type) d,
      ],
    };
    return [for (final d in docs) d.id];
  }

  /// I campi da aggiornare in [doc] per un voto di [userId] ([fields] da
  /// [voteFields]): l'uid si toglie da un elenco `demote` solo se c'è, così
  /// la scrittura non crea campi vuoti.
  static Map<String, Object?> _voteUpdate(
    Obstacle doc,
    String userId,
    ({String list, String? stamp, List<String> demote}) fields,
  ) => {
    fields.list: FieldValue.arrayUnion([userId]),
    if (fields.stamp != null) fields.stamp!: FieldValue.serverTimestamp(),
    for (final field in fields.demote)
      if (doc.uidsIn(field).contains(userId))
        field: FieldValue.arrayRemove([userId]),
  };

  /// Scrive in un solo batch il voto di [userId] su tutte le segnalazioni
  /// di [obstacle] che lo accettano ([voteTargets]). Se nel frattempo una è
  /// stata cancellata (`not-found`), riprova una volta con quelle rimaste.
  Future<void> _vote(
    Obstacle obstacle,
    String userId,
    VoteKind kind,
    VoteBand band, {
    PassVote? pass,
  }) async {
    final fields = voteFields(kind, band, pass: pass);
    final byId = {for (final d in obstacle.documents) d.id: d};
    final targets = voteTargets(obstacle, userId, kind, band: band);
    if (targets.isEmpty) return;
    Future<void> write(List<String> ids) {
      final batch = _firestore.batch();
      for (final id in ids) {
        batch.update(_collection.doc(id), _voteUpdate(byId[id]!, userId, fields));
      }
      return batch.commit();
    }

    try {
      await write(targets);
    } on FirebaseException catch (error) {
      if (error.code != 'not-found' || targets.length == 1) rethrow;
      final present = await _existing(targets);
      if (present.isEmpty) return;
      await write(present);
    }
  }

  /// Gli id di [ids] che esistono ancora su Firestore.
  Future<List<String>> _existing(List<String> ids) async {
    final present = <String>[];
    for (final id in ids) {
      if ((await _collection.doc(id).get()).exists) present.add(id);
    }
    return present;
  }

  /// Registra che [userId] ha visto l'ostacolo ancora al suo posto; da
  /// remoto ([band]) la conferma si vede ma non ne allunga la durata.
  Future<void> confirm(
    Obstacle obstacle,
    String userId, {
    required VoteBand band,
  }) => _vote(obstacle, userId, VoteKind.confirm, band);

  /// Registra che [userId] non ha trovato l'ostacolo. Con due voti sul
  /// posto più recenti dell'ultima conferma l'app smette di mostrarlo; i
  /// voti da remoto si vedono soltanto.
  Future<void> voteNotThere(
    Obstacle obstacle,
    String userId, {
    required VoteBand band,
  }) => _vote(obstacle, userId, VoteKind.notThere, band);

  /// [userId] ringrazia chi ha segnalato l'ostacolo.
  Future<void> thank(Obstacle obstacle, String userId) =>
      _vote(obstacle, userId, VoteKind.thank, VoteBand.onSite);

  /// Registra se secondo [userId] in sedia a rotelle si passa.
  Future<void> votePass(
    Obstacle obstacle,
    String userId,
    PassVote vote, {
    required VoteBand band,
  }) => _vote(obstacle, userId, VoteKind.pass, band, pass: vote);

  /// "L'ostacolo non c'è più": le segnalazioni del tipo principale (in un
  /// gruppo, vedi [voteTargets]) diventano risolte e spariscono dalla mappa, ma restano salvate e chi le
  /// ha fatte tiene i punti. Aggiorna anche `limiti/{uid}` (le regole lo
  /// chiedono sulle segnalazioni altrui). Se le regole pubblicate non
  /// conoscono ancora le segnalazioni risolte, una segnalazione singola si
  /// rimuove come prima.
  Future<void> resolve(Obstacle obstacle, String userId) async {
    final targets = voteTargets(obstacle, userId, VoteKind.resolve);
    if (targets.isEmpty) return;
    final batch = _firestore.batch();
    for (final id in targets) {
      batch.update(_collection.doc(id), {
        'resolvedAt': FieldValue.serverTimestamp(),
        'resolvedBy': userId,
      });
    }
    batch.set(
      _limits(userId),
      {'lastRemovalAt': FieldValue.serverTimestamp()},
      SetOptions(merge: true),
    );
    try {
      await batch.commit();
    } on FirebaseException catch (error) {
      if (error.code != 'permission-denied' || obstacle.isGroup) rethrow;
      await remove(obstacle.id, userId, hasPhoto: obstacle.hasPhoto);
    }
  }

  /// Rimuove una segnalazione aggiornando `limiti/{uid}`; con regole più
  /// vecchie che non conoscono `limiti` ripiega sulla sola rimozione.
  Future<void> remove(String id, String userId, {bool hasPhoto = false}) async {
    final batch = _firestore.batch()
      ..delete(_collection.doc(id))
      ..set(
        _limits(userId),
        {'lastRemovalAt': FieldValue.serverTimestamp()},
        SetOptions(merge: true),
      );
    if (hasPhoto) batch.delete(_photos.doc(id));
    try {
      await batch.commit();
    } on FirebaseException catch (error) {
      if (error.code != 'permission-denied') rethrow;
      await _collection.doc(id).delete();
    }
  }

  void dispose() {
    _subscription?.cancel();
    _subscription = null;
  }
}

/// Una segnalazione dello stesso tipo entro [radius] metri da [position], se
/// c'è: invece di duplicarla conviene confermarla.
Obstacle? findDuplicate(
  List<Obstacle> obstacles,
  LatLng position,
  String type, {
  double radius = 25,
}) {
  Obstacle? nearest;
  var nearestDistance = double.infinity;
  for (final obstacle in obstacles) {
    if (obstacle.type != type) continue;
    final distance = haversineDistance(obstacle.position, position);
    if (distance <= radius && distance < nearestDistance) {
      nearest = obstacle;
      nearestDistance = distance;
    }
  }
  return nearest;
}
