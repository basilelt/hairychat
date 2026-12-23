// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:fluffychat/utils/hairy_stickers/sticker_catalog.dart';
import 'package:fluffychat/utils/hairy_stickers/sticker_logic.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

class StickerSource {
  final Room room;
  final List<StickerPackView> packs;
  final bool enabled;
  const StickerSource(this.room, this.packs, this.enabled);
}

class HairyStickerService extends ChangeNotifier {
  final Client client;

  HairyStickerService(this.client);

  static final _instances = <Client, HairyStickerService>{};

  static HairyStickerService of(Client client) =>
      _instances.putIfAbsent(client, () => HairyStickerService(client));

  static void attach(Client client) {
    final service = of(client);
    if (client.isLogged()) service._start();
    if (service._loginSub != null) return;
    service._loginSub = client.onLoginStateChanged.stream.listen((state) {
      if (state == LoginState.loggedIn) {
        service._start();
      } else if (state == LoginState.loggedOut) {
        service._stop();
      }
    });
  }

  static void detach(Client client) {
    final service = _instances.remove(client);
    service?._loginSub?.cancel();
    service?._stop();
  }

  StreamSubscription? _syncSub;
  StreamSubscription? _loginSub;
  Timer? _reconcileTimer;
  bool _started = false;
  int revision = 0;
  StickerCatalog _catalog = const StickerCatalog([]);
  final _legacyCache = <String, (int, List<StickerPackView>)>{};
  final _lastWritten = <String, String>{};
  List<Map<String, Object?>> _recents = [];
  bool _recentsLoaded = false;

  List<StickerSource> _sources = const [];
  Set<String> _hiddenUrls = {};
  Set<String> _optOut = {};
  Set<String> _seen = {};
  bool _localLoaded = false;
  bool _seenInitialized = false;

  StickerCatalog get catalog => _catalog;
  List<StickerSource> get sources => _sources;
  List<Room> get sourceRooms => [for (final s in _sources) s.room];

  StickerSource? sourceFor(String roomId) {
    for (final s in _sources) {
      if (s.room.id == roomId) return s;
    }
    return null;
  }

  Set<String> get enabledRoomIds {
    return enabledRoomsUnion(
      client.accountData[stablePackRoomsType]?.content,
      client.accountData[legacyPackRoomsType]?.content,
    );
  }

  void _start() {
    if (_started) return;
    _started = true;
    _syncSub = client.onSync.stream.listen(_onSync);
    unawaited(_loadRecents());
    unawaited(
      _loadLocal().then((_) {
        rebuild();
        _scheduleReconcile();
      }),
    );
    rebuild();
    _scheduleReconcile();
  }

  void _stop() {
    if (!_started) return;
    _started = false;
    _syncSub?.cancel();
    _syncSub = null;
    _reconcileTimer?.cancel();
    _localLoaded = false;
    _seenInitialized = false;
    _optOut = {};
    _seen = {};
    _sources = const [];
    _hiddenUrls = {};
    _recents = [];
    _recentsLoaded = false;
    _legacyCache.clear();
    _lastWritten.clear();
    _catalog = const StickerCatalog([]);
    revision++;
    notifyListeners();
  }

  @override
  void dispose() {
    _loginSub?.cancel();
    _syncSub?.cancel();
    _reconcileTimer?.cancel();
    super.dispose();
  }

  static const _packEventTypes = {
    stablePackEventType,
    legacyPackEventType,
    packOrderEventType,
    'm.room.name',
    'm.room.avatar',
  };

  void _onSync(SyncUpdate sync) {
    var dirty = false;
    final ids = {for (final x in _sources) x.room.id};
    final joins = sync.rooms?.join;
    if (joins != null) {
      for (final e in joins.entries) {
        final events = [...?e.value.state, ...?e.value.timeline?.events];
        if (events.any((ev) => _packEventTypes.contains(ev.type)) ||
            (ids.contains(e.key) && events.isNotEmpty)) {
          dirty = true;
        }
      }
    }
    if ((sync.rooms?.leave ?? const {}).keys.any(ids.contains)) dirty = true;
    for (final a in sync.accountData ?? const <BasicEvent>[]) {
      if (a.type == stablePackRoomsType ||
          a.type == legacyPackRoomsType ||
          a.type == 'im.ponies.user_emotes') {
        _lastWritten.remove(a.type);
        dirty = true;
      }
    }
    if (dirty) {
      rebuild();
      _scheduleReconcile();
    }
  }

