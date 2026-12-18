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

class ApprovalService {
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
  Stream<AccessStatus> watch(String uid) {
    return _users.doc(uid).snapshots(includeMetadataChanges: true).map((s) {
      if (!s.exists && s.metadata.isFromCache) return AccessStatus.unknown;
      return AccessStatus.from(exists: s.exists, stato: s.data()?['stato']);
    });
  }

  /// Crea la richiesta in attesa solo se il server dice che non esiste.
  /// Restituisce true se l'ha creata; senza rete non fa niente (false).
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
