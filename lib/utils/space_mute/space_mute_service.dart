// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/space_mute/space_mute_core.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

class SpaceMuteService implements SpaceGraph {
  static final _instances = Expando<SpaceMuteService>();

  static SpaceMuteService of(Client client) =>
      _instances[client] ??= SpaceMuteService._(client).._attach();

  static void detach(Client client) {
    _instances[client]?._dispose();
    _instances[client] = null;
  }

  final Client client;
  late final SpaceMuteStore store;
  late final SpaceMuteEngine engine;
  final ValueNotifier<int> revision = ValueNotifier(0);

  Map<String, SpaceMuteLevel>? _levels;
  final Map<String, SpaceMuteLevel?> _spaceLevels = {};
  final Map<String, Set<String>> _watchedChildren = {};
  StreamSubscription? _sub;
  final Set<String> _reconciling = {};

  SpaceMuteService._(this.client) {
    store = SpaceMuteStore(
      () => AppSettings.spaceMuteRecords.value,
      AppSettings.spaceMuteRecords.setItem,
      client.userID ?? '',
    );
    engine = SpaceMuteEngine(
      graph: this,
      store: store,
      write: _writeLevel,
      rateLimitDelay: _rateLimitDelay,
    );
  }

  void _attach() {
    _sub = client.onSync.stream.listen(_onSync);
  }

  void _dispose() {
    _sub?.cancel();
    _sub = null;
  }

  static Duration? _rateLimitDelay(Object error) {
    if (error is! MatrixException ||
        error.error != MatrixError.M_LIMIT_EXCEEDED) {
      return null;
    }
    final ms = error.retryAfterMs ?? 2000;
    return Duration(milliseconds: ms.clamp(100, 60000));
  }

  @override
  bool isSpace(String roomId) =>
      client.getRoomById(RoomId(roomId))?.isSpace ?? false;

  @override
  bool isJoined(String roomId) =>
      client.getRoomById(RoomId(roomId))?.membership == Membership.join;

  @override
  Iterable<String> childrenOf(String spaceId) {
    final room = client.getRoomById(RoomId(spaceId));
    if (room == null || !room.isSpace) return const [];
    final ids = room.spaceChildren
        .map((c) => c.roomId)
        .whereType<String>()
        .toList();
    _watchedChildren[spaceId] = ids.toSet();
    return ids;
  }

  @override
  SpaceMuteLevel? levelOf(String roomId) {
    if (!isJoined(roomId)) return null;
    return (_levels ??= _parseLevels())[roomId] ?? SpaceMuteLevel.all;
  }

  Map<String, SpaceMuteLevel> _parseLevels() {
    final result = <String, SpaceMuteLevel>{};
    final rules = client.globalPushRules;
    if (rules == null) return result;
    bool silent(PushRule rule) =>
        rule.actions.every((a) => a == 'dont_notify' || a == 'coalesce');
    for (final rule in rules.room ?? const <PushRule>[]) {
      if (silent(rule)) result[rule.ruleId] = SpaceMuteLevel.mentions;
    }
    for (final rule in rules.override ?? const <PushRule>[]) {
      if (silent(rule)) result[rule.ruleId] = SpaceMuteLevel.mute;
    }
    return result;
  }

  SpaceMuteLevel? spaceLevel(String spaceId) {
    if (_spaceLevels.containsKey(spaceId)) return _spaceLevels[spaceId];
    return _spaceLevels[spaceId] = engine.levelOf(spaceId);
  }

  bool isSpaceSilenced(String spaceId) {
    final level = spaceLevel(spaceId);
    return level == SpaceMuteLevel.mute || level == SpaceMuteLevel.mentions;
  }

