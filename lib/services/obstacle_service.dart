import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:latlong2/latlong.dart';

import '../models/obstacle.dart';
import 'geo_utils.dart';

/// Un tentativo di salvataggio di una segnalazione: con o senza foto, con
/// o senza la risposta a «Si passa?».
typedef SaveAttempt = ({bool photo, bool impact});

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

  /// Dimensione massima della foto in base64 accettata da firestore.rules.
  static const int maxPhotoChars = 700000;

  /// La foto [bytes] è abbastanza piccola per essere salvata.
  static bool photoFits(Uint8List bytes) =>
      base64Encode(bytes).length <= maxPhotoChars;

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
  /// `hasPhoto`. [timestamp] serve ai test: di norma è l'ora del server.
  @visibleForTesting
  static Map<String, Object?> reportData(
    LatLng position,
    String type,
    String userId, {
    ObstacleImpact? impact,
    bool withCategory = true,
    bool withPhoto = false,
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
  /// segnalazione si salva senza. I tentativi, finché le regole rifiutano:
  /// foto e risposta, solo foto, solo risposta, nessuna delle due, formato
  /// originale.
  Future<bool> add(
    LatLng position,
    String type,
    String userId, {
    Uint8List? photo,
    ObstacleImpact? impact,
  }) async {
    final doc = _collection.doc();
    final hasImpact =
        impact == ObstacleImpact.blocks || impact == ObstacleImpact.slows;
    WriteBatch combined({required bool withPhoto, required bool withImpact}) {
      final batch = _firestore.batch()
        ..set(
          doc,
          reportData(
            position,
            type,
            userId,
            impact: withImpact ? impact : null,
            withPhoto: withPhoto,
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
      commit: (attempt) => combined(
        withPhoto: attempt.photo,
        withImpact: attempt.impact,
      ).commit(),
      legacy: () =>
          doc.set(reportData(position, type, userId, withCategory: false)),
    );
  }

  /// I tentativi di salvataggio, dal più completo: foto e risposta, solo
  /// foto, solo risposta, nessuna delle due (saltando quelli inutili).
  @visibleForTesting
  static List<SaveAttempt> saveAttempts({
    required bool photo,
    required bool impact,
  }) => [
    if (photo && impact) (photo: true, impact: true),
    if (photo) (photo: true, impact: false),
    if (impact) (photo: false, impact: true),
    (photo: false, impact: false),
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
    required Future<void> Function(SaveAttempt attempt) commit,
    required Future<void> Function() legacy,
  }) async {
    for (final attempt in saveAttempts(photo: photo, impact: impact)) {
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

  /// Registra che [userId] ha visto l'ostacolo ancora al suo posto.
  Future<void> confirm(String id, String userId) async {
    await _collection.doc(id).update({
      'confirmedBy': FieldValue.arrayUnion([userId]),
      'lastConfirmedAt': FieldValue.serverTimestamp(),
    });
  }

  /// Registra che [userId] non ha trovato l'ostacolo. Con due voti più
  /// recenti dell'ultima conferma l'app smette di mostrarlo.
  Future<void> voteNotThere(String id, String userId) async {
    await _collection.doc(id).update({
      'notThereBy': FieldValue.arrayUnion([userId]),
      'lastNotThereAt': FieldValue.serverTimestamp(),
    });
  }

  /// [userId] ringrazia chi ha segnalato l'ostacolo.
  Future<void> thank(String id, String userId) async {
    await _collection.doc(id).update({
      'thankedBy': FieldValue.arrayUnion([userId]),
      'lastThankAt': FieldValue.serverTimestamp(),
    });
  }

  /// Registra se secondo [userId] in sedia a rotelle si passa.
  Future<void> votePass(String id, String userId, PassVote vote) async {
    await _collection.doc(id).update({
      vote.field: FieldValue.arrayUnion([userId]),
      'lastPassVoteAt': FieldValue.serverTimestamp(),
    });
  }

  /// "L'ostacolo non c'è più": la segnalazione diventa risolta e sparisce
  /// dalla mappa, ma resta salvata e chi l'ha fatta tiene i punti. Aggiorna
  /// anche `limiti/{uid}` (le regole lo chiedono sulle segnalazioni altrui).
  /// Se le regole pubblicate non conoscono ancora le segnalazioni risolte, la
  /// segnalazione si rimuove come prima.
  Future<void> resolve(
    String id,
    String userId, {
    bool hasPhoto = false,
  }) async {
    final batch = _firestore.batch()
      ..update(_collection.doc(id), {
        'resolvedAt': FieldValue.serverTimestamp(),
        'resolvedBy': userId,
      })
      ..set(
        _limits(userId),
        {'lastRemovalAt': FieldValue.serverTimestamp()},
        SetOptions(merge: true),
      );
    try {
      await batch.commit();
    } on FirebaseException catch (error) {
      if (error.code != 'permission-denied') rethrow;
      await remove(id, userId, hasPhoto: hasPhoto);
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
