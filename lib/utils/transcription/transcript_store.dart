// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:sqflite_common/sqlite_api.dart';

@immutable
class Transcript {
  const Transcript({
    required this.text,
    required this.language,
    required this.model,
    required this.createdAt,
  });

  final String text;
  final String language;
  final String model;
  final DateTime createdAt;
}

abstract class TranscriptStore {
  Future<Transcript?> get(String key);
  Future<void> put(String key, Transcript transcript);
  Future<void> delete(String key);
  Future<void> deleteWithPrefix(String prefix);
  Future<void> deleteOlderThan(DateTime cutoff);
  Future<void> close();
}

class MemoryTranscriptStore implements TranscriptStore {
  final Map<String, Transcript> _items = {};

  @override
  Future<Transcript?> get(String key) async => _items[key];

  @override
  Future<void> put(String key, Transcript transcript) async =>
      _items[key] = transcript;

  @override
  Future<void> delete(String key) async => _items.remove(key);

  @override
  Future<void> deleteWithPrefix(String prefix) async =>
      _items.removeWhere((k, _) => k.startsWith(prefix));

  @override
  Future<void> deleteOlderThan(DateTime cutoff) async =>
      _items.removeWhere((_, v) => v.createdAt.isBefore(cutoff));

  @override
  Future<void> close() async {}
}

/// Stores transcripts in a local SQLite file. Pass a database opened with the
/// same SQLCipher key as the Matrix database so they are encrypted at rest.
class SqliteTranscriptStore implements TranscriptStore {
  SqliteTranscriptStore(this._db);

  final Database _db;

  static const _table = 'transcripts';

  static Future<void> onCreate(Database db, int version) => db.execute(
    'CREATE TABLE $_table ('
    'key TEXT PRIMARY KEY NOT NULL, '
    'text TEXT NOT NULL, '
    'language TEXT NOT NULL, '
    'model TEXT NOT NULL, '
    'created_at INTEGER NOT NULL)',
  );

  @override
  Future<Transcript?> get(String key) async {
    final rows = await _db.query(_table, where: 'key = ?', whereArgs: [key]);
    if (rows.isEmpty) return null;
    final r = rows.single;
    return Transcript(
      text: r['text'] as String,
      language: r['language'] as String,
      model: r['model'] as String,
      createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
    );
  }

  @override
  Future<void> put(String key, Transcript t) => _db.insert(_table, {
    'key': key,
    'text': t.text,
    'language': t.language,
    'model': t.model,
    'created_at': t.createdAt.millisecondsSinceEpoch,
  }, conflictAlgorithm: ConflictAlgorithm.replace);

  @override
  Future<void> delete(String key) =>
      _db.delete(_table, where: 'key = ?', whereArgs: [key]);

  @override
  Future<void> deleteWithPrefix(String prefix) => _db.delete(
    _table,
    where: 'substr(key, 1, ?) = ?',
    whereArgs: [prefix.length, prefix],
  );

  @override
  Future<void> deleteOlderThan(DateTime cutoff) => _db.delete(
    _table,
    where: 'created_at < ?',
    whereArgs: [cutoff.millisecondsSinceEpoch],
  );

  @override
  Future<void> close() => _db.close();
}
