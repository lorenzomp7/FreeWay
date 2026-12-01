import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

/// Ascensore o rampa mobile che di solito c'è ma oggi non funziona, come
/// gli avvisi "Elevator out of service" di Google Maps per le stazioni.
const String kOutOfServiceType = 'Ascensore o rampa fuori servizio';

/// Tipologie di ostacolo selezionabili, raggruppate per categoria.
const Map<String, List<String>> obstacleTypesByCategory = {
  'Dislivello e pavimentazione': [
    'Mancanza di rampa/ascensore',
    'Gradino che rende impossibile il passaggio',
    'Tratto di strada troppo ripido',
    'Buche o pavimentazione accidentata',
    'Tratto con sassi/ghiaia',
  ],
  'Ingresso e passaggio': [
    'Porte strette o con apertura difficile',
    'Tornelli non accessibili',
    'Palo o colonna lungo la via pedonale',
  ],
  'Sicurezza': [
    'Incrocio o passaggio con scarsa visibilità',
    'Mancanza di segnaletica adeguata',
  ],
  'Ostacoli temporanei': [
    kOutOfServiceType,
    'Auto parcheggiata su scivolo o marciapiede',
    'Cantieri con percorsi accessibili bloccati',
    'Rifiuti o ingombri che ostruiscono il passaggio',
  ],
};

/// Icone dei gruppi nella scheda di segnalazione.
const Map<String, IconData> obstacleCategoryIcons = {
  'Dislivello e pavimentazione': Icons.stairs_rounded,
  'Ingresso e passaggio': Icons.meeting_room_outlined,
  'Sicurezza': Icons.shield_outlined,
  'Ostacoli temporanei': Icons.construction_rounded,
};

/// Categoria di un tipo di ostacolo: quella della lista
/// [obstacleTypesByCategory] o, per i testi delle versioni precedenti, quella
/// ricavata da parole chiave.
String obstacleCategoryOf(String type) {
  for (final entry in obstacleTypesByCategory.entries) {
    if (entry.value.contains(type)) return entry.key;
  }
  bool has(String text) => type.contains(text);
  if (has('rampa') ||
      has('ascensore') ||
      has('Gradino') ||
      has('ripido') ||
      has('Buche') ||
      has('pavimentazione') ||
      has('sassi') ||
      has('ghiaia')) {
    return 'Dislivello e pavimentazione';
  }
  if (has('Porte') || has('Tornelli') || has('Palo') || has('colonna')) {
    return 'Ingresso e passaggio';
  }
  if (has('visibilità') || has('segnaletica')) return 'Sicurezza';
  if (has('Auto') ||
      has('parcheggiata') ||
      has('Cantieri') ||
      has('Rifiuti') ||
      has('ingombri')) {
    return 'Ostacoli temporanei';
  }
  return 'Altro';
}

/// Quanto pesa un ostacolo per chi va in sedia a rotelle.
enum ObstacleImpact {
  /// Non si passa: il percorso deve girarci intorno.
  blocks('blocca', 'Blocca il passaggio'),

  /// Si passa, ma con fatica o più lentamente.
  slows('rallenta', 'Si passa, ma rallenta'),

  /// Non ostacola il passaggio, ma è bene saperlo.
  informs('informa', 'Da sapere');

  const ObstacleImpact(this.id, this.label);

  /// Valore salvato su Firestore (campo `impact`).
  final String id;
  final String label;

  /// La risposta a «Si passa?» salvata da chi ha segnalato: solo
  /// `'blocca'` o `'rallenta'`; qualunque altro valore (anche assente) è
  /// `null`.
  static ObstacleImpact? reportedFromId(Object? value) => switch (value) {
    'blocca' => ObstacleImpact.blocks,
    'rallenta' => ObstacleImpact.slows,
    _ => null,
  };
}

/// Gravità tipica di ogni tipo di [obstacleTypesByCategory].
const Map<String, ObstacleImpact> kObstacleImpact = {
  'Mancanza di rampa/ascensore': ObstacleImpact.blocks,
  'Gradino che rende impossibile il passaggio': ObstacleImpact.blocks,
  'Tratto di strada troppo ripido': ObstacleImpact.blocks,
  'Buche o pavimentazione accidentata': ObstacleImpact.slows,
  'Tratto con sassi/ghiaia': ObstacleImpact.slows,
  'Porte strette o con apertura difficile': ObstacleImpact.slows,
  'Tornelli non accessibili': ObstacleImpact.blocks,
  'Palo o colonna lungo la via pedonale': ObstacleImpact.slows,
  'Incrocio o passaggio con scarsa visibilità': ObstacleImpact.informs,
  'Mancanza di segnaletica adeguata': ObstacleImpact.informs,
  kOutOfServiceType: ObstacleImpact.blocks,
  'Auto parcheggiata su scivolo o marciapiede': ObstacleImpact.slows,
  'Cantieri con percorsi accessibili bloccati': ObstacleImpact.blocks,
  'Rifiuti o ingombri che ostruiscono il passaggio': ObstacleImpact.slows,
};

