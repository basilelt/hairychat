// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math';

import 'package:fluffychat/utils/transcription/transcript_store.dart';
import 'package:fluffychat/utils/transcription/transcription_service.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

extension TranscriptSyncRoom on Room {
  bool get isTranscriptSyncRoom =>
      getState(EventTypes.RoomCreate)?.content.tryGet<String>('type') ==
      TranscriptSync.roomType;
}

class _Claim {
  _Claim(this.deviceId, this.expiresAt, this.target);
  final String deviceId;
  final DateTime expiresAt;
  final TranscriptionTarget target;
}

/// The account's headless HairyChat server device, from account data.
class HairyServer {
  const HairyServer({
    required this.deviceId,
    required this.transcribe,
    required this.translate,
    required this.languages,
    this.aliveAt,
  });

  static const aliveWindow = Duration(minutes: 3);

  final String deviceId;
  final bool transcribe;
  final bool translate;
  final List<String> languages;
  final DateTime? aliveAt;

  bool get online =>
      aliveAt != null && DateTime.now().difference(aliveAt!) < aliveWindow;
}

class ServerTranslation {
  const ServerTranslation({
    required this.target,
    this.source,
    this.text,
    this.html,
    this.error,
  });

  final String target;
  final String? source;
  final String? text;
  final String? html;
  final String? error;
}

class ServerTranslationException implements Exception {
  const ServerTranslationException(this.code);
  final String code;
}

/// Syncs transcripts of one account between its devices through a private,
/// end-to-end encrypted room that only the user is in. The room id is kept
/// in account data so every device finds the same room.
class TranscriptSync extends ChangeNotifier {
  TranscriptSync({
    required this.client,
    required this.service,
    required this.prefs,
    this.retention = const Duration(days: 90),
  });

  final Client client;
  final TranscriptionService service;
  final SharedPreferences prefs;
  final Duration retention;

  static const roomType = 'chat.hairy.transcripts';
  static const pointerType = 'chat.hairy.transcripts_room';
  static const transcriptType = 'chat.hairy.transcript';
  static const claimType = 'chat.hairy.transcript.claim';
  static const requestType = 'chat.hairy.transcript.request';
  static const serverType = 'chat.hairy.server';
  static const translationRequestType = 'chat.hairy.translation.request';
  static const translationType = 'chat.hairy.translation';
  static const _claimWait = Duration(seconds: 30);
  static const _translationTimeout = Duration(seconds: 60);
  static const _echoTimeout = Duration(seconds: 10);
  static const _minClaim = Duration(minutes: 2);

  Room? _room;
  StreamSubscription<Event>? _sub;
  StreamSubscription<SyncUpdate>? _pointerSub;
  Timer? _expiryTimer;
  Timer? _aliveTimer;
  bool _stopped = false;
  final Map<String, List<_Claim>> _claims = {};
  final Map<String, Completer<void>> _echoes = {};
  final Map<String, Timer> _pending = {};
  final Map<String, RemoteTranscriptionFailure> _failures = {};
  final Map<String, ServerTranslation> _translations = {};
  final Map<String, Completer<ServerTranslation>> _translationWaits = {};
  final _random = Random.secure();

  String get _prefix => '${client.userID}|';
  String get _backfillKey => backfillKeyFor(client.userID);

  static String backfillKeyFor(String? userId) =>
      'chat.hairy.transcript_sync_backfill.$userId';

  String _keyFor(String eventId) => '$_prefix$eventId';

  String? _eventIdOf(String key) =>
      key.startsWith(_prefix) ? key.substring(_prefix.length) : null;

  Future<void> start() async {
    try {
      final room = await _ensureRoom();
      if (room == null || _stopped) return;
      await _use(room);
      _pointerSub = client.onSync.stream.listen((sync) {
        final types = {for (final e in sync.accountData ?? []) e.type};
        if (types.contains(pointerType)) _followPointer();
        if (types.contains(serverType)) _serverChanged();
      });
      _serverChanged();
    } catch (e, s) {
      Logs().w('Transcript sync unavailable', e, s);
    }
  }

