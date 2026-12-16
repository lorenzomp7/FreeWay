import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_map/flutter_map.dart' show LatLngBounds;
import 'package:latlong2/latlong.dart';

import '../models/obstacle.dart';
import 'along_route_service.dart';
import 'geo_utils.dart';
import 'obstacle_cell_store.dart';
import 'obstacle_cells.dart';
import 'vote_band.dart';

/// Un tentativo di salvataggio di una segnalazione: con o senza foto, con
/// o senza la risposta a «Si passa?», con o senza il segno «da remoto».
typedef SaveAttempt = ({bool photo, bool impact, bool remote});

/// Tipo di voto su una segnalazione.
enum VoteKind { confirm, notThere, pass, thank, resolve }

/// I campi [fields] di un aggiornamento di una segnalazione con
/// `aggiornatoIl`: l'ora del server di ogni modifica (voto, conferma,
/// risoluzione, rimozione), che le regole impongono uguale a `request.time`
/// e da cui la copia locale capisce cosa è cambiato. [updatedAt] serve ai
/// test: di norma è l'ora del server.
Map<String, Object?> withUpdatedAt(
  Map<String, Object?> fields, {
  Object? updatedAt,
}) => {...fields, 'aggiornatoIl': updatedAt ?? FieldValue.serverTimestamp()};

/// Una cella ascoltata: la copia locale, le segnalazioni attive e l'ascolto
/// delle novità.
class _CellListener {
  _CellListener(this.cell);

  final String cell;
  CellCopy? copy;
  final Map<String, Obstacle> obstacles = {};
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? subscription;
  bool closed = false;

  void close() {
    closed = true;
    subscription?.cancel();
    subscription = null;
  }
}

/// Lettura e scrittura delle segnalazioni condivise su Firestore.
///
/// La mappa non legge tutta la raccolta: ascolta una cella per volta (vedi
/// `obstacle_cells.dart`), parte dalla copia salvata sul dispositivo e
/// chiede solo le segnalazioni cambiate dopo l'ultima ora vista (vedi
/// `obstacle_cell_store.dart`).
class ObstacleService {
  ObstacleService(this._firestore, {ObstacleCellStore? store})
    : _store = store ?? PrefsObstacleCellStore();

  final FirebaseFirestore _firestore;
  final ObstacleCellStore _store;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _ownSubscription;
  final Map<String, _CellListener> _cells = {};
  Set<String> _viewCells = {};
  Set<String> _routeCells = {};
  void Function(List<Obstacle> obstacles)? _onChanged;
  bool _emitQueued = false;
  bool _disposed = false;

  CollectionReference<Map<String, dynamic>> get _collection =>
      _firestore.collection('segnalazioni');

  /// Riceve ogni volta l'unione delle segnalazioni delle celle ascoltate
  /// ([listenArea] e [listenRoute]), senza quelle rimosse. Cancella anche le
  /// copie di celle non aperte da più di 30 giorni.
  void start(void Function(List<Obstacle> obstacles) onChanged) {
    _onChanged = onChanged;
    unawaited(_store.purge(DateTime.now()).catchError((_) {}));
    _emit();
  }

  /// Ascolta le celle visibili in [bounds] (al massimo [kMaxAreaCells]) e
  /// stacca quelle uscite dalla vista. Restituisce le celle ascoltate, o
  /// `null` se la mappa deve mostrare i conteggi per cella invece dei singoli
  /// ostacoli ([showsCellCounts]): in quel caso non si ascolta nessuna cella
  /// della vista.
  List<String>? listenArea(LatLngBounds bounds, double zoom) {
    final cells = cellsInBounds(
      bounds.southWest.latitude,
      bounds.southWest.longitude,
      bounds.northEast.latitude,
      bounds.northEast.longitude,
    );
    final counts = showsCellCounts(zoom, cells);
    _viewCells = counts ? <String>{} : {...?cells};
    unawaited(_syncCells());
    return counts ? null : cells;
  }

