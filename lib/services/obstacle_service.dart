import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:latlong2/latlong.dart';

import '../models/obstacle.dart';
import 'geo_utils.dart';
import 'photo_api.dart';
import 'photo_privacy.dart';
import 'vote_band.dart';

/// Un tentativo di salvataggio di una segnalazione: con o senza foto, con
/// o senza la risposta a «Si passa?», con o senza il segno «da remoto».
typedef SaveAttempt = ({bool photo, bool impact, bool remote});

/// Tipo di voto su una segnalazione.
enum VoteKind { confirm, notThere, pass, thank, resolve }

/// Esito dell'attesa di [ObstacleService.waitForSave]: [queued] se dopo
/// [ObstacleService.confirmTimeout] il server non aveva ancora confermato (la
/// segnalazione è salvata sul telefono e partirà quando c'è la rete);
/// [photoProblem] è il motivo per cui la foto non è stata salvata (solo se la
/// segnalazione è stata confermata: con [queued] la foto parte più tardi e un
/// problema si segnala con `onLatePhotoProblem`).
typedef SaveWait = ({bool queued, String? photoProblem});

/// Lettura e scrittura delle segnalazioni condivise su Firestore.
class ObstacleService {
  ObstacleService(
    this._firestore, {
    PhotoApi? photos,
    this.confirmWithin = confirmTimeout,
  }) : _photoApi = photos ?? PhotoApi();

  final FirebaseFirestore _firestore;
  final PhotoApi _photoApi;

  /// Attesa della conferma di Firestore in [add] (nei test si accorcia).
  final Duration confirmWithin;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _subscription;

  CollectionReference<Map<String, dynamic>> get _collection =>
      _firestore.collection('segnalazioni');