/// Tipi che di solito non si superano in sedia a rotelle: l'elenco
/// predefinito di «Ostacoli che non posso superare».
const Set<String> kDefaultBlockingTypes = {
  'Mancanza di rampa/ascensore',
  'Gradino che rende impossibile il passaggio',
  'Tratto di strada troppo ripido',
  'Tornelli non accessibili',
  kOutOfServiceType,
  'Cantieri con percorsi accessibili bloccati',
};

/// Gravità tipica di un tipo di ostacolo: quella di [kObstacleImpact] o,
/// per i testi delle versioni precedenti, quella ricavata da parole chiave.
ObstacleImpact obstacleImpactOf(String type) {
  final known = kObstacleImpact[type];
  if (known != null) return known;
  bool has(String text) => type.contains(text);
  if (has('Gradino') ||
      has('rampa') ||
      has('ascensore') ||
      has('Tornelli') ||
      has('Cantieri') ||
      has('ripido')) {
    return ObstacleImpact.blocks;
  }
  if (has('segnaletica') || has('visibilità')) return ObstacleImpact.informs;
  return ObstacleImpact.slows;
}

/// Risposta a "Si riesce a passare in sedia a rotelle?" su un ostacolo.
enum PassVote {
  yes('passYesBy', 'passYesRemoteBy', 'Sì'),
  hard('passHardBy', 'passHardRemoteBy', 'A fatica'),
  no('passNoBy', 'passNoRemoteBy', 'No');

  const PassVote(this.field, this.remoteField, this.label);

  /// Campo di Firestore con gli uid di chi ha dato questa risposta sul
  /// posto.
  final String field;

  /// Campo con gli uid di chi l'ha data da lontano (vedi `vote_band.dart`):
  /// si mostrano, ma non contano per [Obstacle.isWheelchairPassable].
  final String remoteField;
  final String label;
}

/// Segnalazione di un ostacolo salvata su Firestore (collezione `segnalazioni`).
class Obstacle {
  Obstacle({
    required this.id,
    required this.position,
    required this.type,
    this.reportedAt,
    this.userId,
    String? category,
    this.confirmedBy = const [],
    this.lastConfirmedAt,
    this.notThereBy = const [],
    this.lastNotThereAt,
    this.hasPhoto = false,
    this.passYesBy = const [],
    this.passHardBy = const [],
    this.passNoBy = const [],
    this.thankedBy = const [],
    this.resolvedAt,
    this.resolvedBy,
    this.reportedImpact,
    this.reportedRemotely = false,
    this.confirmedRemoteBy = const [],
    this.notThereRemoteBy = const [],
    this.passYesRemoteBy = const [],
    this.passHardRemoteBy = const [],
    this.passNoRemoteBy = const [],
  }) : _storedCategory = category;

  final String id;
  final LatLng position;
  final String type;
  final DateTime? reportedAt;

  /// Chi ha fatto la segnalazione (assente nelle segnalazioni più vecchie).
  final String? userId;

  /// Utenti che hanno confermato che l'ostacolo è ancora presente.
  final List<String> confirmedBy;
  final DateTime? lastConfirmedAt;

  /// Chi ha detto "non c'è più" senza poterlo rimuovere (gli ospiti).
  final List<String> notThereBy;
  final DateTime? lastNotThereAt;

  /// C'è una foto in `foto/{id}`, da caricare solo aprendo la scheda.
  final bool hasPhoto;

  /// Chi ha detto che in sedia a rotelle si passa, a fatica o no.
  final List<String> passYesBy;
  final List<String> passHardBy;
  final List<String> passNoBy;

  /// Chi ha ringraziato l'autore della segnalazione.
  final List<String> thankedBy;

  /// Quando e da chi è stato detto "L'ostacolo non c'è più": la segnalazione
  /// resta salvata, così chi l'ha fatta tiene i punti, ma sparisce dalla mappa.
  final DateTime? resolvedAt;
  final String? resolvedBy;

  bool get isResolved => resolvedAt != null || resolvedBy != null;