  /// Ascolta anche le celle attraversate da [route] (al massimo
  /// [kMaxAreaCells], dalla partenza): gli ostacoli del percorso arrivano
  /// anche fuori dalla vista. Con `null` si smette. Il risultato si completa
  /// quando le celle appena aperte hanno letto la prima volta, così il calcolo
  /// di un percorso può aspettarle.
  Future<void> listenRoute(List<LatLng>? route) {
    _routeCells = route == null || route.isEmpty
        ? <String>{}
        : AlongRouteService.obstacleCells(route).toSet();
    return _syncCells();
  }

  /// Apre le celle volute (vista e percorso) che non lo sono già e chiude
  /// le altre.
  Future<void> _syncCells() async {
    if (_disposed) return;
    final diff = diffCells(_cells.keys.toSet(), {..._viewCells, ..._routeCells});
    for (final cell in diff.drop) {
      _cells.remove(cell)?.close();
    }
    final opening = [for (final cell in diff.add) _open(cell).catchError((_) {})];
    if (diff.drop.isNotEmpty) _emit();
    await Future.wait(opening);
  }

  /// Apre una cella: mostra subito la copia salvata; alla prima apertura
  /// chiede solo le segnalazioni attive, poi ascolta quelle cambiate dopo
  /// l'ultima ora vista.
  Future<void> _open(String cell) async {
    final listener = _CellListener(cell);
    _cells[cell] = listener;
    CellCopy? copy;
    try {
      copy = await _store.read(cell);
    } catch (_) {
      copy = null;
    }
    if (listener.closed) return;
    final now = DateTime.now();
    if (copy != null) {
      listener.copy = copy;
      for (final entry in copy.docs.entries) {
        try {
          listener.obstacles[entry.key] = Obstacle.fromMap(
            entry.key,
            decodeDoc(entry.value),
          );
        } catch (_) {
          // Una voce rovinata della copia si salta.
        }
      }
      // La data di apertura si aggiorna al massimo una volta al giorno.
      if (now.difference(copy.lastOpened) > const Duration(days: 1)) {
        listener.copy = copy.opened(now);
        unawaited(_store.write(cell, listener.copy!).catchError((_) {}));
      }
      _emit();
    }
    if (planQuery(cell, copy) is ActiveQuery) {
      try {
        final snapshot = await _collection
            .where('cella', isEqualTo: cell)
            .where('stato', isEqualTo: 'attiva')
            .limit(kCellLimit)
            .get();
        if (listener.closed) return;
        _ingest(listener, [for (final d in snapshot.docs) (d.id, d.data())]);
      } catch (_) {
        // Senza rete resta la copia: le novità arrivano con l'ascolto.
      }
    }
    if (!listener.closed) _listen(listener);
  }

  /// Ascolta le segnalazioni della cella cambiate dopo l'ultima ora vista
  /// (rimosse comprese). Se ne arrivano [kCellLimit] ce ne possono essere
  /// altre: si riapre l'ascolto dall'ultima ora vista.
  void _listen(_CellListener listener) {
    listener.subscription?.cancel();
    final since =
        listener.copy?.lastSeen ?? Timestamp.fromMillisecondsSinceEpoch(0);
    listener.subscription = _collection
        .where('cella', isEqualTo: listener.cell)
        .where('aggiornatoIl', isGreaterThan: since)
        .orderBy('aggiornatoIl')
        .limit(kCellLimit)
        .snapshots()
        .listen((snapshot) {
          if (listener.closed) return;
          // Le uscite dal risultato (DocumentChangeType.removed) sono dovute
          // al limite, non a una cancellazione: la rimozione è uno stato.
          final changed = <(String, Map<String, dynamic>)>[
            for (final change in snapshot.docChanges)
              if (change.type != DocumentChangeType.removed)
                (change.doc.id, change.doc.data()),
          ];
          if (changed.isNotEmpty) _ingest(listener, changed);
          if (snapshot.docs.length >= kCellLimit) _listen(listener);
        }, onError: (_) {});
  }