  Future<void> _use(Room room) async {
    await _sub?.cancel();
    _room = room;
    _sub = client.onTimelineEvent.stream
        .where((e) => e.roomId == room.id)
        .listen((e) => _ingest(e, live: true));
    await _backfill(room);
  }

  /// Two devices creating the room at once both write the pointer: the last
  /// write wins and every device moves to that room.
  Future<void> _followPointer() async {
    final roomId = client.accountData[pointerType]?.content.tryGet<String>(
      'room_id',
    );
    if (_stopped || roomId == null || roomId == _room?.id) return;
    try {
      var room = client.getRoomById(RoomId(roomId));
      if (room?.membership == Membership.invite) await room!.join();
      room = client.getRoomById(RoomId(roomId));
      if (room == null || room.membership != Membership.join) return;
      await prefs.remove(_backfillKey);
      await _use(room);
    } catch (e, s) {
      Logs().w('Unable to switch transcript sync room', e, s);
    }
  }

  Future<void> stop() async {
    _stopped = true;
    await _sub?.cancel();
    await _pointerSub?.cancel();
    _expiryTimer?.cancel();
    for (final echo in _echoes.values) {
      if (!echo.isCompleted) echo.complete();
    }
    _aliveTimer?.cancel();
    for (final timer in _pending.values) {
      timer.cancel();
    }
    _pending.clear();
    _failures.clear();
    for (final wait in _translationWaits.values) {
      if (!wait.isCompleted) {
        wait.completeError(const ServerTranslationException('unavailable'));
      }
    }
    _translationWaits.clear();
    _claims.clear();
    notifyListeners();
  }

  @override
  void dispose() {
    unawaited(stop());
    super.dispose();
  }

  Future<Room?> _ensureRoom() async {
    await client.roomsLoading;
    if (client.prevBatch == null) await client.onSync.stream.first;
    final roomId = client.accountData[pointerType]?.content.tryGet<String>(
      'room_id',
    );
    if (roomId != null) {
      final room = client.getRoomById(RoomId(roomId));
      if (room?.membership == Membership.join) return room;
      if (room?.membership == Membership.invite) {
        await room!.join();
        return client.getRoomById(RoomId(roomId));
      }
    }
    final newId = await client.createRoom(
      preset: CreateRoomPreset.privateChat,
      name: 'HairyChat transcripts',
      topic:
          'Voice message transcripts shared between your HairyChat devices, '
          'end-to-end encrypted. Turn sync off in the transcription settings '
          'instead of leaving: HairyChat creates a new room otherwise.',
      creationContent: {'type': roomType},
      initialState: [
        StateEvent(
          type: EventTypes.Encryption,
          stateKey: '',
          content: {'algorithm': AlgorithmTypes.megolmV1AesSha2},
        ),
        StateEvent(
          type: 'm.room.retention',
          stateKey: '',
          content: {'max_lifetime': retention.inMilliseconds},
        ),
      ],
    );
    final joined = client.waitForRoomInSync(newId, join: true);
    await client.setAccountData(client.userID!, pointerType, {
      'room_id': newId,
    });
    await joined;
    return client.getRoomById(newId);
  }

  Future<void> _backfill(Room room) async {
    final since = DateTime.fromMillisecondsSinceEpoch(
      prefs.getInt(_backfillKey) ?? 0,
    );
    final cutoff = DateTime.now().subtract(retention);
    final stopAt = since.isAfter(cutoff)
        ? since.subtract(const Duration(days: 1))
        : cutoff;
    final timeline = await room.getTimeline();
    try {
      for (var page = 0; page < 50 && !_stopped; page++) {
        final oldest = timeline.events.lastOrNull;
        if (oldest != null && oldest.originServerTs.isBefore(stopAt)) break;
        if (!timeline.canRequestHistory) break;
        await timeline.requestHistory(historyCount: 100);
      }
      DateTime? undecryptable;
      for (final event in timeline.events.reversed) {
        if (event.originServerTs.isBefore(stopAt)) continue;
        if (event.type == EventTypes.Encrypted && !event.redacted) {
          undecryptable ??= event.originServerTs;
        }
        await _ingest(event, live: false);
      }
      final reached = undecryptable ?? DateTime.now();
      await prefs.setInt(_backfillKey, reached.millisecondsSinceEpoch);
    } finally {
      timeline.cancelSubscriptions();
    }
  }

