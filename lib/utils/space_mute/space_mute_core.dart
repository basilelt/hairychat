// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

enum SpaceMuteLevel { all, mentions, mute }

SpaceMuteLevel? _levelByName(Object? name) {
  for (final level in SpaceMuteLevel.values) {
    if (level.name == name) return level;
  }
  return null;
}

abstract class SpaceGraph {
  bool isSpace(String roomId);
  bool isJoined(String roomId);
  Iterable<String> childrenOf(String spaceId);
  SpaceMuteLevel? levelOf(String roomId);
}

class SpaceTree {
  final Set<String> spaces;
  final Set<String> rooms;
  const SpaceTree(this.spaces, this.rooms);
}

SpaceTree collectSpaceTree(String rootId, SpaceGraph graph) {
  final spaces = <String>{rootId};
  final rooms = <String>{};
  final queue = [rootId];
  while (queue.isNotEmpty) {
    final spaceId = queue.removeLast();
    for (final childId in graph.childrenOf(spaceId)) {
      if (!graph.isJoined(childId)) continue;
      if (graph.isSpace(childId)) {
        if (spaces.add(childId)) queue.add(childId);
      } else {
        rooms.add(childId);
      }
    }
  }
  return SpaceTree(spaces, rooms);
}

SpaceMuteLevel? aggregateSpaceLevel(Iterable<SpaceMuteLevel> levels) {
  SpaceMuteLevel? result;
  for (final level in levels) {
    if (result == null) {
      result = level;
    } else if (result != level) {
      return null;
    }
  }
  return result ?? SpaceMuteLevel.all;
}

class SpaceMuteEntry {
  final SpaceMuteLevel previous;
  SpaceMuteLevel? applied;

  SpaceMuteEntry(this.previous, [this.applied]);
}

class SpaceMuteRecord {
  SpaceMuteLevel level;
  final Map<String, SpaceMuteEntry> entries;

  SpaceMuteRecord(this.level, [Map<String, SpaceMuteEntry>? entries])
    : entries = entries ?? {};

  Map<String, Object?> toJson() => {
    'level': level.name,
    'rooms': {
      for (final e in entries.entries)
        e.key: {'prev': e.value.previous.name, 'set': e.value.applied?.name},
    },
  };

  static SpaceMuteRecord? fromJson(Object? json) {
    if (json is! Map) return null;
    final level = _levelByName(json['level']);
    if (level == null) return null;
    final record = SpaceMuteRecord(level);
    final rooms = json['rooms'];
    if (rooms is Map) {
      for (final e in rooms.entries) {
        final value = e.value;
        if (value is! Map) continue;
        final prev = _levelByName(value['prev']);
        if (prev == null) continue;
        record.entries[e.key as String] = SpaceMuteEntry(
          prev,
          _levelByName(value['set']),
        );
      }
    }
    return record;
  }
}

class SpaceMuteStore {
  final String? Function() _read;
  final Future<void> Function(String) _write;
  final String userId;

  SpaceMuteStore(this._read, this._write, this.userId);

  Map<String, Object?> _all() {
    final raw = _read();
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map ? decoded.cast<String, Object?>() : {};
    } catch (_) {
      return {};
    }
  }

  Map<String, SpaceMuteRecord> load() {
    final user = _all()[userId];
    if (user is! Map) return {};
    final result = <String, SpaceMuteRecord>{};
    for (final e in user.entries) {
      final record = SpaceMuteRecord.fromJson(e.value);
      if (record != null) result[e.key as String] = record;
    }
    return result;
  }

  bool get hasRecords => load().isNotEmpty;

  Future<void> save(Map<String, SpaceMuteRecord> records) {
    final all = _all();
    if (records.isEmpty) {
      all.remove(userId);
    } else {
      all[userId] = {for (final e in records.entries) e.key: e.value.toJson()};
    }
    return _write(jsonEncode(all));
  }
}

class SpaceMuteResult {
  final int total;
  final List<String> failed;

  const SpaceMuteResult(this.total, this.failed);

  bool get ok => failed.isEmpty;
}

typedef SpaceMuteWriter =
    Future<void> Function(String roomId, SpaceMuteLevel level);
typedef SpaceMuteProgress = void Function(int done, int total);

class SpaceMuteEngine {
  final SpaceGraph graph;
  final SpaceMuteStore store;
  final SpaceMuteWriter write;
  final Duration? Function(Object error) rateLimitDelay;
  final Future<void> Function(Duration) delay;
  final int concurrency;
  final int maxAttempts;

  SpaceMuteEngine({
    required this.graph,
    required this.store,
    required this.write,
    required this.rateLimitDelay,
    this.delay = _defaultDelay,
    this.concurrency = 3,
    this.maxAttempts = 5,
  });