  /// Ascolta in tempo reale le segnalazioni, dalla più recente.
  void listen(void Function(List<Obstacle> obstacles) onChanged) {
    _subscription = _collection
        .orderBy('timestamp', descending: true)
        // Anche i cambi di stato «in attesa di invio» → confermata.
        .snapshots(includeMetadataChanges: true)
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

  /// Foto di [obstacle], o `null` se non c'è o non si riesce a leggere: le
  /// foto nuove (`photoFile`) stanno sul server delle foto, le vecchie in
  /// `foto/{id}` su Firestore.
  Future<Uint8List?> loadPhoto(Obstacle obstacle) async {
    if (obstacle.photoFile != null) return _photoApi.download(obstacle.id);
    final id = obstacle.id;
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
  /// Una [photo] (già ripulita da `cleanPhoto`: se ha ancora l'Exif si
  /// lancia un [ArgumentError] prima di ogni scrittura) non va più in
  /// `foto/{id}`: la segnalazione si salva senza foto e, solo dopo la conferma
  /// del server, la foto parte verso il server delle foto, che la attacca alla
  /// segnalazione. Il risultato è un [SaveWait]: con la segnalazione
  /// confermata, [SaveWait.photoProblem] è `null` se la foto è stata salvata
  /// (o non c'era), altrimenti il motivo; l'invio della foto non ha il limite
  /// di [confirmWithin].
  ///
  /// Senza rete la scrittura resta in coda sul telefono e il Future di
  /// Firestore non finisce finché il server non risponde: dopo
  /// [confirmWithin] [add] restituisce `queued: true` (e chiama [onQueued]).
  /// La foto parte appena la scrittura si conferma; se non riesce, avvisa
  /// [onLatePhotoProblem]. Se intanto le regole rifiutano la scrittura,
  /// l'errore va a [onLateError] senza i tentativi di ripiego (la
  /// segnalazione compare già sulla mappa del telefono).
  ///
  /// Con [impact] (la risposta a «Si passa?») si salva anche il campo
  /// `impact`; se le regole pubblicate non lo conoscono ancora, la
  /// segnalazione si salva senza. Con [remote] (chi segnala è lontano dal
  /// punto) si salva `remote: true`; se le regole pubblicate non lo
  /// conoscono ancora, la segnalazione si salva senza. I tentativi, finché
  /// le regole rifiutano: tutto, senza «da remoto», solo foto, solo
  /// risposta, nessuna delle due, formato originale.
  Future<SaveWait> add(
    LatLng position,
    String type,
    String userId, {
    Uint8List? photo,
    ObstacleImpact? impact,
    bool remote = false,
    void Function()? onQueued,
    void Function(Object error)? onLateError,
    void Function(String problem)? onLatePhotoProblem,
    String? id,
    bool Function()? skipPhoto,
  }) async {
    // Prima di ogni scrittura: una foto con l'Exif (posizione, modello del
    // telefono) non parte mai.
    if (photo != null && hasExifSegment(photo)) {
      throw ArgumentError(exifPhotoError);
    }
    final doc = id == null ? _collection.doc() : _collection.doc(id);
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

    // Oltre confirmWithin senza risposta la scrittura è in coda sul telefono:
    // un rifiuto delle regole non fa ripartire i tentativi di ripiego.
    var queued = false;
    final commit = saveWithFallback(
      photo: false,
      impact: hasImpact,
      remote: remote,
      stopFallback: () => queued,
      commit: (attempt) => combined(
        withPhoto: attempt.photo,
        withImpact: attempt.impact,
        withRemote: attempt.remote,
      ).commit(),
      legacy: () =>
          doc.set(reportData(position, type, userId, withCategory: false)),
    );
    return waitForSave(
      commit,
      upload: photo == null ? null : () => _photoApi.upload(doc.id, photo),
      skipUpload: skipPhoto,
      timeout: confirmWithin,
      onQueued: () {
        queued = true;
        onQueued?.call();
      },
      onLateError: onLateError,
      onLatePhotoProblem: onLatePhotoProblem,
    );
  }

  /// Id di una nuova segnalazione, scelto prima di salvarla (serve ad
  /// «Annulla»): si passa poi a [add] come `id`.
  String newReportId() => _collection.doc().id;

  /// Foto aggiunta dopo l'invio: senza rete o con l'Exif non parte. Con
  /// l'Exif lancia un [ArgumentError]; se è troppo grande restituisce il
  /// motivo; altrimenti la manda al server delle foto con l'id della
  /// segnalazione. `null` se è stata salvata, altrimenti il motivo.
  Future<String?> attachPhoto(String id, Uint8List photo) async {
    if (hasExifSegment(photo)) throw ArgumentError(exifPhotoError);
    if (!photoFits(photo)) return "La foto è troppo grande: prova con un'altra.";
    try {
      return await _photoApi.upload(id, photo);
    } catch (_) {
      return PhotoApi.unavailable;
    }
  }

  /// Massimo di caratteri della nota.
  static const int kNoteMaxLength = 200;

  /// Nota pulita: spazi ai lati tolti, spazi multipli e a capo diventano uno
  /// spazio, al massimo [kNoteMaxLength] caratteri; vuota → `null`.
  static String? cleanNote(String raw) {
    var text = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    // Per caratteri visibili, non per unità UTF-16: un'emoji non si spezza.
    final chars = text.characters;
    if (chars.length > kNoteMaxLength) {
      text = chars.take(kNoteMaxLength).toString().trim();
    }
    return text.isEmpty ? null : text;
  }

  /// Gravità ([impact]: solo «blocca» e «rallenta») e/o nota aggiunte
  /// dall'autore dopo l'invio, con un solo `update` di `segnalazioni/{id}`.
  /// Stessa attesa di [add]: dopo [confirmWithin] senza risposta restituisce
  /// `queued: true` (la scrittura resta in coda sul telefono); un rifiuto
  /// delle regole prima di allora si rilancia.
  Future<SaveWait> addDetails(
    String id, {
    ObstacleImpact? impact,
    String? note,
    void Function(Object error)? onLateError,
  }) {
    final text = note == null ? null : cleanNote(note);
    final data = <String, Object?>{
      if (impact == ObstacleImpact.blocks || impact == ObstacleImpact.slows)
        'impact': impact!.id,
      'nota': ?text,
    };
    if (data.isEmpty) {
      return Future.value((queued: false, photoProblem: null));
    }
    final batch = _firestore.batch()..update(_collection.doc(id), data);
    return waitForSave(
      batch.commit(),
      timeout: confirmWithin,
      onLateError: onLateError,
    );
  }

  /// Dopo quanto tempo senza conferma del server una segnalazione si dice
  /// «salvata sul telefono» (senza rete la conferma non arriva).
  static const Duration confirmTimeout = Duration(seconds: 5);

  /// Aspetta la conferma [commit] (la scrittura della segnalazione) al
  /// massimo [timeout]. Se il server conferma prima, e c'è una foto, parte
  /// [upload] e si aspetta senza limite di tempo: restituisce `queued: false`
  /// e il motivo per cui la foto non è stata salvata (`null` se è andata
  /// bene); un errore di [commit] arrivato prima si rilancia e la foto non
  /// parte. Se invece passa [timeout] restituisce subito `queued: true` e
  /// chiama [onQueued]: la segnalazione è in coda sul telefono. Quando poi si
  /// conferma, [upload] parte e un suo problema va a [onLatePhotoProblem]; un
  /// errore di [commit] che arriva dopo (per esempio le regole la rifiutano
  /// quando torna la rete) va a [onLateError] e la foto non parte. Con
  /// [skipUpload] vero subito prima dell'invio (segnalazione annullata) la
  /// foto non parte e non c'è nessun problema da segnalare.
  static Future<SaveWait> waitForSave(
    Future<void> commit, {
    Future<String?> Function()? upload,
    Duration timeout = confirmTimeout,
    void Function()? onQueued,
    void Function(Object error)? onLateError,
    void Function(String problem)? onLatePhotoProblem,
    bool Function()? skipUpload,
  }) {
    final result = Completer<SaveWait>();
    var timedOut = false;
    final timer = Timer(timeout, () {
      timedOut = true;
      onQueued?.call();
      result.complete((queued: true, photoProblem: null));
    });
    unawaited(() async {
      try {
        await commit;
      } catch (error, stack) {
        if (timedOut) {
          onLateError?.call(error);
        } else {
          timer.cancel();
          result.completeError(error, stack);
        }
        return;
      }
      // Confermata: il tempo massimo vale fin qui, non per la foto.
      timer.cancel();
      String? problem;
      if (upload != null && !(skipUpload?.call() ?? false)) {
        try {
          problem = await upload();
        } catch (_) {
          problem = PhotoApi.unavailable;
        }
      }
      if (!timedOut) {
        result.complete((queued: false, photoProblem: problem));
      } else if (problem != null) {
        onLatePhotoProblem?.call(problem);
      }
    }());
    return result.future;
  }

  /// Motivo del rifiuto di una segnalazione, in parole semplici, per «La
  /// segnalazione non è stata accettata: …». Mai il testo inglese dell'errore.
  static String rejectedReason(Object error) {
    if (error is FirebaseException) {
      return error.code == 'permission-denied'
          ? "il database l'ha rifiutata: forse hai segnalato meno di 30 "
                "secondi dopo l'ultima"
          : 'il database non ha risposto come previsto';
    }
    return 'è successo un errore imprevisto';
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
  /// Con [stopFallback] che restituisce `true` un `permission-denied` passa al
  /// chiamante senza altri tentativi. Restituisce `false` solo se c'era una
  /// foto ([photo]) e non è stata salvata.
  @visibleForTesting
  static Future<bool> saveWithFallback({
    required bool photo,
    required bool impact,
    bool remote = false,
    bool Function()? stopFallback,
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
        if (stopFallback?.call() ?? false) rethrow;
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
      await remove(
        obstacle.id,
        userId,
        hasPhoto: obstacle.hasPhoto,
        photoOnServer: obstacle.photoFile != null,
      );
    }
  }

  /// Rimuove una segnalazione aggiornando `limiti/{uid}`; con regole più
  /// vecchie che non conoscono `limiti` ripiega sulla sola rimozione. Con
  /// [hasPhoto] cancella anche `foto/{id}` (foto vecchie); con [photoOnServer]
  /// (foto nuova) chiede poi alla VM di cancellare il file, finché il token
  /// dell'autore è valido: un errore lì non blocca la rimozione.
  Future<void> remove(
    String id,
    String userId, {
    bool hasPhoto = false,
    bool photoOnServer = false,
  }) async {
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
    if (photoOnServer) {
      try {
        await _photoApi.delete(id);
      } catch (_) {
        // Il file orfano non deve impedire la rimozione.
      }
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