  Future<void> _ingest(Event event, {required bool live}) async {
    if (event.senderId != client.userID || event.redacted) return;
    final c = event.content;
    final eventId = c.tryGet<String>('event_id');
    if (eventId == null) return;
    final key = _keyFor(eventId);
    final deviceId = c.tryGet<String>('device_id') ?? '';
    try {
      switch (event.type) {
        case transcriptType:
          final error = c.tryGet<String>('error');
          if (error != null) {
            _claims[key]?.removeWhere((claim) => claim.deviceId == deviceId);
            if (_claims[key]?.isEmpty ?? false) _claims.remove(key);
            _pending.remove(key)?.cancel();
            if (deviceId != client.deviceID &&
                service.transcriptFor(key) == null) {
              _failures[key] = RemoteTranscriptionFailure(
                key: key,
                reason: error,
                deviceName: _deviceName(deviceId),
              );
            }
            notifyListeners();
            return;
          }
          _claims.remove(key);
          _pending.remove(key)?.cancel();
          _failures.remove(key);
          notifyListeners();
          final at = DateTime.fromMillisecondsSinceEpoch(
            c.tryGet<int>('created_at') ??
                event.originServerTs.millisecondsSinceEpoch,
          );
          if (c.tryGet<bool>('deleted') == true) {
            await service.applyRemoteDelete(key, at);
            return;
          }
          final text = c.tryGet<String>('text');
          if (text == null || deviceId == client.deviceID) return;
          await service.applyRemote(
            key,
            Transcript(
              text: text,
              language: c.tryGet<String>('language') ?? '',
              model: c.tryGet<String>('model') ?? '',
              createdAt: at,
              device: _deviceName(deviceId),
              syncEventId: event.eventId,
            ),
          );
        case claimType:
          if (!live) return;
          final roomId = c.tryGet<String>('room_id');
          final ttl = Duration(milliseconds: c.tryGet<int>('ttl_ms') ?? 0);
          final list = _claims[key] ??= [];
          final mine = list.indexWhere((claim) => claim.deviceId == deviceId);
          if (ttl > Duration.zero && roomId != null) {
            final claim = _Claim(
              deviceId,
              event.originServerTs.add(ttl),
              TranscriptionTarget(
                roomId: roomId,
                eventId: eventId,
                roomName: client
                    .getRoomById(RoomId(roomId))
                    ?.getLocalizedDisplayname(),
              ),
            );
            if (mine >= 0) {
              list[mine] = claim;
            } else {
              list.add(claim);
            }
            if (deviceId != client.deviceID) {
              _pending.remove(key)?.cancel();
              _failures.remove(key);
            }
          } else if (mine >= 0) {
            list.removeAt(mine);
            _serverGaveUp(key, deviceId);
          }
          if (list.isEmpty) _claims.remove(key);
          _echoes.remove(c.tryGet<String>('nonce'))?.complete();
          _scheduleExpiry();
          notifyListeners();
        case translationType:
          final target = c.tryGet<String>('target');
          if (target == null) return;
          final cacheKey = _translationKey(
            eventId,
            c.tryGet<String>('edit_event_id'),
            target,
          );
          final result = ServerTranslation(
            target: target,
            source: c.tryGet<String>('source'),
            text: c.tryGet<String>('text'),
            html: c.tryGet<String>('html'),
            error: c.tryGet<String>('error'),
          );
          if (result.error == null) _translations[cacheKey] = result;
          if (live || result.error == null) {
            _translationWaits.remove(cacheKey)?.complete(result);
          }
      }
    } catch (e, s) {
      Logs().w('Unable to apply synced transcript', e, s);
    }
  }

  static String _translationKey(
    String eventId,
    String? editEventId,
    String target,
  ) => '$eventId|${editEventId ?? ''}|$target';