  /// Registra le segnalazioni [changed] nella cella: copia locale (salvata)
  /// e segnalazioni mostrate.
  void _ingest(
    _CellListener listener,
    List<(String, Map<String, dynamic>)> changed,
  ) {
    final copy = CellCopy.applyChanges(listener.copy, changed, DateTime.now());
    listener.copy = copy;
    for (final (id, data) in changed) {
      // Come la copia: senza `aggiornatoIl` la scrittura è ancora in attesa.
      if (data['aggiornatoIl'] is! Timestamp) continue;
      if (data['stato'] == 'rimossa') {
        listener.obstacles.remove(id);
        continue;
      }
      try {
        listener.obstacles[id] = Obstacle.fromMap(id, data);
      } catch (_) {
        // Un documento che non si legge si salta.
      }
    }
    unawaited(_store.write(listener.cell, copy).catchError((_) {}));
    _emit();
  }

  /// Le segnalazioni di tutte le celle ascoltate, una sola volta ciascuna,
  /// dalla più recente.
  static List<Obstacle> unite(Iterable<Iterable<Obstacle>> lists) {
    final byId = <String, Obstacle>{
      for (final list in lists)
        for (final obstacle in list) obstacle.id: obstacle,
    };
    final epoch = DateTime.fromMillisecondsSinceEpoch(0);
    return byId.values.toList()..sort((a, b) {
      final byTime = (b.reportedAt ?? epoch).compareTo(a.reportedAt ?? epoch);
      return byTime != 0 ? byTime : a.id.compareTo(b.id);
    });
  }

  /// Avvisa chi ascolta, una sola volta per ogni raffica di aggiornamenti.
  void _emit() {
    if (_emitQueued || _disposed || _onChanged == null) return;
    _emitQueued = true;
    scheduleMicrotask(() {
      _emitQueued = false;
      if (_disposed) return;
      _onChanged?.call(unite([for (final l in _cells.values) l.obstacles.values]));
    });
  }

  /// Rilegge dal server le segnalazioni [ids] appena scritte, così la mappa
  /// (e i punti) le vedono subito, senza aspettare l'ascolto.
  Future<void> _refresh(Iterable<String> ids) async {
    for (final id in ids) {
      try {
        final data = (await _collection.doc(id).get()).data();
        if (data == null) {
          _forget(id);
          continue;
        }
        final cell = data['cella'];
        final listener = cell is String ? _cells[cell] : null;
        if (listener != null && !listener.closed) _ingest(listener, [(id, data)]);
      } catch (_) {
        // L'ascolto la porterà comunque.
      }
    }
  }

  /// La segnalazione [id] non esiste più (cancellata con le regole vecchie).
  void _forget(String id) {
    for (final listener in _cells.values) {
      if (listener.obstacles.remove(id) == null) continue;
      final copy = listener.copy;
      if (copy != null) {
        listener.copy = CellCopy(
          docs: {...copy.docs}..remove(id),
          lastSeen: copy.lastSeen,
          lastOpened: copy.lastOpened,
        );
        unawaited(_store.write(listener.cell, listener.copy!).catchError((_) {}));
      }
      _emit();
    }
  }

  /// Quante segnalazioni attive ha ogni cella di [cells] (al massimo
  /// [kMaxAreaCells]), con `count()`: una lettura ogni 1000 voci di indice,
  /// senza scaricare le segnalazioni. Per il conteggio sotto lo zoom minimo.
  Future<Map<String, int>> countCells(List<String> cells) async {
    final counts = <String, int>{};
    for (final cell in cells.take(kMaxAreaCells)) {
      try {
        final result = await _collection
            .where('cella', isEqualTo: cell)
            .where('stato', isEqualTo: 'attiva')
            .count()
            .get();
        final Object? count = result.count;
        counts[cell] = count is int ? count : 0;
      } catch (_) {
        // Una cella senza numero: la mappa non la mostra.
      }
    }
    return counts;
  }

