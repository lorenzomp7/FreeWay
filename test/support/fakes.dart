// ignore_for_file: subtype_of_sealed_class
// (I finti di Firestore implementano classi sealed: voluto, solo nei test.)
// Finti di Firestore e di PhotoApi per i test dei servizi: niente rete, niente
// Firebase. Scrivono in un registro comune (`log`), così i test controllano
// anche l'ordine delle operazioni.
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/services/photo_api.dart';

/// Firestore finto. [docs] ha i dati letti con `get()` (`'collezione/id'` →
/// campi). Le scritture di un batch finiscono nel [log] come `set|update|
/// delete collezione/id` e poi `commit`; [onCommit] permette di far durare o
/// fallire il `commit`.
class FakeFirestore extends Fake implements FirebaseFirestore {
  FakeFirestore(this.log, {this.docs = const {}, this.onCommit});

  final List<String> log;
  final Map<String, Map<String, dynamic>> docs;
  Future<void> Function()? onCommit;

  /// Dati scritti, per `set|update|delete collezione/id`.
  final Map<String, Object?> written = {};

  int _created = 0;

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) =>
      _FakeCollection(this, path);

  @override
  WriteBatch batch() => _FakeBatch(this);
}

class _FakeCollection extends Fake
    implements CollectionReference<Map<String, dynamic>> {
  _FakeCollection(this._firestore, this._path);

  final FakeFirestore _firestore;
  final String _path;

  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) =>
      _FakeDoc(_firestore, _path, path ?? 'nuova${++_firestore._created}');

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async =>
      _EmptySnapshot();

  // where(...) e simili: si resta sulla stessa raccolta, senza documenti.
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      invocation.memberName == #where ? this : super.noSuchMethod(invocation);
}

class _EmptySnapshot extends Fake
    implements QuerySnapshot<Map<String, dynamic>> {
  @override
  List<QueryDocumentSnapshot<Map<String, dynamic>>> get docs => const [];
}

class _FakeDoc extends Fake implements DocumentReference<Map<String, dynamic>> {
  _FakeDoc(this._firestore, String collection, this.id)
    : path = '$collection/$id';

  final FakeFirestore _firestore;

  @override
  final String id;

  @override
  final String path;

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([
    GetOptions? options,
  ]) async => _FakeSnapshot(id, _firestore.docs[path]);
}

class _FakeSnapshot extends Fake
    implements DocumentSnapshot<Map<String, dynamic>> {
  _FakeSnapshot(this.id, this._data);

  @override
  final String id;

  final Map<String, dynamic>? _data;

  @override
  bool get exists => _data != null;

  @override
  Map<String, dynamic>? data() => _data;
}

class _FakeBatch extends Fake implements WriteBatch {
  _FakeBatch(this._firestore);

  final FakeFirestore _firestore;

  @override
  Future<void> commit() async {
    _firestore.log.add('commit');
    await _firestore.onCommit?.call();
  }

  // delete, update e set: il primo argomento è il documento.
  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName;
    if (name != #delete && name != #update && name != #set) {
      return super.noSuchMethod(invocation);
    }
    final args = invocation.positionalArguments;
    final op = name == #delete
        ? 'delete'
        : name == #update
        ? 'update'
        : 'set';
    final path = (args.first as _FakeDoc).path;
    _firestore.log.add('$op $path');
    _firestore.written['$op $path'] = args.length > 1 ? args[1] : null;
    return null;
  }
}

/// PhotoApi finta: [onUpload] e [deleteResult]/[deleteError] decidono le
/// risposte; ogni chiamata va nel [log] come `upload id`, `download id` o
/// `delete id`.
class FakePhotoApi extends Fake implements PhotoApi {
  FakePhotoApi(
    this.log, {
    this.onUpload,
    this.downloadResult,
    this.deleteResult = true,
    this.deleteError,
    this.deleteErrorIds,
  });

  final List<String> log;
  Future<String?> Function(String id, Uint8List bytes)? onUpload;
  Uint8List? downloadResult;
  bool deleteResult;
  Object? deleteError;

  /// Con [deleteError]: solo per questi id (tutti se `null`).
  Set<String>? deleteErrorIds;

  @override
  Future<String?> upload(String id, Uint8List bytes) async {
    log.add('upload $id');
    return onUpload == null ? null : onUpload!(id, bytes);
  }

  @override
  Future<Uint8List?> download(String id) async {
    log.add('download $id');
    return downloadResult;
  }

  @override
  Future<bool> delete(String id) async {
    log.add('delete $id');
    final error = deleteError;
    if (error != null && (deleteErrorIds?.contains(id) ?? true)) throw error;
    return deleteResult;
  }
}