  /// Risposta di chi ha segnalato a «Si passa?» (facoltativa): per questa
  /// segnalazione vale più della gravità tipica del tipo.
  final ObstacleImpact? reportedImpact;

  /// Segnalata da lontano (campo `remote`): resta «Segnalata da remoto»
  /// finché qualcuno non la conferma sul posto.
  final bool reportedRemotely;

  /// Voti dati da lontano (vedi `vote_band.dart`): si mostrano, ma non
  /// tolgono l'ostacolo dalla mappa, non contano per «si passa» e non ne
  /// allungano la durata. I campi senza «Remote» sono i voti sul posto.
  final List<String> confirmedRemoteBy;
  final List<String> notThereRemoteBy;
  final List<String> passYesRemoteBy;
  final List<String> passHardRemoteBy;
  final List<String> passNoRemoteBy;

  final String? _storedCategory;

  factory Obstacle.fromDoc(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    return Obstacle.fromMap(doc.id, doc.data());
  }

  factory Obstacle.fromMap(String id, Map<String, dynamic> data) {
    final timestamp = data['timestamp'];
    final confirmed = data['lastConfirmedAt'];
    final notThere = data['lastNotThereAt'];
    final resolved = data['resolvedAt'];
    return Obstacle(
      id: id,
      position: LatLng(
        (data['lat'] as num).toDouble(),
        (data['lng'] as num).toDouble(),
      ),
      type: data['type'] as String,
      reportedAt: timestamp is Timestamp ? timestamp.toDate() : null,
      userId: data['userId'] as String?,
      category: data['category'] as String?,
      confirmedBy:
          (data['confirmedBy'] as List?)?.whereType<String>().toList() ??
          const [],
      lastConfirmedAt: confirmed is Timestamp ? confirmed.toDate() : null,
      notThereBy:
          (data['notThereBy'] as List?)?.whereType<String>().toList() ??
          const [],
      lastNotThereAt: notThere is Timestamp ? notThere.toDate() : null,
      hasPhoto: data['hasPhoto'] == true,
      passYesBy: _uids(data[PassVote.yes.field]),
      passHardBy: _uids(data[PassVote.hard.field]),
      passNoBy: _uids(data[PassVote.no.field]),
      thankedBy: _uids(data['thankedBy']),
      // Appena scritto, l'ora del server può non essere ancora arrivata.
      resolvedAt: resolved is Timestamp ? resolved.toDate() : null,
      resolvedBy: data['resolvedBy'] as String?,
      reportedImpact: ObstacleImpact.reportedFromId(data['impact']),
      reportedRemotely: data['remote'] == true,
      confirmedRemoteBy: _uids(data['confirmedRemoteBy']),
      notThereRemoteBy: _uids(data['notThereRemoteBy']),
      passYesRemoteBy: _uids(data[PassVote.yes.remoteField]),
      passHardRemoteBy: _uids(data[PassVote.hard.remoteField]),
      passNoRemoteBy: _uids(data[PassVote.no.remoteField]),
    );
  }

  static List<String> _uids(Object? value) =>
      (value as List?)?.whereType<String>().toList() ?? const [];

  /// Gli uid salvati nel campo di voto [field] di Firestore (vuoto per un
  /// campo che non è un elenco di voti).
  List<String> uidsIn(String field) => switch (field) {
    'confirmedBy' => confirmedBy,
    'notThereBy' => notThereBy,
    'passYesBy' => passYesBy,
    'passHardBy' => passHardBy,
    'passNoBy' => passNoBy,
    'thankedBy' => thankedBy,
    'confirmedRemoteBy' => confirmedRemoteBy,
    'notThereRemoteBy' => notThereRemoteBy,
    'passYesRemoteBy' => passYesRemoteBy,
    'passHardRemoteBy' => passHardRemoteBy,
    'passNoRemoteBy' => passNoRemoteBy,
    _ => const [],
  };

  /// Segnalata da remoto e non ancora confermata da nessuno sul posto.
  bool get isRemoteUnconfirmed => reportedRemotely && confirmedBy.isEmpty;

  /// Risposte a «Si passa?» date da lontano.
  int get remotePassVoteCount =>
      passYesRemoteBy.length + passHardRemoteBy.length + passNoRemoteBy.length;

  /// [uid] può ringraziare chi ha segnalato: una volta, e solo se la
  /// segnalazione è di qualcun altro e se ne conosce l'autore.
  bool canBeThankedBy(String? uid) =>
      uid != null &&
      userId != null &&
      !isReportedBy(uid) &&
      !thankedBy.contains(uid);