  /// Ascolta le segnalazioni di [userId] ovunque siano: servono ai punti, a
  /// «Le tue segnalazioni», ai «grazie» e al resoconto della settimana, che
  /// non devono dipendere dalla zona caricata. Costa tante letture quante
  /// sono le sue segnalazioni, al primo avvio. Quelle rimosse non contano.
  void listenOwn(
    String userId,
    void Function(List<Obstacle> obstacles) onChanged,
  ) {
    _ownSubscription?.cancel();
    _ownSubscription = _collection
        .where('userId', isEqualTo: userId)
        .snapshots()
        .listen((snapshot) {
          final own = <Obstacle>[];
          for (final doc in snapshot.docs) {
            try {
              final obstacle = Obstacle.fromDoc(doc);
              if (!obstacle.isRemoved) own.add(obstacle);
            } catch (_) {
              // Un documento che non si legge si salta.
            }
          }
          onChanged(own);
        }, onError: (_) {});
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
  /// `hasPhoto`; [remote] aggiunge `remote: true` (segnalata da lontano).
  /// Scrive sempre `cella` (geohash del punto, non cambia più), `stato`
  /// `attiva` e `aggiornatoIl`. [timestamp] e [updatedAt] servono ai test: di
  /// norma sono l'ora del server.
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
    Object? updatedAt,
  }) => {
    'lat': position.latitude,
    'lng': position.longitude,
    'type': type,
    'timestamp': timestamp ?? FieldValue.serverTimestamp(),
    'userId': userId,
    'cella': geohash(position.latitude, position.longitude),
    'stato': 'attiva',
    'aggiornatoIl': updatedAt ?? FieldValue.serverTimestamp(),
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

    final saved = await saveWithFallback(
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
    await _refresh([doc.id]);
    return saved;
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
  ) => withUpdatedAt({
    fields.list: FieldValue.arrayUnion([userId]),
    if (fields.stamp != null) fields.stamp!: FieldValue.serverTimestamp(),
    for (final field in fields.demote)
      if (doc.uidsIn(field).contains(userId))
        field: FieldValue.arrayRemove([userId]),
  });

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
      await _refresh(targets);
    } on FirebaseException catch (error) {
      if (error.code != 'not-found' || targets.length == 1) rethrow;
      final present = await _existing(targets);
      if (present.isEmpty) return;
      await write(present);
      await _refresh(present);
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
      batch.update(
        _collection.doc(id),
        withUpdatedAt({
          'resolvedAt': FieldValue.serverTimestamp(),
          'resolvedBy': userId,
        }),
      );
    }
    batch.set(
      _limits(userId),
      {'lastRemovalAt': FieldValue.serverTimestamp()},
      SetOptions(merge: true),
    );
    try {
      await batch.commit();
      await _refresh(targets);
    } on FirebaseException catch (error) {
      if (error.code != 'permission-denied' || obstacle.isGroup) rethrow;
      await remove(obstacle.id, userId, hasPhoto: obstacle.hasPhoto);
    }
  }

  /// Rimuove una segnalazione aggiornando `limiti/{uid}`: non si cancella ma
  /// diventa `rimossa` (con `aggiornatoIl`), così i telefoni con una copia
  /// della cella se ne accorgono; la foto, se c'è, si cancella. Con regole
  /// più vecchie che non conoscono `stato` e `limiti` ripiega sulla sola
  /// cancellazione.
  Future<void> remove(String id, String userId, {bool hasPhoto = false}) async {
    final batch = _firestore.batch()
      ..update(_collection.doc(id), withUpdatedAt({'stato': 'rimossa'}))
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
    await _refresh([id]);
  }

  void dispose() {
    _disposed = true;
    _ownSubscription?.cancel();
    _ownSubscription = null;
    for (final listener in _cells.values) {
      listener.close();
    }
    _cells.clear();
    _onChanged = null;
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
