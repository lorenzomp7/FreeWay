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

/// Icona del tipo di ostacolo [type] (come [Obstacle.icon], anche senza una
/// segnalazione: serve alla griglia dei tipi).
IconData obstacleIconOf(String type) {
  bool has(String text) => type.contains(text);
  if (has('rampa') || has('ascensore')) return Icons.elevator_outlined;
  if (has('Gradino')) return Icons.stairs_rounded;
  if (has('ripido')) return Icons.trending_up_rounded;
  if (has('Buche') || has('pavimentazione')) return Icons.texture_rounded;
  if (has('sassi') || has('ghiaia')) return Icons.grain_rounded;
  if (has('Porte')) return Icons.sensor_door_outlined;
  if (has('Tornelli')) return Icons.block_rounded;
  if (has('Palo') || has('colonna')) return Icons.height_rounded;
  if (has('visibilità')) return Icons.visibility_off_rounded;
  if (has('segnaletica')) return Icons.signpost_rounded;
  if (has('Auto') || has('parcheggiata')) {
    return Icons.directions_car_rounded;
  }
  if (has('Cantieri')) return Icons.construction_rounded;
  if (has('Rifiuti') || has('ingombri')) {
    return Icons.delete_outline_rounded;
  }
  return Icons.warning_amber_rounded;
}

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
    this.members = const [],
    this.unreliableBy = const [],
    this.photoFlaggedBy = const [],
    this.photoHidden = false,
    this.photoFlagRegistered = false,
    this.photoReview,
    this.photoFile,
    this.pending = false,
    this.note,
  }) : _storedCategory = category;

  /// Più segnalazioni dello stesso problema raggruppate in lettura (vedi
  /// `obstacle_groups.dart`), dalla più vecchia alla più recente. Il gruppo
  /// prende id, posizione e autore dalla più vecchia (l'«ancora») e tipo,
  /// icona e colore dalla più grave; gli elenchi dei voti sono l'unione
  /// senza doppioni, le ore le più recenti.
  factory Obstacle.merged(List<Obstacle> members) {
    assert(members.isNotEmpty);
    final docs = [for (final m in members) ...m.documents]..sort(compareByAge);
    if (docs.length == 1) return docs.single;
    final anchor = docs.first;
    int rank(ObstacleImpact impact) => switch (impact) {
      ObstacleImpact.blocks => 0,
      ObstacleImpact.slows => 1,
      ObstacleImpact.informs => 2,
    };
    final typeCount = <String, int>{};
    for (final d in docs) {
      typeCount[d.type] = (typeCount[d.type] ?? 0) + 1;
    }
    // La più grave; a parità quella col tipo segnalato più volte; poi la
    // più vecchia.
    var principal = anchor;
    for (final d in docs.skip(1)) {
      final byImpact = rank(d.impact).compareTo(rank(principal.impact));
      if (byImpact < 0 ||
          (byImpact == 0 && typeCount[d.type]! > typeCount[principal.type]!)) {
        principal = d;
      }
    }
    List<String> union(List<String> Function(Obstacle d) field) => [
      ...{for (final d in docs) ...field(d)},
    ];
    DateTime? latest(DateTime? Function(Obstacle d) field) {
      DateTime? best;
      for (final d in docs) {
        final value = field(d);
        if (value != null && (best == null || value.isAfter(best))) {
          best = value;
        }
      }
      return best;
    }

    // La foto del gruppo: la prima segnalazione con foto, preferendo quella
    // del tipo principale.
    final photo =
        docs.where((d) => d.hasPhoto && d.type == principal.type).firstOrNull ??
        docs.where((d) => d.hasPhoto).firstOrNull;
    ObstacleImpact? reported;
    for (final d in docs) {
      final impact = d.reportedImpact;
      if (impact != null && (reported == null || rank(impact) < rank(reported))) {
        reported = impact;
      }
    }
    return Obstacle(
      id: anchor.id,
      position: anchor.position,
      type: principal.type,
      category: principal.category,
      reportedAt: anchor.reportedAt,
      userId: anchor.userId,
      confirmedBy: union((d) => d.confirmedBy),
      lastConfirmedAt: latest((d) => d.lastConfirmedAt),
      notThereBy: union((d) => d.notThereBy),
      lastNotThereAt: latest((d) => d.lastNotThereAt),
      hasPhoto: docs.any((d) => d.hasPhoto),
      passYesBy: union((d) => d.passYesBy),
      passHardBy: union((d) => d.passHardBy),
      passNoBy: union((d) => d.passNoBy),
      thankedBy: union((d) => d.thankedBy),
      reportedImpact: reported,
      reportedRemotely: docs.every((d) => d.reportedRemotely),
      confirmedRemoteBy: union((d) => d.confirmedRemoteBy),
      notThereRemoteBy: union((d) => d.notThereRemoteBy),
      passYesRemoteBy: union((d) => d.passYesRemoteBy),
      passHardRemoteBy: union((d) => d.passHardRemoteBy),
      passNoRemoteBy: union((d) => d.passNoRemoteBy),
      unreliableBy: union((d) => d.unreliableBy),
      photoFlaggedBy: photo?.photoFlaggedBy ?? const [],
      photoHidden: photo?.photoHidden ?? false,
      photoFlagRegistered: photo?.photoFlagRegistered ?? false,
      photoReview: photo?.photoReview,
      photoFile: photo?.photoFile,
      pending: docs.any((d) => d.pending),
      members: List.unmodifiable(docs),
    );
  }

  /// Ordine dalla segnalazione più vecchia: ora (le segnalazioni senza ora
  /// per prime), poi id.
  static int compareByAge(Obstacle a, Obstacle b) {
    final at = a.reportedAt, bt = b.reportedAt;
    if (at != bt) {
      if (at == null) return -1;
      if (bt == null) return 1;
      final byTime = at.compareTo(bt);
      if (byTime != 0) return byTime;
    }
    return a.id.compareTo(b.id);
  }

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

  /// Chi ha segnalato che la segnalazione è falsa o non affidabile (punto
  /// 33): abbassa l'affidabilità mostrata, non nasconde nulla.
  final List<String> unreliableBy;

  /// Chi ha segnalato un problema della foto (punto 33): persona o targa
  /// riconoscibile, contenuto offensivo, foto non pertinente o non
  /// aggiornata. I motivi sono in `moderazione/{id}_{uid}`.
  final List<String> photoFlaggedBy;

  /// La foto è nascosta in attesa di controllo: la vede solo chi l'ha
  /// scattata (e l'amministratore).
  final bool photoHidden;

  /// Almeno una delle segnalazioni della foto viene da un account registrato.
  final bool photoFlagRegistered;

  /// Esito del controllo dell'amministratore: `'ok'` (la foto resta) o
  /// `'rimossa'`.
  final String? photoReview;

  /// Nome del file della foto sul server delle foto (campo `foto.file`);
  /// `null` per le foto vecchie, che stanno in `foto/{id}` su Firestore.
  final String? photoFile;

  /// Scritta sul telefono ma non ancora confermata dal server (per esempio
  /// senza rete): l'app la mostra «In attesa di invio». Un gruppo lo è se
  /// almeno una delle sue segnalazioni lo è.
  final bool pending;

  /// Nota di chi ha segnalato (1-200 caratteri), aggiunta dopo l'invio.
  final String? note;

  final String? _storedCategory;

  /// Le segnalazioni raggruppate in questo ostacolo; vuoto per una
  /// segnalazione singola.
  final List<Obstacle> members;

  /// Più segnalazioni raggruppate.
  bool get isGroup => members.length > 1;

  /// I documenti di Firestore dietro a questo ostacolo: i membri del gruppo
  /// o la segnalazione stessa.
  List<Obstacle> get documents => members.isEmpty ? [this] : members;

  /// Le note di chi ha segnalato, una per segnalazione che ne ha.
  List<String> get notes => [
    for (final d in documents)
      if (d.note != null) d.note!,
  ];

  /// Chi ha segnalato, senza doppioni (`doc:<id>` per le segnalazioni senza
  /// autore): lo stesso utente con due invii conta una volta.
  Set<String> get reporterIds => {
    for (final d in documents) d.userId ?? 'doc:${d.id}',
  };

  int get reporterCount => reporterIds.length;

  /// La segnalazione di cui mostrare la foto: questa, o nel gruppo la prima
  /// con foto preferendo quella del tipo principale; `null` senza foto.
  Obstacle? get photoDocument {
    if (members.isEmpty) return hasPhoto ? this : null;
    return members.where((d) => d.hasPhoto && d.type == type).firstOrNull ??
        members.where((d) => d.hasPhoto).firstOrNull;
  }

  /// [uid] può segnalare un problema della foto: non la propria, non
  /// nascosta e una volta sola (un solo documento di moderazione per persona
  /// e segnalazione, anche con «non affidabile»).
  bool canFlagPhotoBy(String? uid) {
    final doc = photoDocument;
    return uid != null &&
        doc != null &&
        doc.userId != uid &&
        !doc.photoHidden &&
        !doc.photoFlaggedBy.contains(uid) &&
        !doc.unreliableBy.contains(uid);
  }

  /// Le segnalazioni altrui che [uid] può ancora dire false o non
  /// affidabili.
  List<Obstacle> unreliableTargetsFor(String uid) => votableBy(
    uid,
    (d) => d.unreliableBy.contains(uid) || d.photoFlaggedBy.contains(uid),
  );

  /// [uid] può dire che la segnalazione è falsa o non affidabile.
  bool canFlagReportBy(String? uid) =>
      uid != null && unreliableTargetsFor(uid).isNotEmpty;

  /// Gli altri tipi segnalati nel gruppo, oltre a [type].
  List<String> get otherTypes => [
    ...{
      for (final d in documents)
        if (d.type != type) d.type,
    },
  ];

  factory Obstacle.fromDoc(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    return Obstacle.fromMap(
      doc.id,
      doc.data(),
      pending: doc.metadata.hasPendingWrites,
    );
  }

  factory Obstacle.fromMap(
    String id,
    Map<String, dynamic> data, {
    bool pending = false,
  }) {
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
      unreliableBy: _uids(data['unreliableBy']),
      photoFlaggedBy: _uids(data['photoFlaggedBy']),
      photoHidden: data['photoHidden'] == true,
      photoFlagRegistered: data['photoFlagRegistered'] == true,
      photoReview: switch (data['photoReview']) {
        final String review when review == 'ok' || review == 'rimossa' =>
          review,
        _ => null,
      },
      photoFile: switch (data['foto']) {
        {'file': final String file} when file.isNotEmpty => file,
        _ => null,
      },
      pending: pending,
      note: switch (data['nota']) {
        final String n when n.trim().isNotEmpty => n,
        _ => null,
      },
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

  /// Le segnalazioni di questo ostacolo su cui [uid] può ancora votare: non
  /// le proprie e non quelle per cui [done] dice che ha già votato. Con
  /// [principalOnly] solo quelle del tipo principale ([type]): «non c'è
  /// più» riguarda solo loro.
  List<Obstacle> votableBy(
    String uid,
    bool Function(Obstacle d) done, {
    bool principalOnly = false,
  }) => [
    for (final d in documents)
      if (d.userId != uid && !done(d) && (!principalOnly || d.type == type)) d,
  ];

  /// [uid] può ringraziare chi ha segnalato: una volta, e solo se la
  /// segnalazione è di qualcun altro e se ne conosce l'autore.
  bool canBeThankedBy(String? uid) =>
      uid != null &&
      !isReportedBy(uid) &&
      votableBy(
        uid,
        (d) => d.userId == null || d.thankedBy.contains(uid),
      ).isNotEmpty;

  int get passVoteCount =>
      passYesBy.length + passHardBy.length + passNoBy.length;

  /// [uid] può dire se si passa: una volta sola e non sulla propria
  /// segnalazione. Con [remote] (chi vota è lontano) neanche se ha già
  /// risposto da lontano; da vicino invece la risposta data da lontano si
  /// può ridare, e sostituisce quella.
  bool canVotePassBy(String? uid, {bool remote = false}) =>
      uid != null &&
      !isReportedBy(uid) &&
      votableBy(uid, (d) => d.hasPassVoteBy(uid, remote: remote)).isNotEmpty;

  /// [uid] ha già risposto a «Si passa?» su questa segnalazione: sul posto
  /// o, con [remote], anche da lontano.
  bool hasPassVoteBy(String uid, {bool remote = false}) =>
      passYesBy.contains(uid) ||
      passHardBy.contains(uid) ||
      passNoBy.contains(uid) ||
      (remote &&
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
  /// conferma che c'è ancora. `null` per gli ostacoli permanenti. Per un
  /// gruppo la scadenza più lontana dei membri (`null` se uno è permanente).
  DateTime? get expiresAt {
    if (members.isNotEmpty) {
      DateTime? farthest;
      for (final d in members) {
        final expiry = d.expiresAt;
        if (expiry == null) return null;
        if (farthest == null || expiry.isAfter(farthest)) farthest = expiry;
      }
      return farthest;
    }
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
  ///
  /// Per un gruppo vale solo se lo sono tutte le sue segnalazioni: gli
  /// elenchi uniti mescolerebbero voti e conferme di segnalazioni diverse.
  bool get isDismissedByVotes {
    if (members.isNotEmpty) return members.every((d) => d.isDismissedByVotes);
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
      votableBy(
        uid,
        (d) =>
            d.notThereBy.contains(uid) ||
            (remote && d.notThereRemoteBy.contains(uid)),
        principalOnly: true,
      ).isNotEmpty;

  /// La segnalazione è stata fatta da [uid]; per un gruppo, tutte le
  /// segnalazioni del gruppo.
  bool isReportedBy(String? uid) =>
      uid != null &&
      (members.isEmpty
          ? userId == uid
          : members.every((d) => d.userId == uid));

  /// Almeno una segnalazione di questo ostacolo è di [uid].
  bool hasReportBy(String? uid) =>
      uid != null && documents.any((d) => d.userId == uid);

  /// [uid] può confermare che l'ostacolo c'è ancora (con [remote], da
  /// lontano).
  bool canBeConfirmedBy(String? uid, {bool remote = false}) =>
      uid != null &&
      !isReportedBy(uid) &&
      votableBy(
        uid,
        (d) =>
            d.confirmedBy.contains(uid) ||
            (remote && d.confirmedRemoteBy.contains(uid)),
      ).isNotEmpty;

  bool _has(String text) => type.contains(text);

  IconData get icon => obstacleIconOf(type);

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
