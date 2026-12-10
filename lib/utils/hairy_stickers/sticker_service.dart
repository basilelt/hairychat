// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:fluffychat/utils/hairy_server_config.dart';
import 'package:fluffychat/utils/hairy_stickers/sticker_catalog.dart';
import 'package:fluffychat/utils/hairy_stickers/sticker_logic.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

const packOptOutType = 'io.github.basilelt.hairychat.pack_optout';

class HairyStickerService extends ChangeNotifier {
  final Client client;
  final HairyServerConfigProvider configProvider;

  HairyStickerService(this.client)
    : configProvider = HairyServerConfigProvider.of(client);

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

  StickerCatalog get catalog => _catalog;
  HairyServerConfig get config => configProvider.config;

  List<Room> get stickerRooms => [
    for (final id in config.stickerRooms)
      if (client.getRoomById(RoomId(id)) case final room?)
        if (room.membership == Membership.join) room,
  ];

  void _start() {
    if (_started) return;
    _started = true;
    configProvider.addListener(_onConfig);
    _syncSub = client.onSync.stream.listen(_onSync);
    unawaited(_loadRecents());
    unawaited(configProvider.start());
    rebuild();
    _scheduleReconcile();
  }

  void _stop() {
    if (!_started) return;
    _started = false;
    _syncSub?.cancel();
    _syncSub = null;
    _reconcileTimer?.cancel();
    configProvider.removeListener(_onConfig);
    configProvider.reset();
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
    configProvider.removeListener(_onConfig);
    super.dispose();
  }

  void _onConfig() {
    rebuild();
    _scheduleReconcile();
  }

  static const _packEventTypes = {
    stablePackEventType,
    legacyPackEventType,
    packOrderEventType,
    'm.room.name',
    'm.room.avatar',
  };

  void _onSync(SyncUpdate sync) {
    var catalogDirty = false;
    var otherDirty = false;
    final ids = config.stickerRooms.toSet();
    final joins = sync.rooms?.join;
    if (joins != null) {
      for (final e in joins.entries) {
        final events = [...?e.value.state, ...?e.value.timeline?.events];
        final hit = events.any((ev) => _packEventTypes.contains(ev.type));
        if (hit) {
          if (ids.contains(e.key)) catalogDirty = true;
          otherDirty = true;
        } else if (ids.contains(e.key) && events.isNotEmpty) {
          catalogDirty = true;
        }
      }
    }
    if ((sync.rooms?.leave ?? const {}).keys.any(ids.contains)) {
      catalogDirty = true;
    }
    for (final a in sync.accountData ?? const <BasicEvent>[]) {
      if (a.type == stablePackRoomsType ||
          a.type == legacyPackRoomsType ||
          a.type == 'im.ponies.user_emotes' ||
          a.type == packOptOutType) {
        _lastWritten.remove(a.type);
        otherDirty = true;
      }
    }
    if (catalogDirty) {
      rebuild();
      _scheduleReconcile();
    } else if (otherDirty) {
      revision++;
      _scheduleReconcile();
      notifyListeners();
    }
  }

  void rebuild() {
    _catalog = buildCatalog(
      stickerRooms,
      useOrder: true,
      isOptedOut: isOptedOut,
    );
    revision++;
    notifyListeners();
  }

  List<StickerPackView> legacyPacks(Room room, ImagePackUsage usage) {
    final key = '${room.id}|${usage.name}';
    final cached = _legacyCache[key];
    if (cached != null && cached.$1 == revision) return cached.$2;
    final known = <Uri>{
      for (final p in _catalog.packs)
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
    final packs = room.getImagePacks(ImagePackUsage.emoticon);
    _emoteCache[room.id] = (revision, packs);
    return packs;
  }

  List<StickerPackView> packsFor(Room room, ImagePackUsage usage) => [
    ..._catalog.forUsage(usage),
    ...legacyPacks(room, usage),
  ];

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

  Map<String, Set<String>> get _optOut {
    final c = client.accountData[packOptOutType]?.content;
    return readRoomsMap(c);
  }

  bool isOptedOut(String roomId, String stateKey) =>
      _optOut[roomId]?.contains(stateKey) ?? false;

  Future<void> setPackEnabled(
    String roomId,
    String stateKey,
    bool enabled,
  ) async {
    final current = _optOut;
    final set = {...?current[roomId]};
    if (enabled) {
      set.remove(stateKey);
    } else {
      set.add(stateKey);
    }
    current[roomId] = set;
    await client.setAccountData(client.userID!, packOptOutType, {
      'rooms': {
        for (final e in current.entries)
          if (e.value.isNotEmpty) e.key: {for (final k in e.value) k: {}},
      },
    });
    _lastWritten.clear();
    await reconcileSubscription();
  }

  void _scheduleReconcile() {
    _reconcileTimer?.cancel();
    _reconcileTimer = Timer(
      const Duration(milliseconds: 800),
      () => unawaited(reconcileSubscription()),
    );
  }

  Future<void> reconcileSubscription() async {
    if (!client.isLogged() || client.prevBatch == null) return;
    final cfg = HairyServerConfigProvider.peek(client);
    if (cfg == null || cfg.stickerRooms.isEmpty) return;
    final available = <String, Set<String>>{};
    for (final room in stickerRooms) {
      final keys = packStateKeys(room);
      if (keys.isNotEmpty) available[room.id] = keys;
    }
    if (available.isEmpty) return;
    final optOut = _optOut;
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
        optOut: optOut,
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
