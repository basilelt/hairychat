// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/space_mute/space_mute_core.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeGraph implements SpaceGraph {
  final Map<String, List<String>> children = {};
  final Set<String> spaces = {};
  final Set<String> joined = {};
  final Map<String, SpaceMuteLevel> levels = {};

  void space(String id, List<String> kids) {
    spaces.add(id);
    joined.add(id);
    children[id] = kids;
  }

  void room(String id, [SpaceMuteLevel? level]) {
    joined.add(id);
    if (level != null) levels[id] = level;
  }

  @override
  Iterable<String> childrenOf(String spaceId) => children[spaceId] ?? const [];

  @override
  bool isJoined(String roomId) => joined.contains(roomId);

  @override
  bool isSpace(String roomId) => spaces.contains(roomId);

  @override
  SpaceMuteLevel? levelOf(String roomId) =>
      joined.contains(roomId) ? levels[roomId] ?? SpaceMuteLevel.all : null;
}

class Harness {
  final graph = FakeGraph();
  String? stored;
  final writes = <String>[];
  final waits = <Duration>[];
  final failing = <String, int>{};
  Object Function()? errorFactory;
  late final SpaceMuteEngine engine;

  Harness({int concurrency = 3}) {
    engine = SpaceMuteEngine(
      graph: graph,
      store: SpaceMuteStore(
        () => stored,
        (v) async => stored = v,
        '@u:example.org',
      ),
      write: (room, level) async {
        final left = failing[room] ?? 0;
        if (left > 0) {
          failing[room] = left - 1;
          throw errorFactory!();
        }
        writes.add('$room=${level.name}');
        if (level == SpaceMuteLevel.all) {
          graph.levels.remove(room);
        } else {
          graph.levels[room] = level;
        }
      },
      rateLimitDelay: (e) => e is _RateLimited ? e.after : null,
      delay: (d) async => waits.add(d),
      concurrency: concurrency,
    );
  }
}

class _RateLimited implements Exception {
  final Duration after;
  _RateLimited(this.after);
}

Harness nested() {
  final h = Harness();
  h.graph
    ..space('!root:example.org', [
      '!a:example.org',
      '!b:example.org',
      '!sub:example.org',
      '!notjoined:example.org',
      '!dm:example.org',
    ])
    ..space('!sub:example.org', ['!c:example.org', '!root:example.org'])
    ..room('!a:example.org')
    ..room('!b:example.org', SpaceMuteLevel.mentions)
    ..room('!c:example.org')
    ..room('!dm:example.org')
    ..room('!other:example.org');
  return h;
}

