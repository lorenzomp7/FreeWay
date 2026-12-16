import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

// Copia locale delle segnalazioni, una per cella (voce 110 del Piano).
//
// All'apertura la mappa mostra subito la copia e chiede a Firestore solo le
// segnalazioni cambiate dopo l'ultima ora vista: `lastSeen` è il più alto
// `aggiornatoIl` ricevuto dal server, mai l'orologio del telefono. Una
// segnalazione rimossa (stato `rimossa`) esce dalla copia. La copia di una
// cella non aperta da più di 30 giorni si cancella.

/// Una cella salvata sul dispositivo.
class CellCopy {
  const CellCopy({
    this.docs = const {},
    this.lastSeen,
    required this.lastOpened,
  });

  /// Segnalazioni attive della cella: id -> dati codificati ([encodeDoc]).
  final Map<String, Map<String, Object?>> docs;

  /// Il più alto `aggiornatoIl` ricevuto dal server, con la precisione di
  /// Firestore (il `DateTime` del browser arriva solo ai millisecondi, e con
  /// l'operatore `>` basterebbe a rileggere la stessa segnalazione).
  final Timestamp? lastSeen;

  /// Ultima apertura della cella, per la pulizia dopo 30 giorni.
  final DateTime lastOpened;

  CellCopy opened(DateTime now) =>
      CellCopy(docs: docs, lastSeen: lastSeen, lastOpened: now);

  /// La copia con le segnalazioni [changed] (id e dati letti da Firestore):
  /// quelle `rimossa` si tolgono, le altre si inseriscono o si sostituiscono;
  /// [lastSeen] diventa il più alto `aggiornatoIl`. Le segnalazioni senza
  /// `aggiornatoIl` (scritture ancora in attesa del server) si ignorano.
  static CellCopy applyChanges(
    CellCopy? copy,
    Iterable<(String, Map<String, dynamic>)> changed,
    DateTime now,
  ) {
    final docs = {...?copy?.docs};
    var lastSeen = copy?.lastSeen;
    for (final (id, data) in changed) {
      final updated = data['aggiornatoIl'];
      if (updated is! Timestamp) continue;
      if (data['stato'] == 'rimossa') {
        docs.remove(id);
      } else {
        docs[id] = encodeDoc(data);
      }
      if (lastSeen == null || updated.compareTo(lastSeen) > 0) {
        lastSeen = updated;
      }
    }
    return CellCopy(docs: docs, lastSeen: lastSeen, lastOpened: now);
  }

  Map<String, Object?> toJson() => {
    'o': lastOpened.millisecondsSinceEpoch,
    if (lastSeen != null) 's': lastSeen!.seconds,
    if (lastSeen != null) 'n': lastSeen!.nanoseconds,
    'd': docs,
  };

  /// `null` se [json] non è una copia valida.
  static CellCopy? fromJson(Object? json) {
    if (json is! Map) return null;
    final opened = json['o'];
    final docs = json['d'];
    if (opened is! int || docs is! Map) return null;
    final seconds = json['s'];
    final nanos = json['n'];
    return CellCopy(
      docs: {
        for (final entry in docs.entries)
          if (entry.value is Map)
            '${entry.key}': Map<String, Object?>.from(entry.value as Map),
      },
      lastSeen: seconds is int && nanos is int
          ? Timestamp(seconds, nanos)
          : null,
      lastOpened: DateTime.fromMillisecondsSinceEpoch(opened),
    );
  }
}

/// I dati di una segnalazione in una forma che si salva come JSON: le date
/// di Firestore diventano `{'_s': secondi, '_n': nanosecondi}`.
Map<String, Object?> encodeDoc(Map<String, dynamic> data) => {
  for (final entry in data.entries) entry.key: _encode(entry.value),
};

Object? _encode(Object? value) {
  if (value is Timestamp) return {'_s': value.seconds, '_n': value.nanoseconds};
  if (value is Map) {
    return {for (final e in value.entries) '${e.key}': _encode(e.value)};
  }
  if (value is List) return [for (final v in value) _encode(v)];
  return value;
}

/// L'inverso di [encodeDoc].
Map<String, dynamic> decodeDoc(Map<String, Object?> data) => {
  for (final entry in data.entries) entry.key: _decode(entry.value),
};

Object? _decode(Object? value) {
  if (value is Map) {
    final seconds = value['_s'];
    final nanos = value['_n'];
    if (value.length == 2 && seconds is int && nanos is int) {
      return Timestamp(seconds, nanos);
    }
    return {for (final e in value.entries) '${e.key}': _decode(e.value)};
  }
  if (value is List) return [for (final v in value) _decode(v)];
  return value;
}

/// Dopo quanto tempo senza aprirla una cella si cancella.
const Duration kCellCopyMaxAge = Duration(days: 30);

/// La copia [copy] non è stata aperta da più di [maxAge].
bool isStale(
  CellCopy copy,
  DateTime now, {
  Duration maxAge = kCellCopyMaxAge,
}) => now.difference(copy.lastOpened) > maxAge;