  HairyServer? get server {
    final c = client.accountData[serverType]?.content;
    final deviceId = c?.tryGet<String>('device_id');
    if (c == null || deviceId == null || deviceId == client.deviceID) {
      return null;
    }
    final devices = client.userDeviceKeys[client.userID]?.deviceKeys;
    if (devices == null || !devices.containsKey(deviceId)) return null;
    return HairyServer(
      deviceId: deviceId,
      transcribe: c.tryGet<bool>('transcribe') ?? false,
      translate: c.tryGet<bool>('translate') ?? false,
      languages: c.tryGetList<String>('languages') ?? const [],
      aliveAt: switch (c.tryGet<int>('alive_at')) {
        final ms? => DateTime.fromMillisecondsSinceEpoch(ms),
        null => null,
      },
    );
  }

  ServerStatus _status(bool Function(HairyServer) capable) {
    final server = this.server;
    if (_room == null || server == null || !capable(server)) {
      return ServerStatus.none;
    }
    return server.online ? ServerStatus.online : ServerStatus.offline;
  }

  ServerStatus get transcriptionStatus => _status((s) => s.transcribe);

  ServerStatus get translationStatus => _status((s) => s.translate);

  /// Rebuilds listeners when the server's heartbeat runs out, since nothing
  /// arrives through sync when it goes down.
  void _serverChanged() {
    _aliveTimer?.cancel();
    final aliveAt = server?.aliveAt;
    if (aliveAt != null) {
      final left = aliveAt
          .add(HairyServer.aliveWindow)
          .difference(DateTime.now());
      if (left > Duration.zero) {
        _aliveTimer = Timer(left + const Duration(seconds: 1), notifyListeners);
      }
    }
    notifyListeners();
  }

  /// The server's claim ended without a transcript or a failure: it stopped
  /// (crash, restart, or its heartbeat ran out mid-job).
  void _serverGaveUp(String key, String deviceId) {
    if (deviceId != server?.deviceId) return;
    if (_failures.containsKey(key) || service.transcriptFor(key) != null) {
      return;
    }
    _failures[key] = RemoteTranscriptionFailure(
      key: key,
      reason: 'stopped',
      deviceName: _deviceName(deviceId),
    );
  }

  bool isWaitingForServer(String key) => _pending.containsKey(key);

  RemoteTranscriptionFailure? remoteFailureFor(String key) => _failures[key];

  void clearRemoteFailure(String key) {
    if (_failures.remove(key) != null) notifyListeners();
  }

  Future<bool> requestServer(String key, TranscriptionTarget? target) async {
    final room = _room;
    final eventId = _eventIdOf(key);
    final server = this.server;
    if (room == null || eventId == null || target == null || server == null) {
      return false;
    }
    if (transcriptionStatus != ServerStatus.online) return false;
    if (remoteClaimFor(key) != null || _pending.containsKey(key)) return true;
    _failures.remove(key);
    _pending[key] = Timer(_claimWait, () {
      _pending.remove(key);
      if (remoteClaimFor(key) == null && service.transcriptFor(key) == null) {
        _failures[key] = RemoteTranscriptionFailure(
          key: key,
          reason: 'no_response',
          deviceName: _deviceName(server.deviceId),
        );
      }
      notifyListeners();
    });
    notifyListeners();
    try {
      await room.sendEvent(
        {
          'room_id': target.roomId,
          'event_id': eventId,
          'device_id': client.deviceID,
        },
        type: requestType,
        displayPendingEvent: false,
      );
      return true;
    } catch (e) {
      Logs().w('Unable to ask the HairyChat server to transcribe', e);
      _pending.remove(key)?.cancel();
      notifyListeners();
      return false;
    }
  }

  ServerTranslation? cachedTranslation(
    String eventId,
    String? editEventId,
    String target,
  ) => _translations[_translationKey(eventId, editEventId, target)];