void main() {
  group('collectSpaceTree', () {
    test('recurses into joined subspaces and survives cycles', () {
      final tree = collectSpaceTree('!root:example.org', nested().graph);
      expect(tree.rooms, {
        '!a:example.org',
        '!b:example.org',
        '!c:example.org',
        '!dm:example.org',
      });
      expect(tree.spaces, {'!root:example.org', '!sub:example.org'});
    });

    test('does not include rooms outside the space', () {
      final tree = collectSpaceTree('!root:example.org', nested().graph);
      expect(tree.rooms, isNot(contains('!other:example.org')));
    });

    test('skips subspaces the user has not joined', () {
      final h = nested();
      h.graph.joined.remove('!sub:example.org');
      final tree = collectSpaceTree('!root:example.org', h.graph);
      expect(tree.rooms, isNot(contains('!c:example.org')));
    });
  });

  group('aggregateSpaceLevel', () {
    test('uniform levels', () {
      expect(
        aggregateSpaceLevel([SpaceMuteLevel.mute, SpaceMuteLevel.mute]),
        SpaceMuteLevel.mute,
      );
      expect(
        aggregateSpaceLevel([SpaceMuteLevel.mentions]),
        SpaceMuteLevel.mentions,
      );
    });
    test('mixed levels are custom', () {
      expect(
        aggregateSpaceLevel([SpaceMuteLevel.all, SpaceMuteLevel.mute]),
        isNull,
      );
    });
    test('empty space counts as all', () {
      expect(aggregateSpaceLevel([]), SpaceMuteLevel.all);
    });
  });

  group('SpaceMuteStore', () {
    test('round trips per user and drops garbage', () async {
      String? raw;
      final a = SpaceMuteStore(
        () => raw,
        (v) async => raw = v,
        '@a:example.org',
      );
      final b = SpaceMuteStore(
        () => raw,
        (v) async => raw = v,
        '@b:example.org',
      );
      await a.save({
        '!s:example.org': SpaceMuteRecord(SpaceMuteLevel.mute, {
          '!r:example.org': SpaceMuteEntry(
            SpaceMuteLevel.mentions,
            SpaceMuteLevel.mute,
          ),
        }),
      });
      expect(b.load(), isEmpty);
      final loaded = a.load()['!s:example.org']!;
      expect(loaded.level, SpaceMuteLevel.mute);
      expect(
        loaded.entries['!r:example.org']!.previous,
        SpaceMuteLevel.mentions,
      );
      raw = '{not json';
      expect(a.load(), isEmpty);
      await a.save({});
      expect(a.hasRecords, isFalse);
    });
  });

  group('SpaceMuteEngine', () {
    test('mute writes every room in the tree, never the others', () async {
      final h = nested();
      final progress = <String>[];
      final result = await h.engine.apply(
        '!root:example.org',
        SpaceMuteLevel.mute,
        onProgress: (d, t) => progress.add('$d/$t'),
      );
      expect(result.ok, isTrue);
      expect(result.total, 4);
      expect(h.graph.levels, {
        '!a:example.org': SpaceMuteLevel.mute,
        '!b:example.org': SpaceMuteLevel.mute,
        '!c:example.org': SpaceMuteLevel.mute,
        '!dm:example.org': SpaceMuteLevel.mute,
      });
      expect(progress.first, '0/4');
      expect(progress.last, '4/4');
      expect(h.engine.levelOf('!root:example.org'), SpaceMuteLevel.mute);
      expect(h.engine.isMuted('!root:example.org'), isTrue);
    });

    test('unmute restores previous per-room levels', () async {
      final h = nested();
      await h.engine.apply('!root:example.org', SpaceMuteLevel.mute);
      await h.engine.apply('!root:example.org', SpaceMuteLevel.all);
      expect(h.graph.levels, {'!b:example.org': SpaceMuteLevel.mentions});
      expect(h.engine.isMuted('!root:example.org'), isFalse);
      expect(h.stored, isNot(contains('!b:example.org')));
    });

    test('switching level keeps the original previous levels', () async {
      final h = nested();
      await h.engine.apply('!root:example.org', SpaceMuteLevel.mentions);
      await h.engine.apply('!root:example.org', SpaceMuteLevel.mute);
      await h.engine.apply('!root:example.org', SpaceMuteLevel.all);
      expect(h.graph.levels, {'!b:example.org': SpaceMuteLevel.mentions});
    });

    test(
      'a room the user changed after muting is left alone on unmute',
      () async {
        final h = nested();
        await h.engine.apply('!root:example.org', SpaceMuteLevel.mute);
        h.graph.levels['!a:example.org'] = SpaceMuteLevel.mentions;
        h.graph.levels.remove('!c:example.org');
        await h.engine.apply('!root:example.org', SpaceMuteLevel.all);
        expect(h.graph.levels['!a:example.org'], SpaceMuteLevel.mentions);
        expect(h.graph.levels['!c:example.org'], isNull);
        expect(h.graph.levels['!b:example.org'], SpaceMuteLevel.mentions);
      },
    );

    test('rooms already muted before stay muted after unmute', () async {
      final h = nested();
      h.graph.levels['!a:example.org'] = SpaceMuteLevel.mute;
      await h.engine.apply('!root:example.org', SpaceMuteLevel.mute);
      await h.engine.apply('!root:example.org', SpaceMuteLevel.all);
      expect(h.graph.levels['!a:example.org'], SpaceMuteLevel.mute);
    });

    test('choosing all without a record resets everything to all', () async {
      final h = nested();
      await h.engine.apply('!root:example.org', SpaceMuteLevel.all);
      expect(h.graph.levels, isEmpty);
    });

    test('partial failure is reported and retry finishes the job', () async {
      final h = nested();
      h.errorFactory = () => Exception('boom');
      h.failing['!c:example.org'] = 1;
      final first = await h.engine.apply(
        '!root:example.org',
        SpaceMuteLevel.mute,
      );
      expect(first.failed, ['!c:example.org']);
      expect(h.graph.levels['!c:example.org'], isNull);
      final second = await h.engine.apply(
        '!root:example.org',
        SpaceMuteLevel.mute,
      );
      expect(second.ok, isTrue);
      expect(h.engine.levelOf('!root:example.org'), SpaceMuteLevel.mute);
      await h.engine.apply('!root:example.org', SpaceMuteLevel.all);
      expect(h.graph.levels, {'!b:example.org': SpaceMuteLevel.mentions});
    });

    test('failed restore keeps the entry and retry completes it', () async {
      final h = nested();
      await h.engine.apply('!root:example.org', SpaceMuteLevel.mute);
      h.errorFactory = () => Exception('boom');
      h.failing['!b:example.org'] = 1;
      final first = await h.engine.apply(
        '!root:example.org',
        SpaceMuteLevel.all,
      );
      expect(first.failed, ['!b:example.org']);
      expect(h.stored, contains('!b:example.org'));
      final second = await h.engine.apply(
        '!root:example.org',
        SpaceMuteLevel.all,
      );
      expect(second.ok, isTrue);
      expect(h.graph.levels, {'!b:example.org': SpaceMuteLevel.mentions});
      expect(h.engine.store.hasRecords, isFalse);
    });

    test('429 waits retry_after and retries the same request', () async {
      final h = nested();
      h.errorFactory = () => _RateLimited(const Duration(seconds: 7));
      h.failing['!a:example.org'] = 2;
      final result = await h.engine.apply(
        '!root:example.org',
        SpaceMuteLevel.mute,
      );
      expect(result.ok, isTrue);
      expect(h.waits, [const Duration(seconds: 7), const Duration(seconds: 7)]);
    });

    test('429 gives up after max attempts', () async {
      final h = nested();
      h.errorFactory = () => _RateLimited(const Duration(seconds: 1));
      h.failing['!a:example.org'] = 100;
      final result = await h.engine.apply(
        '!root:example.org',
        SpaceMuteLevel.mute,
      );
      expect(result.failed, ['!a:example.org']);
      expect(h.waits.length, 4);
    });

    test('concurrency stays within the limit', () async {
      var running = 0;
      var peak = 0;
      final graph = FakeGraph()
        ..space('!s:example.org', [
          for (var i = 0; i < 12; i++) '!r$i:example.org',
        ]);
      for (var i = 0; i < 12; i++) {
        graph.room('!r$i:example.org');
      }
      final engine = SpaceMuteEngine(
        graph: graph,
        store: SpaceMuteStore(() => null, (_) async {}, '@u:example.org'),
        write: (room, level) async {
          running++;
          if (running > peak) peak = running;
          await Future<void>.delayed(const Duration(milliseconds: 5));
          running--;
        },
        rateLimitDelay: (_) => null,
        concurrency: 3,
      );
      await engine.apply('!s:example.org', SpaceMuteLevel.mute);
      expect(peak, 3);
    });

    test('auto-mute applies the level to newly joined rooms only', () async {
      final h = nested();
      await h.engine.apply('!root:example.org', SpaceMuteLevel.mute);
      h.writes.clear();
      h.graph.levels['!a:example.org'] = SpaceMuteLevel.all;
      h.graph.room('!new:example.org');
      h.graph.children['!sub:example.org']!.add('!new:example.org');
      final result = await h.engine.reconcileNewRooms('!root:example.org');
      expect(result.total, 1);
      expect(h.writes, ['!new:example.org=mute']);
      expect(
        h.graph.levels['!a:example.org'],
        SpaceMuteLevel.all,
        reason: 'a room the user unmuted must not be re-muted',
      );
      await h.engine.apply('!root:example.org', SpaceMuteLevel.all);
      expect(h.graph.levels['!new:example.org'], isNull);
    });

    test('auto-mute does nothing for spaces that are not muted', () async {
      final h = nested();
      final result = await h.engine.reconcileNewRooms('!root:example.org');
      expect(result.total, 0);
      expect(h.writes, isEmpty);
    });

    test('an existing level is not rewritten', () async {
      final h = nested();
      await h.engine.apply('!root:example.org', SpaceMuteLevel.mentions);
      expect(h.writes.where((w) => w.startsWith('!b:')), isEmpty);
    });
  });
}
