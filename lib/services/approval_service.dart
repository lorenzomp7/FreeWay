import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

// Registrazioni approvate dall'amministratore (punto 95).
//
// Chi si registra (email o Google) ha un documento `utenti/{uid}` con stato
// 'in_attesa', creato dall'app alla prima apertura. Finché un amministratore
// non lo porta a 'approvato' si può leggere e usare tutto come l'ospite, ma
// non si scrive (segnalazioni, conferme, viaggi condivisi...): lo impediscono
// le regole di Firestore (approved()) e, per HERE e TomTom, il server API.
// L'amministratore (documento `amministratori/{uid}`) conta come approvato.
// Nessuna email automatica: le richieste si vedono in «Richieste di accesso».

/// Quello che l'app sa dell'accesso della persona.
enum AccessStatus {
  /// Non ancora noto (rete assente o primo caricamento): non blocca niente,
  /// il vero controllo sono le regole.
  unknown,

  /// Ospite senza account (o vecchio account anonimo): sola lettura.
  guest,

  /// Registrazione in attesa di approvazione.
  pending,

  /// Approvata, oppure amministratore.
  approved,

  /// Richiesta rifiutata dall'amministratore.
  rejected;

  /// Lo stato dalla lettura di `utenti/{uid}`: [exists] e [stato] vengono dal
  /// documento, [admin] da `amministratori/{uid}`.
  static AccessStatus from({
    bool exists = false,
    Object? stato,
    bool admin = false,
    bool anonymous = false,
  }) {
    if (anonymous) return AccessStatus.guest;
    if (admin) return AccessStatus.approved;
    if (!exists) return AccessStatus.pending;
    return switch (stato) {
      'approvato' => AccessStatus.approved,
      'rifiutato' => AccessStatus.rejected,
      _ => AccessStatus.pending,
    };
  }

  /// L'app lascia scrivere: approvato, oppure non ancora noto.
  bool get canWrite =>
      this == AccessStatus.approved || this == AccessStatus.unknown;
}

/// Messaggio a chi ha appena fatto la richiesta o scrive in attesa.
const kPendingApproval =
    'Registrazione ricevuta: un amministratore deve approvarla. '
    'Intanto puoi usare FreeWay come ospite.';

/// Messaggio a chi è stato rifiutato.
const kRejected =
    'La tua richiesta di accesso non è stata approvata. '
    'Puoi continuare a usare FreeWay come ospite o eliminare l\'account.';

/// Etichetta dell'azione del messaggio per chi è stato rifiutato.
const kDeleteAccountLabel = "Elimina l'account";

/// Che cosa fare quando si prova a scrivere (usato da `_blockWrite`).
enum WriteBlock { none, askSignIn, pending, rejected }

/// Se e perché una scrittura va fermata. [isGuest]: nessun accesso effettuato.
WriteBlock writeBlockFor({required bool isGuest, required AccessStatus status}) {
  if (isGuest || status == AccessStatus.guest) return WriteBlock.askSignIn;
  return switch (status) {
    AccessStatus.pending => WriteBlock.pending,
    AccessStatus.rejected => WriteBlock.rejected,
    _ => WriteBlock.none,
  };
}

/// Quello che arriva da `utenti/{uid}`: lo stato e se il documento manca
/// per certo (risposta del server, non della cache).
class AccessUpdate {
  const AccessUpdate(this.status, {this.missingOnServer = false});

  final AccessStatus status;
  final bool missingOnServer;

  /// Dalla lettura di [exists]/[stato]; [fromCache] vale se la risposta non
  /// viene dal server.
  factory AccessUpdate.fromSnapshot({
    required bool exists,
    required bool fromCache,
    Object? stato,
  }) {
    if (!exists && fromCache) return const AccessUpdate(AccessStatus.unknown);
    return AccessUpdate(
      AccessStatus.from(exists: exists, stato: stato),
      missingOnServer: !exists,
    );
  }
}

/// Ciò che serve a [AccessCheck]: l'[ApprovalService] o una finta nei test.
abstract interface class AccessSource {
  Stream<AccessUpdate> watchAccess(String uid);
  @override
  Future<bool> ensureRequest(String uid, String email);
}

/// Segue lo stato di accesso e crea la richiesta, una sola volta, quando il
/// server conferma che il documento non c'è (anche se all'avvio si era
/// offline). Non crea mai la richiesta di un amministratore.
class AccessCheck {
  AccessCheck({
    required this.source,
    required this.uid,
    required this.email,
    required this.onStatus,
    required this.onRequestCreated,
    this.confirmNotAdmin,
  });

