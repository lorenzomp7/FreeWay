import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:latlong2/latlong.dart';

import 'place_accessibility_service.dart';
import 'place_questions.dart';

/// Risposte alle domande sul luogo nella collezione `luoghi`: un documento
/// per utente e luogo, con id `{placeId}_{uid}` (vedi firestore.rules).
class PlaceAnswerService {
  PlaceAnswerService(this._firestore);

  final FirebaseFirestore _firestore;

  CollectionReference<Map<String, dynamic>> get _collection =>
      _firestore.collection('luoghi');

  static const _kinds = {'transit', 'health', 'food', 'shop', 'poi', 'address'};

  /// `N123`, `W42`… dal luogo della ricerca; `null` se non ha un elemento
  /// OpenStreetMap o se è una città o una via.
  static String? placeIdOf(Map<String, dynamic> place) {
    if (!PlaceAccessibilityService.supports(place)) return null;
    final type = place['osm_type'] as String;
    if (type != 'N' && type != 'W' && type != 'R') return null;
    return '$type${(place['osm_id'] as num).toInt()}';
  }

  /// Tipo di luogo ammesso dalle regole; i tipi non noti contano come `poi`.
  static String kindOf(Map<String, dynamic> place) {
    final kind = place['kind'];
    return kind is String && _kinds.contains(kind) ? kind : 'poi';
  }

  static String docId(String placeId, String userId) => '${placeId}_$userId';

  /// Documento da salvare (senza l'ora, che aggiunge [save]); solo le
  /// risposte `si` e `no` a domande note. `null` se non resta nulla.
  static Map<String, Object>? payload({
    required String placeId,
    required String kind,
    required LatLng position,
    required String userId,
    required Map<String, String> answers,
  }) {
    final ids = {for (final q in placeQuestions) q.id};
    final clean = {
      for (final e in answers.entries)
        if (ids.contains(e.key) && (e.value == 'si' || e.value == 'no'))
          e.key: e.value,
    };
    if (clean.isEmpty) return null;
    return {
      'placeId': placeId,
      'kind': kind,
      'lat': position.latitude,
      'lng': position.longitude,
      'answers': clean,
      'userId': userId,
    };
  }

  /// Le risposte di un documento, senza valori o domande non valide;
  /// `null` se [raw] non è una mappa.
  static Map<String, String>? parseAnswers(Object? raw) {
    if (raw is! Map) return null;
    final ids = {for (final q in placeQuestions) q.id};
    return {
      for (final e in raw.entries)
        if (ids.contains(e.key) && (e.value == 'si' || e.value == 'no'))
          e.key as String: e.value as String,
    };
  }

  /// Salva (o riscrive) le risposte di [userId], insieme all'ora in
  /// `limiti/{uid}` che le regole usano per limitarne la frequenza. Non fa
  /// nulla se tutte le risposte sono «Non so».
  Future<void> save({
    required String placeId,
    required String kind,
    required LatLng position,
    required String userId,
    required Map<String, String> answers,
  }) {
    final data = payload(
      placeId: placeId,
      kind: kind,
      position: position,
      userId: userId,
      answers: answers,
    );
    if (data == null) return Future.value();
    final batch = _firestore.batch()
      ..set(_collection.doc(docId(placeId, userId)), {
        ...data,
        'timestamp': FieldValue.serverTimestamp(),
      })
      ..set(_firestore.collection('limiti').doc(userId), {
        'lastPlaceAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    return batch.commit();
  }

  /// Sintesi delle risposte di tutti sul luogo (al massimo 200). Se la
  /// lettura non riesce la scheda mostra lo stato grigio.
  Future<PlaceAnswersSummary> summary(String placeId) async {
    try {
      final snapshot = await _collection
          .where('placeId', isEqualTo: placeId)
          .limit(200)
          .get();
      return PlaceAnswersSummary.of([
        for (final doc in snapshot.docs) ?parseAnswers(doc.data()['answers']),
      ]);
    } catch (_) {
      return PlaceAnswersSummary.of(const []);
    }
  }

  /// Le risposte già date da [userId] su questo luogo (vuote se nessuna).
  Future<Map<String, String>> mine(String placeId, String userId) async {
    try {
      final doc = await _collection.doc(docId(placeId, userId)).get();
      return parseAnswers(doc.data()?['answers']) ?? const {};
    } catch (_) {
      return const {};
    }
  }
}