  Future<void> _writeLevel(String roomId, SpaceMuteLevel level) async {
    Future<void> ignoreMissing(Future<void> Function() request) async {
      try {
        await request();
      } on MatrixException catch (e) {
        if (e.error != MatrixError.M_NOT_FOUND) rethrow;
      }
    }

    switch (level) {
      case SpaceMuteLevel.mute:
        await client.setPushRule(
          PushRuleKind.override,
          roomId,
          [],
          conditions: [
            PushCondition(
              kind: PushRuleConditions.eventMatch.name,
              key: 'room_id',
              pattern: roomId,
            ),
          ],
        );
        await ignoreMissing(
          () => client.deletePushRule(PushRuleKind.room, roomId),
        );
      case SpaceMuteLevel.mentions:
        await client.setPushRule(PushRuleKind.room, roomId, []);
        await ignoreMissing(
          () => client.deletePushRule(PushRuleKind.override, roomId),
        );
      case SpaceMuteLevel.all:
        await ignoreMissing(
          () => client.deletePushRule(PushRuleKind.override, roomId),
        );
        await ignoreMissing(
          () => client.deletePushRule(PushRuleKind.room, roomId),
        );
    }
  }

  void _invalidate({bool levels = false}) {
    if (levels) _levels = null;
    _spaceLevels.clear();
    revision.value++;
  }

  void _onSync(SyncUpdate update) {
    var changed = false;
    var levelsChanged = false;
    if (update.accountData?.any((e) => e.type == 'm.push_rules') ?? false) {
      levelsChanged = true;
      changed = true;
    }
    final join = update.rooms?.join;
    final leave = update.rooms?.leave;
    final touchedSpaces = <String>{};
    if (_watchedChildren.isNotEmpty) {
      final userId = client.userID;
      for (final entry in _watchedChildren.entries) {
        final spaceUpdate = join?[entry.key];
        if (spaceUpdate != null &&
            [
              ...?spaceUpdate.state,
              ...?spaceUpdate.timeline?.events,
            ].any((e) => e.type == EventTypes.SpaceChild)) {
          touchedSpaces.add(entry.key);
        }
        if (leave != null && leave.containsKey(entry.key)) changed = true;
        for (final childId in entry.value) {
          if (leave != null && leave.containsKey(childId)) changed = true;
          final childUpdate = join?[childId];
          if (childUpdate != null &&
              [...?childUpdate.state, ...?childUpdate.timeline?.events].any(
                (e) => e.type == EventTypes.RoomMember && e.stateKey == userId,
              )) {
            touchedSpaces.add(entry.key);
          }
        }
      }
    }
    if (touchedSpaces.isNotEmpty) changed = true;
    if (changed) _invalidate(levels: levelsChanged);
    if (touchedSpaces.isEmpty || !store.hasRecords) return;
    final records = store.load();
    for (final root in records.keys) {
      if (records[root]!.level == SpaceMuteLevel.all) continue;
      final tree = collectSpaceTree(root, this);
      if (tree.spaces.any(touchedSpaces.contains)) _reconcile(root);
    }
  }

  Future<void> _reconcile(String spaceId) async {
    if (!_reconciling.add(spaceId)) return;
    try {
      await engine.reconcileNewRooms(spaceId);
    } catch (e, s) {
      Logs().w('Unable to auto-apply space notification level', e, s);
    } finally {
      _reconciling.remove(spaceId);
    }
  }

  Future<SpaceMuteResult> apply(
    String spaceId,
    SpaceMuteLevel level, {
    SpaceMuteProgress? onProgress,
  }) async {
    final result = await engine.apply(spaceId, level, onProgress: onProgress);
    await _waitForSync(spaceId, level);
    return result;
  }

  Future<void> _waitForSync(String spaceId, SpaceMuteLevel expected) async {
    if (spaceLevel(spaceId) == expected) return;
    final done = Completer<void>();
    void check() {
      if (!done.isCompleted && spaceLevel(spaceId) == expected) done.complete();
    }

    revision.addListener(check);
    try {
      await done.future.timeout(const Duration(seconds: 8));
    } on TimeoutException {
      return;
    } finally {
      revision.removeListener(check);
    }
  }
}