  int get passVoteCount =>
      passYesBy.length + passHardBy.length + passNoBy.length;

  /// [uid] può dire se si passa: una volta sola e non sulla propria
  /// segnalazione. Con [remote] (chi vota è lontano) neanche se ha già
  /// risposto da lontano; da vicino invece la risposta data da lontano si
  /// può ridare, e sostituisce quella.
  bool canVotePassBy(String? uid, {bool remote = false}) =>
      uid != null &&
      !isReportedBy(uid) &&
      !passYesBy.contains(uid) &&
      !passHardBy.contains(uid) &&
      !passNoBy.contains(uid) &&
      !(remote &&
          (passYesRemoteBy.contains(uid) ||
              passHardRemoteBy.contains(uid) ||
              passNoRemoteBy.contains(uid)));

  /// Almeno due persone dicono che in sedia a rotelle si passa, e sono più
  /// di quelle che dicono "a fatica" o "no": i percorsi in sedia a rotelle
  /// non lo evitano più.
  bool get isWheelchairPassable =>
      passYesBy.length >= 2 &&
      passYesBy.length > passHardBy.length + passNoBy.length;

  /// Chi dice «No» è più di chi dice «Sì» e «A fatica» insieme: per la
  /// comunità l'ostacolo blocca il passaggio, qualunque sia il tipo.
  bool get isVotedImpassable =>
      passNoBy.isNotEmpty &&
      passNoBy.length > passYesBy.length + passHardBy.length;

  /// Gravità di questo ostacolo: i voti «No» della maggioranza, poi la
  /// risposta di chi ha segnalato, poi la gravità tipica del tipo.
  ObstacleImpact get impact => isVotedImpassable
      ? ObstacleImpact.blocks
      : (reportedImpact ?? obstacleImpactOf(type));

  /// Per esempio "In sedia a rotelle: si passa per 2 persone, no per 1".
  String? get passLabel {
    if (passVoteCount == 0) return null;
    String people(int n) => n == 1 ? '1 persona' : '$n persone';
    final parts = [
      if (passYesBy.isNotEmpty) 'si passa per ${people(passYesBy.length)}',
      if (passHardBy.isNotEmpty) 'a fatica per ${people(passHardBy.length)}',
      if (passNoBy.isNotEmpty) 'non si passa per ${people(passNoBy.length)}',
    ];
    return 'In sedia a rotelle: ${parts.join(', ')}';
  }

  int get confirmationCount => confirmedBy.length;

  /// Dopo quanto tempo senza conferme sparisce un ostacolo temporaneo di
  /// cui non si conosce una durata tipica.
  static const Duration temporaryLifetime = Duration(days: 14);

  /// Un'auto in sosta di solito se ne va in qualche ora.
  static const Duration parkedCarLifetime = Duration(days: 1);

  /// Rifiuti e ingombri si portano via in pochi giorni.
  static const Duration clutterLifetime = Duration(days: 3);

  /// Un cantiere dura settimane.
  static const Duration worksLifetime = Duration(days: 30);

  /// Un ascensore guasto di solito si ripara in un paio di giorni: se
  /// nessuno conferma che è ancora fermo, l'avviso sparisce presto.
  static const Duration outOfServiceLifetime = Duration(days: 2);

  /// Dopo quanto tempo senza conferme sparisce questo ostacolo, secondo il
  /// tipo; `null` per gli ostacoli permanenti. Ogni conferma fa ripartire
  /// il conteggio.
  Duration? get lifetime {
    if (!isTemporary) return null;
    if (isOutOfService) return outOfServiceLifetime;
    if (_has('Auto') || _has('parcheggiata')) return parkedCarLifetime;
    if (_has('Cantieri')) return worksLifetime;
    if (_has('Rifiuti') || _has('ingombri')) return clutterLifetime;
    return temporaryLifetime;
  }

  /// Auto in sosta, cantieri e ingombri: ostacoli destinati a sparire.
  bool get isTemporary => category == 'Ostacoli temporanei';

  /// Ascensore o rampa fuori servizio.
  bool get isOutOfService => type == kOutOfServiceType;

  /// Ultima volta che qualcuno ha segnalato o confermato l'ostacolo.
  DateTime? get lastSeenAt {
    final reported = reportedAt;
    final confirmed = lastConfirmedAt;
    if (reported == null) return confirmed;
    if (confirmed == null) return reported;
    return confirmed.isAfter(reported) ? confirmed : reported;
  }