  void rebuild() {
    final enabled = enabledRoomIds;
    final rooms =
        [
          for (final r in client.rooms)
            if (r.membership == Membership.join && packStateKeys(r).isNotEmpty)
              r,
        ]..sort(
          (a, b) => a.getLocalizedDisplayname().compareTo(
            b.getLocalizedDisplayname(),
          ),
        );
    _sources = [
      for (final r in rooms)
        StickerSource(r, buildCatalog([r]).packs, enabled.contains(r.id)),
    ];
    _catalog = StickerCatalog([
      for (final s in _sources)
        if (s.enabled)
          for (final p in s.packs)
            if (!isOptedOut(s.room.id, p.stateKey)) p,
    ]);
    _hiddenUrls = {
      for (final s in _sources)
        if (s.enabled)
          for (final p in s.packs)
            if (isOptedOut(s.room.id, p.stateKey))
              for (final i in p.items) i.url.toString(),
    };
    revision++;
    notifyListeners();
  }

  List<StickerPackView> legacyPacks(Room room, ImagePackUsage usage) {
    final key = '${room.id}|${usage.name}';
    final cached = _legacyCache[key];
    if (cached != null && cached.$1 == revision) return cached.$2;
    final known = <Uri>{
      for (final s in _sources)
        for (final p in s.packs)
          for (final i in p.items) i.url,
    };
    final out = <StickerPackView>[];
    final sdkPacks = room.getImagePacks(usage);
    for (final e in sdkPacks.entries) {
      final items = <StickerItem>[];
      for (final img in e.value.images.entries) {
        if (known.contains(img.value.url)) continue;
        items.add(
          StickerItem(
            shortcode: img.key,
            url: img.value.url,
            body: img.value.body,
            info: img.value.info,
            searchKey: normalizeSearch('${img.key} ${img.value.body ?? ''}'),
            isSticker: true,
            isEmoticon: true,
          ),
        );
      }
      if (items.isEmpty) continue;
      final name = e.value.pack.displayName ?? e.key;
      out.add(
        StickerPackView(
          roomId: '',
          stateKey: e.key,
          name: name,
          avatar: e.value.pack.avatarUrl,
          usage: const [],
          items: items,
          nameKey: normalizeSearch(name),
          editable: false,
        ),
      );
    }
    _legacyCache[key] = (revision, out);
    return out;
  }

  final _emoteCache = <String, (int, Map<String, ImagePackContent>)>{};

  Map<String, ImagePackContent> emotePacks(Room room) {
    final cached = _emoteCache[room.id];
    if (cached != null && cached.$1 == revision) return cached.$2;
    final packs = {
      for (final e in room.getImagePacks(ImagePackUsage.emoticon).entries)
        if (e.value.images.isEmpty ||
            !e.value.images.values.every(
              (i) => _hiddenUrls.contains(i.url.toString()),
            ))
          e.key: e.value,
    };
    _emoteCache[room.id] = (revision, packs);
    return packs;
  }

  List<StickerPackView> packsFor(Room room, ImagePackUsage usage) {
    final out = [..._catalog.forUsage(usage)];
    final own = sourceFor(room.id);
    if (own != null) {
      final shown = {for (final p in out) p.id};
      out.addAll(
        StickerCatalog([
          for (final p in own.packs)
            if (!shown.contains(p.id)) p,
        ]).forUsage(usage),
      );
    }
    return [...out, ...legacyPacks(room, usage)];
  }

  List<StickerItem> searchFor(Room room, String query, ImagePackUsage usage) {
    final q = normalizeSearch(query);
    final out = <StickerItem>[];
    for (final p in packsFor(room, usage)) {
      final packMatch = matchesSearch(p.nameKey, q);
      for (final i in p.itemsFor(usage)) {
        if (packMatch || matchesSearch(i.searchKey, q)) out.add(i);
      }
    }
    return out;
  }

  String get _optOutKey => 'hairy.packoff.${client.userID}';
  String get _seenKey => 'hairy.seen.${client.userID}';

  Future<void> _loadLocal() async {
    final prefs = await SharedPreferences.getInstance();
    _optOut = (prefs.getStringList(_optOutKey) ?? const []).toSet();
    final seen = prefs.getStringList(_seenKey);
    _seenInitialized = seen != null;
    _seen = (seen ?? const []).toSet();
    _localLoaded = true;
  }