  static Future<void> _defaultDelay(Duration d) => Future.delayed(d);

  Future<void> _lock = Future.value();

  Future<T> _serial<T>(Future<T> Function() task) {
    final result = _lock.then((_) => task());
    _lock = result.then((_) {}, onError: (_) {});
    return result;
  }

  SpaceMuteLevel _current(String roomId) =>
      graph.levelOf(roomId) ?? SpaceMuteLevel.all;

  SpaceMuteLevel? levelOf(String spaceId) {
    final tree = collectSpaceTree(spaceId, graph);
    return aggregateSpaceLevel(tree.rooms.map(_current));
  }

  Future<void> _writeWithRetry(String roomId, SpaceMuteLevel level) async {
    for (var attempt = 1; ; attempt++) {
      try {
        await write(roomId, level);
        return;
      } catch (e) {
        final wait = rateLimitDelay(e);
        if (wait == null || attempt >= maxAttempts) rethrow;
        await delay(wait);
      }
    }
  }

  Future<List<String>> _runPool(
    List<String> ids,
    Future<void> Function(String id) task,
    SpaceMuteProgress? onProgress,
  ) async {
    final failed = <String>[];
    var next = 0;
    var done = 0;
    onProgress?.call(0, ids.length);
    Future<void> worker() async {
      while (next < ids.length) {
        final id = ids[next++];
        try {
          await task(id);
        } catch (_) {
          failed.add(id);
        }
        onProgress?.call(++done, ids.length);
      }
    }

    await Future.wait(
      List.generate(concurrency < 1 ? 1 : concurrency, (_) => worker()),
    );
    return failed;
  }

  bool isMuted(String spaceId) =>
      (store.load()[spaceId]?.level ?? SpaceMuteLevel.all) !=
      SpaceMuteLevel.all;

  Future<SpaceMuteResult> apply(
    String spaceId,
    SpaceMuteLevel level, {
    SpaceMuteProgress? onProgress,
  }) => _serial(() => _apply(spaceId, level, onProgress, onlyNew: false));

  Future<SpaceMuteResult> reconcileNewRooms(String spaceId) =>
      _serial(() async {
        final record = store.load()[spaceId];
        if (record == null || record.level == SpaceMuteLevel.all) {
          return const SpaceMuteResult(0, []);
        }
        return _apply(spaceId, record.level, null, onlyNew: true);
      });

  Future<SpaceMuteResult> _apply(
    String spaceId,
    SpaceMuteLevel level,
    SpaceMuteProgress? onProgress, {
    required bool onlyNew,
  }) async {
    final tree = collectSpaceTree(spaceId, graph);
    final records = store.load();
    final record = records[spaceId];
    if (level == SpaceMuteLevel.all) {
      return _restore(spaceId, tree, records, record, onProgress);
    }
    final target = record ?? SpaceMuteRecord(level);
    target.level = level;
    final rooms = tree.rooms
        .where((r) => !onlyNew || !target.entries.containsKey(r))
        .toList();
    for (final r in rooms) {
      target.entries.putIfAbsent(r, () => SpaceMuteEntry(_current(r)));
    }
    records[spaceId] = target;
    await store.save(records);
    final failed = await _runPool(rooms, (r) async {
      if (_current(r) != level) await _writeWithRetry(r, level);
      target.entries[r]!.applied = level;
    }, onProgress);
    await store.save(records);
    return SpaceMuteResult(rooms.length, failed);
  }

  Future<SpaceMuteResult> _restore(
    String spaceId,
    SpaceTree tree,
    Map<String, SpaceMuteRecord> records,
    SpaceMuteRecord? record,
    SpaceMuteProgress? onProgress,
  ) async {
    if (record == null) {
      final rooms = tree.rooms
          .where((r) => _current(r) != SpaceMuteLevel.all)
          .toList();
      final failed = await _runPool(
        rooms,
        (r) => _writeWithRetry(r, SpaceMuteLevel.all),
        onProgress,
      );
      return SpaceMuteResult(rooms.length, failed);
    }
    final ids = record.entries.keys.toList();
    final failed = await _runPool(ids, (r) async {
      final entry = record.entries[r]!;
      final applied = entry.applied;
      if (applied != null &&
          graph.levelOf(r) != null &&
          _current(r) == applied &&
          entry.previous != applied) {
        await _writeWithRetry(r, entry.previous);
      }
      record.entries.remove(r);
    }, onProgress);
    if (record.entries.isEmpty) {
      records.remove(spaceId);
    } else {
      record.level = SpaceMuteLevel.all;
    }
    await store.save(records);
    return SpaceMuteResult(ids.length, failed);
  }
}