/// Cosa chiedere a Firestore per una cella.
sealed class CellQuery {
  const CellQuery(this.cell);
  final String cell;
}

/// Prima apertura: solo le segnalazioni attive (`cella` + `stato`).
class ActiveQuery extends CellQuery {
  const ActiveQuery(super.cell);
}

/// Aperture successive: tutte le segnalazioni cambiate dopo [lastSeen],
/// rimosse comprese (`cella` + `aggiornatoIl`).
class ChangedSince extends CellQuery {
  const ChangedSince(super.cell, this.lastSeen);
  final Timestamp lastSeen;
}

/// Senza copia (o senza ora vista) si parte dalle attive, altrimenti dalle
/// novità.
CellQuery planQuery(String cell, CellCopy? copy) {
  final seen = copy?.lastSeen;
  return seen == null ? ActiveQuery(cell) : ChangedSince(cell, seen);
}

/// Dove si tengono le copie delle celle.
abstract class ObstacleCellStore {
  Future<CellCopy?> read(String cell);
  Future<void> write(String cell, CellCopy copy);

  /// Cancella le celle non aperte da più di 30 giorni.
  Future<void> purge(DateTime now);

  /// Cancella tutte le copie ("Elimina account e dati").
  Future<void> clear();
}

/// Copia in memoria, per i test.
class MemoryObstacleCellStore implements ObstacleCellStore {
  final Map<String, CellCopy> cells = {};

  @override
  Future<CellCopy?> read(String cell) async => cells[cell];

  @override
  Future<void> write(String cell, CellCopy copy) async => cells[cell] = copy;

  @override
  Future<void> purge(DateTime now) async =>
      cells.removeWhere((_, copy) => isStale(copy, now));

  @override
  Future<void> clear() async => cells.clear();
}

/// Copia su `shared_preferences`: la memoria del telefono o, nel browser,
/// il localStorage. Una chiave `celle.v1.<cella>` per cella e un indice
/// `celle.v1` con l'elenco delle celle salvate.
class PrefsObstacleCellStore implements ObstacleCellStore {
  PrefsObstacleCellStore();

  static const String indexKey = 'celle.v1';
  static String keyOf(String cell) => '$indexKey.$cell';

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  Future<List<String>> _index(SharedPreferences prefs) async =>
      prefs.getStringList(indexKey) ?? const [];

  @override
  Future<CellCopy?> read(String cell) async {
    try {
      final text = (await _prefs).getString(keyOf(cell));
      return text == null ? null : CellCopy.fromJson(jsonDecode(text));
    } catch (_) {
      // Dati rovinati: come se non ci fossero.
      return null;
    }
  }

  /// Salva la copia. Se la memoria è piena (quota del browser), si
  /// cancellano le celle aperte meno di recente e si riprova una volta.
  @override
  Future<void> write(String cell, CellCopy copy) async {
    final prefs = await _prefs;
    final text = jsonEncode(copy.toJson());
    if (await _save(prefs, cell, text)) return;
    await _evict(prefs, keep: cell);
    await _save(prefs, cell, text);
  }

  Future<bool> _save(SharedPreferences prefs, String cell, String text) async {
    try {
      if (!await prefs.setString(keyOf(cell), text)) return false;
      final index = await _index(prefs);
      if (!index.contains(cell)) {
        await prefs.setStringList(indexKey, [...index, cell]);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Le celle da cancellare per far posto: un quarto di quelle salvate,
  /// almeno una, le aperte meno di recente; mai [keep].
  @visibleForTesting
  static List<String> cellsToEvict(
    Map<String, DateTime> lastOpened, {
    required String keep,
  }) {
    final others = [
      for (final entry in lastOpened.entries)
        if (entry.key != keep) entry,
    ]..sort((a, b) => a.value.compareTo(b.value));
    final count = others.isEmpty ? 0 : (others.length / 4).ceil();
    return [for (final entry in others.take(count)) entry.key];
  }

  Future<void> _evict(SharedPreferences prefs, {required String keep}) async {
    final opened = <String, DateTime>{};
    for (final cell in await _index(prefs)) {
      final copy = await read(cell);
      opened[cell] =
          copy?.lastOpened ?? DateTime.fromMillisecondsSinceEpoch(0);
    }
    for (final cell in cellsToEvict(opened, keep: keep)) {
      await _remove(prefs, cell);
    }
  }

  Future<void> _remove(SharedPreferences prefs, String cell) async {
    await prefs.remove(keyOf(cell));
    final index = await _index(prefs);
    await prefs.setStringList(indexKey, [
      for (final c in index)
        if (c != cell) c,
    ]);
  }

  @override
  Future<void> purge(DateTime now) async {
    final prefs = await _prefs;
    for (final cell in await _index(prefs)) {
      final copy = await read(cell);
      if (copy == null || isStale(copy, now)) await _remove(prefs, cell);
    }
  }

  @override
  Future<void> clear() async {
    final prefs = await _prefs;
    for (final cell in await _index(prefs)) {
      await prefs.remove(keyOf(cell));
    }
    await prefs.remove(indexKey);
  }
}