  final AccessSource source;
  final String uid;
  final String? email;
  final void Function(AccessStatus status) onStatus;
  final void Function() onRequestCreated;

  /// Se la verifica «non è amministratore» all'avvio non è riuscita, qui si
  /// ripete prima di creare la richiesta (true = non lo è per certo).
  final Future<bool> Function()? confirmNotAdmin;

  bool _requested = false;
  StreamSubscription<AccessUpdate>? _subscription;

  void start() {
    _subscription = source.watchAccess(uid).listen((update) {
      onStatus(update.status);
      if (update.missingOnServer) _request();
    }, onError: (_) {});
  }

  Future<void> _request() async {
    final address = email;
    if (_requested || address == null) return;
    _requested = true;
    final check = confirmNotAdmin;
    if (check != null && !await check()) return;
    if (await source.ensureRequest(uid, address)) onRequestCreated();
  }

  Future<void> cancel() async => _subscription?.cancel();
}

/// Ripete [check] (che può lanciare) finché riesce; null se non ci riesce.
Future<bool?> retryAdminCheck(
  Future<bool> Function() check, {
  int attempts = 3,
  Duration delay = const Duration(seconds: 2),
}) async {
  for (var i = 0; i < attempts; i++) {
    try {
      return await check();
    } catch (_) {
      if (i < attempts - 1) await Future<void>.delayed(delay);
    }
  }
  return null;
}

/// Una richiesta di accesso in attesa.
class AccessRequest {
  const AccessRequest({
    required this.uid,
    required this.email,
    required this.createdAt,
  });

  final String uid;
  final String email;
  final DateTime? createdAt;
}

class ApprovalService implements AccessSource {
  ApprovalService(this._firestore);

  final FirebaseFirestore _firestore;

  CollectionReference<Map<String, dynamic>> get _users =>
      _firestore.collection('utenti');

  /// Il documento della richiesta, com'è ammesso dalle regole.
  static Map<String, Object?> requestData(String email) => {
    'stato': 'in_attesa',
    'email': email,
    'creatoIl': FieldValue.serverTimestamp(),
  };

  /// La decisione dell'amministratore, com'è ammessa dalle regole.
  static Map<String, Object?> decisionData(bool approve, String adminUid) => {
    'stato': approve ? 'approvato' : 'rifiutato',
    'decisoDa': adminUid,
    'decisoIl': FieldValue.serverTimestamp(),
  };

  /// Dalla più vecchia; senza data in fondo.
  static List<AccessRequest> sortRequests(Iterable<AccessRequest> requests) {
    final list = requests.toList();
    list.sort((a, b) {
      final x = a.createdAt;
      final y = b.createdAt;
      if (x == null && y == null) return 0;
      if (x == null) return 1;
      if (y == null) return -1;
      return x.compareTo(y);
    });
    return list;
  }

  /// Lo stato di [uid]; resta `unknown` finché il documento mancante arriva
  /// solo dalla cache (non si sa ancora se esiste).
  Stream<AccessStatus> watch(String uid) =>
      watchAccess(uid).map((update) => update.status);

  /// Come [watch], con in più «il server dice che il documento non c'è».
  @override
  Stream<AccessUpdate> watchAccess(String uid) {
    return _users.doc(uid).snapshots(includeMetadataChanges: true).map((s) {
      return AccessUpdate.fromSnapshot(
        exists: s.exists,
        fromCache: s.metadata.isFromCache,
        stato: s.data()?['stato'],
      );
    });
  }

  /// Crea la richiesta in attesa solo se il server dice che non esiste.
  /// Restituisce true se l'ha creata; senza rete non fa niente (false).
  @override
  Future<bool> ensureRequest(String uid, String email) async {
    try {
      final snapshot = await _users
          .doc(uid)
          .get(const GetOptions(source: Source.server));
      if (snapshot.exists) return false;
      await _users.doc(uid).set(requestData(email));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Le richieste in attesa (solo per l'amministratore). Ordinate qui per non
  /// creare un indice composito.
  Stream<List<AccessRequest>> pending() {
    return _users.where('stato', isEqualTo: 'in_attesa').snapshots().map((q) {
      return sortRequests([
        for (final d in q.docs)
          AccessRequest(
            uid: d.id,
            email: d.data()['email'] as String? ?? '',
            createdAt: switch (d.data()['creatoIl']) {
              final Timestamp t => t.toDate(),
              _ => null,
            },
          ),
      ]);
    });
  }

  /// Approva o rifiuta la richiesta di [uid].
  Future<void> decide(String uid, bool approve, String adminUid) =>
      _users.doc(uid).update(decisionData(approve, adminUid));
}