  bool isOptedOut(String roomId, String stateKey) =>
      _optOut.contains('$roomId|$stateKey');

  Future<void> setPackEnabled(
    String roomId,
    String stateKey,
    bool enabled,
  ) async {
    final id = '$roomId|$stateKey';
    if (enabled) {
      _optOut.remove(id);
    } else {
      _optOut.add(id);
    }
    rebuild();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_optOutKey, _optOut.toList());
  }

  Future<void> setRoomEnabled(String roomId, bool enabled) async {
    final next = {...enabledRoomIds};
    if (enabled) {
      next.add(roomId);
    } else {
      next.remove(roomId);
    }
    _seen.add(roomId);
    await _persistSeen();
    await _writeEnabled(next);
  }

  Future<void> _persistSeen() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_seenKey, _seen.toList());
  }

  void _scheduleReconcile() {
    _reconcileTimer?.cancel();
    _reconcileTimer = Timer(
      const Duration(milliseconds: 800),
      () => unawaited(reconcileSubscription()),
    );
  }

  Future<void> reconcileSubscription() async {
    if (!client.isLogged() || client.prevBatch == null || !_localLoaded) return;
    final sourceIds = {for (final s in _sources) s.room.id};
    if (!_seenInitialized) {
      _seen = sourceIds;
      _seenInitialized = true;
      await _persistSeen();
      await _writeEnabled(enabledRoomIds);
      return;
    }
    if (sourceIds.isEmpty) return;
    final enabled = decideEnabledRooms(
      current: enabledRoomIds,
      sources: sourceIds,
      seen: _seen,
    );
    final grown = !_seen.containsAll(sourceIds);
    _seen.addAll(sourceIds);
    if (grown) await _persistSeen();
    await _writeEnabled(enabled);
  }

  Future<void> _writeEnabled(Set<String> enabled) async {
    final available = {
      for (final s in _sources) s.room.id: packStateKeys(s.room),
    };
    final source =
        client.accountData[stablePackRoomsType] ??
        client.accountData[legacyPackRoomsType];
    for (final type in [stablePackRoomsType, legacyPackRoomsType]) {
      final base = client.accountData[type]?.content ?? source?.content;
      final current = base == null
          ? null
          : (jsonDecode(jsonEncode(base)) as Map).cast<String, Object?>();
      final desired = computeEmoteRooms(
        current: current,
        available: available,
        enabled: enabled,
      );
      if (desired == null) continue;
      final encoded = jsonEncode(desired);
      if (_lastWritten[type] == encoded) continue;
      _lastWritten[type] = encoded;
      try {
        await client.setAccountData(client.userID!, type, desired);
      } catch (e) {
        _lastWritten.remove(type);
        Logs().w('[Hairy] cannot update $type', e);
      }
    }
  }

  String get _recentsKey => 'hairy.recents.${client.userID}';

  Future<void> _loadRecents() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_recentsKey);
    if (raw != null) {
      try {
        _recents = (jsonDecode(raw) as List)
            .map((e) => (e as Map).cast<String, Object?>())
            .toList();
      } catch (_) {}
    }
    _recentsLoaded = true;
    notifyListeners();
  }

  bool get recentsLoaded => _recentsLoaded;

  List<StickerItem> get recents => [
    for (final r in _recents)
      if (Uri.tryParse(r['url'] as String? ?? '') case final url?)
        StickerItem(
          shortcode: (r['code'] as String?) ?? '',
          url: url,
          body: r['body'] as String?,
          info: (r['info'] as Map?)?.cast<String, Object?>(),
          searchKey: '',
          isSticker: true,
          isEmoticon: true,
        ),
  ];

  Future<void> addRecent(StickerItem item) async {
    final urls = pushRecent(
      _recents.map((r) => r['url'] as String).toList(),
      item.url.toString(),
    );
    final byUrl = {for (final r in _recents) r['url'] as String: r};
    byUrl[item.url.toString()] = {
      'url': item.url.toString(),
      'code': item.shortcode,
      if (item.body != null) 'body': item.body,
      if (item.info != null) 'info': item.info,
    };
    _recents = [for (final u in urls) byUrl[u]!];
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_recentsKey, jsonEncode(_recents));
  }
}