  /// Asks the HairyChat server to translate a message. The server reads the
  /// message itself, so no message text is sent.
  Future<ServerTranslation> translate({
    required String roomId,
    required String eventId,
    String? editEventId,
    required String target,
  }) async {
    final cached = cachedTranslation(eventId, editEventId, target);
    if (cached != null) return cached;
    final room = _room;
    if (room == null || translationStatus != ServerStatus.online) {
      throw const ServerTranslationException('unavailable');
    }
    final cacheKey = _translationKey(eventId, editEventId, target);
    final wait = _translationWaits[cacheKey] ??= Completer<ServerTranslation>();
    try {
      await room.sendEvent(
        {
          'room_id': roomId,
          'event_id': eventId,
          'edit_event_id': ?editEventId,
          'target': target,
          'device_id': client.deviceID,
          'request_id': List.generate(
            12,
            (_) => _random.nextInt(36).toRadixString(36),
          ).join(),
        },
        type: translationRequestType,
        displayPendingEvent: false,
      );
      final result = await wait.future.timeout(_translationTimeout);
      final error = result.error;
      if (error != null) throw ServerTranslationException(error);
      return result;
    } on TimeoutException {
      throw const ServerTranslationException('timeout');
    } finally {
      if (identical(_translationWaits[cacheKey], wait)) {
        _translationWaits.remove(cacheKey);
      }
    }
  }

  String? get serverName {
    final server = this.server;
    return server == null ? null : _deviceName(server.deviceId);
  }

  DateTime? get serverAliveAt => server?.aliveAt;

  String _deviceName(String deviceId) =>
      client
          .userDeviceKeys[client.userID]
          ?.deviceKeys[deviceId]
          ?.deviceDisplayName ??
      deviceId;

  _Claim? _activeClaim(String key) {
    final now = DateTime.now();
    return _claims[key]?.where((c) => c.expiresAt.isAfter(now)).firstOrNull;
  }

  void _scheduleExpiry() {
    _expiryTimer?.cancel();
    final now = DateTime.now();
    _claims.forEach((key, list) {
      for (final c in list.where((c) => !c.expiresAt.isAfter(now))) {
        _serverGaveUp(key, c.deviceId);
      }
    });
    _claims.removeWhere((_, list) {
      list.removeWhere((c) => !c.expiresAt.isAfter(now));
      return list.isEmpty;
    });
    final next = _claims.values
        .expand((list) => list)
        .map((c) => c.expiresAt)
        .fold<DateTime?>(null, (a, b) => a == null || b.isBefore(a) ? b : a);
    if (next == null) return;
    _expiryTimer = Timer(next.difference(now), () {
      _scheduleExpiry();
      notifyListeners();
    });
  }

  RemoteTranscriptionClaim? remoteClaimFor(String key) {
    final claim = _activeClaim(key);
    if (claim == null || claim.deviceId == client.deviceID) return null;
    return RemoteTranscriptionClaim(
      key: key,
      target: claim.target,
      deviceName: _deviceName(claim.deviceId),
    );
  }

  List<RemoteTranscriptionClaim> get remoteClaims => [
    for (final key in _claims.keys) ?remoteClaimFor(key),
  ];

  Future<bool> claim(String key, TranscriptionTarget? target) async {
    final room = _room;
    final eventId = _eventIdOf(key);
    if (room == null || eventId == null || target == null) return true;
    if (remoteClaimFor(key) != null) return false;
    final nonce = List.generate(
      12,
      (_) => _random.nextInt(36).toRadixString(36),
    ).join();
    final echo = _echoes[nonce] = Completer<void>();
    final audio = target.duration ?? Duration.zero;
    final ttl = audio * 3 > _minClaim ? audio * 3 : _minClaim;
    try {
      await room.sendEvent(
        {
          'room_id': target.roomId,
          'event_id': eventId,
          'device_id': client.deviceID,
          'ttl_ms': ttl.inMilliseconds,
          'nonce': nonce,
        },
        type: claimType,
        displayPendingEvent: false,
      );
      await echo.future.timeout(_echoTimeout, onTimeout: () {});
    } catch (e) {
      Logs().w('Unable to claim transcription, running it anyway', e);
      return true;
    } finally {
      _echoes.remove(nonce);
    }
    final winner = _activeClaim(key);
    return winner == null || winner.deviceId == client.deviceID;
  }

  Future<void> release(String key) async {
    final room = _room;
    final eventId = _eventIdOf(key);
    if (room == null || eventId == null) return;
    try {
      await room.sendEvent(
        {'event_id': eventId, 'device_id': client.deviceID, 'ttl_ms': 0},
        type: claimType,
        displayPendingEvent: false,
      );
    } catch (e) {
      Logs().w('Unable to release transcription claim', e);
    }
  }