  /// Quando un ostacolo temporaneo smette di essere mostrato, se nessuno
  /// conferma che c'è ancora. `null` per gli ostacoli permanenti.
  DateTime? get expiresAt {
    final seen = lastSeenAt;
    final duration = lifetime;
    if (duration == null || seen == null) return null;
    return seen.add(duration);
  }

  bool isExpired([DateTime? now]) {
    final expiry = expiresAt;
    return expiry != null && (now ?? DateTime.now()).isAfter(expiry);
  }

  /// Voti "non c'è più" che bastano a togliere l'ostacolo dalla mappa.
  static const int notThereVotesToHide = 2;

  /// Almeno due persone hanno detto che non c'è più, e dopo di loro nessuno
  /// ha confermato che c'è ancora (come i voti "Still there / Not there" di
  /// Google Maps).
  bool get isDismissedByVotes {
    if (notThereBy.length < notThereVotesToHide) return false;
    final confirmed = lastConfirmedAt;
    final voted = lastNotThereAt;
    return confirmed == null || (voted != null && voted.isAfter(confirmed));
  }

  /// Da non mostrare né usare nei percorsi: risolto, scaduto o tolto dai voti.
  bool isHidden([DateTime? now]) =>
      isResolved || isExpired(now) || isDismissedByVotes;

  /// [uid] può votare che l'ostacolo non c'è più (con [remote], da lontano).
  bool canVoteNotThereBy(String? uid, {bool remote = false}) =>
      uid != null &&
      !isReportedBy(uid) &&
      !notThereBy.contains(uid) &&
      !(remote && notThereRemoteBy.contains(uid));

  /// La segnalazione è stata fatta da [uid].
  bool isReportedBy(String? uid) => uid != null && userId == uid;

  /// [uid] può confermare che l'ostacolo c'è ancora (con [remote], da
  /// lontano).
  bool canBeConfirmedBy(String? uid, {bool remote = false}) =>
      uid != null &&
      !isReportedBy(uid) &&
      !confirmedBy.contains(uid) &&
      !(remote && confirmedRemoteBy.contains(uid));

  bool _has(String text) => type.contains(text);

  IconData get icon {
    if (_has('rampa') || _has('ascensore')) return Icons.elevator_outlined;
    if (_has('Gradino')) return Icons.stairs_rounded;
    if (_has('ripido')) return Icons.trending_up_rounded;
    if (_has('Buche') || _has('pavimentazione')) return Icons.texture_rounded;
    if (_has('sassi') || _has('ghiaia')) return Icons.grain_rounded;
    if (_has('Porte')) return Icons.sensor_door_outlined;
    if (_has('Tornelli')) return Icons.block_rounded;
    if (_has('Palo') || _has('colonna')) return Icons.height_rounded;
    if (_has('visibilità')) return Icons.visibility_off_rounded;
    if (_has('segnaletica')) return Icons.signpost_rounded;
    if (_has('Auto') || _has('parcheggiata')) {
      return Icons.directions_car_rounded;
    }
    if (_has('Cantieri')) return Icons.construction_rounded;
    if (_has('Rifiuti') || _has('ingombri')) {
      return Icons.delete_outline_rounded;
    }
    return Icons.warning_amber_rounded;
  }

  Color get color {
    if (_has('rampa') ||
        _has('ascensore') ||
        _has('Gradino') ||
        _has('ripido')) {
      return const Color(0xFFD92D20);
    }
    if (_has('Buche') ||
        _has('pavimentazione') ||
        _has('sassi') ||
        _has('ghiaia')) {
      return const Color(0xFFDC6803);
    }
    if (_has('Porte') || _has('Tornelli') || _has('Palo') || _has('colonna')) {
      return const Color(0xFF7839EE);
    }
    if (_has('visibilità') || _has('segnaletica')) {
      return const Color(0xFFA16207);
    }
    if (_has('Auto') ||
        _has('parcheggiata') ||
        _has('Cantieri') ||
        _has('Rifiuti') ||
        _has('ingombri')) {
      return const Color(0xFF1570EF);
    }
    return const Color(0xFF667085);
  }

  /// Categoria salvata su Firestore o, se manca, ricavata dal tipo.
  String get category {
    final stored = _storedCategory;
    if (stored != null && obstacleTypesByCategory.containsKey(stored)) {
      return stored;
    }
    return obstacleCategoryOf(type);
  }
}

/// Quanti "grazie" hanno ricevuto in tutto le segnalazioni di [userId].
int thanksReceived(Iterable<Obstacle> obstacles, String? userId) {
  if (userId == null) return 0;
  return obstacles
      .where((o) => o.isReportedBy(userId))
      .fold(0, (total, o) => total + o.thankedBy.length);
}