  Future<String?> publish(
    String key,
    Transcript t,
    TranscriptionTarget? target,
  ) async {
    final room = _room;
    final eventId = _eventIdOf(key);
    if (room == null || eventId == null) return null;
    try {
      return await room.sendEvent(
        {
          'room_id': ?target?.roomId,
          'event_id': eventId,
          'device_id': client.deviceID,
          'text': t.text,
          'language': t.language,
          'model': t.model,
          'created_at': t.createdAt.millisecondsSinceEpoch,
        },
        type: transcriptType,
        displayPendingEvent: false,
      );
    } catch (e) {
      Logs().w('Unable to sync transcript', e);
      return null;
    }
  }

  Future<void> retract(
    String key,
    String? syncEventId, {
    required bool tombstone,
  }) async {
    final room = _room;
    final eventId = _eventIdOf(key);
    if (room == null || eventId == null) return;
    try {
      if (tombstone) {
        await room.sendEvent(
          {
            'event_id': eventId,
            'device_id': client.deviceID,
            'deleted': true,
            'created_at': DateTime.now().millisecondsSinceEpoch,
          },
          type: transcriptType,
          displayPendingEvent: false,
        );
      }
      if (syncEventId != null) await room.redactEvent(EventId(syncEventId));
    } catch (e) {
      Logs().w('Unable to delete synced transcript', e);
    }
  }
}

/// Routes the service's coordinator calls to the sync of the account that
/// owns the key.
class TranscriptSyncHub extends ChangeNotifier
    implements TranscriptionCoordinator {
  final Map<String, TranscriptSync> _byUser = {};

  bool has(String userId) => _byUser.containsKey(userId);

  void add(String userId, TranscriptSync sync) {
    _byUser[userId]?.removeListener(notifyListeners);
    _byUser[userId] = sync;
    sync.addListener(notifyListeners);
    notifyListeners();
  }

  TranscriptSync? remove(String userId) {
    final sync = _byUser.remove(userId);
    sync?.removeListener(notifyListeners);
    notifyListeners();
    return sync;
  }

  TranscriptSync? _for(String key) {
    final i = key.indexOf('|');
    return i < 0 ? null : _byUser[key.substring(0, i)];
  }

  TranscriptSync? forUser(String? userId) => _byUser[userId];

  /// The first account with a HairyChat server that transcribes.
  TranscriptSync? get transcriptionSync => _byUser.values
      .where((s) => s.transcriptionStatus != ServerStatus.none)
      .firstOrNull;

  /// The first account with a HairyChat server that translates.
  TranscriptSync? get translationSync => _byUser.values
      .where((s) => s.translationStatus != ServerStatus.none)
      .firstOrNull;

  @override
  ServerStatus serverStatus(String key) =>
      _for(key)?.transcriptionStatus ?? ServerStatus.none;

  @override
  Future<bool> requestServer(String key, TranscriptionTarget? target) async =>
      await _for(key)?.requestServer(key, target) ?? false;

  @override
  bool isWaitingForServer(String key) =>
      _for(key)?.isWaitingForServer(key) ?? false;

  @override
  RemoteTranscriptionFailure? remoteFailureFor(String key) =>
      _for(key)?.remoteFailureFor(key);

  @override
  void clearRemoteFailure(String key) => _for(key)?.clearRemoteFailure(key);

  @override
  Future<bool> claim(String key, TranscriptionTarget? target) async =>
      await _for(key)?.claim(key, target) ?? true;

  @override
  Future<void> release(String key) async => _for(key)?.release(key);

  @override
  Future<String?> publish(
    String key,
    Transcript transcript,
    TranscriptionTarget? target,
  ) async => _for(key)?.publish(key, transcript, target);

  @override
  Future<void> retract(
    String key,
    String? syncEventId, {
    bool tombstone = false,
  }) async => _for(key)?.retract(key, syncEventId, tombstone: tombstone);

  @override
  RemoteTranscriptionClaim? remoteClaimFor(String key) =>
      _for(key)?.remoteClaimFor(key);

  @override
  List<RemoteTranscriptionClaim> get remoteClaims => [
    for (final sync in _byUser.values) ...sync.remoteClaims,
  ];
}
