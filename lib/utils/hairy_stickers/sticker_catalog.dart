// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/hairy_stickers/sticker_logic.dart';
import 'package:matrix/matrix.dart';

const packOrderEventType = 'io.github.basilelt.hairychat.pack_order';

class StickerItem {
  final String shortcode;
  final Uri url;
  final String? body;
  final Map<String, Object?>? info;
  final String searchKey;
  final bool isSticker;
  final bool isEmoticon;
  final String roomId;
  final String stateKey;

  const StickerItem({
    this.roomId = '',
    this.stateKey = '',
    required this.shortcode,
    required this.url,
    required this.body,
    required this.info,
    required this.searchKey,
    required this.isSticker,
    required this.isEmoticon,
  });

  ImagePackImageContent toContent() =>
      ImagePackImageContent(url: url, body: body ?? shortcode, info: info);
}

class StickerPackView {
  final String roomId;
  final String stateKey;
  final String name;
  final Uri? avatar;
  final List<String> usage;
  final List<StickerItem> items;
  final String nameKey;
  final bool editable;

  const StickerPackView({
    required this.roomId,
    required this.stateKey,
    required this.name,
    required this.avatar,
    required this.usage,
    required this.items,
    required this.nameKey,
    required this.editable,
  });

  String get id => '$roomId|$stateKey';

  List<StickerItem> itemsFor(ImagePackUsage usage) => items
      .where(
        (i) => usage == ImagePackUsage.sticker ? i.isSticker : i.isEmoticon,
      )
      .toList(growable: false);
}

class StickerCatalog {
  final List<StickerPackView> packs;
  const StickerCatalog(this.packs);

  List<StickerPackView> forUsage(ImagePackUsage usage) =>
      packs.where((p) => p.itemsFor(usage).isNotEmpty).toList(growable: false);

  List<StickerItem> search(String query, ImagePackUsage usage) {
    final q = normalizeSearch(query);
    final out = <StickerItem>[];
    for (final p in packs) {
      final packMatch = matchesSearch(p.nameKey, q);
      for (final i in p.itemsFor(usage)) {
        if (packMatch || matchesSearch(i.searchKey, q)) out.add(i);
      }
    }
    return out;
  }
}

Map<String, Object?>? _liveContent(Room room, String type, String stateKey) {
  final c = room.getState(type, stateKey)?.content;
  if (c == null || packContentIsEmpty(c)) return null;
  return c;
}

Set<String> packStateKeys(Room room) {
  final keys = <String>{};
  for (final type in [stablePackEventType, legacyPackEventType]) {
    final states = room.states[type];
    if (states == null) continue;
    for (final key in states.keys) {
      if (_liveContent(room, type, key) != null) keys.add(key);
    }
  }
  return keys;
}

Map<String, Object?>? packContent(Room room, String stateKey) =>
    _liveContent(room, stablePackEventType, stateKey) ??
    _liveContent(room, legacyPackEventType, stateKey);

List<String> readPackOrder(Room room) {
  final order = room.getState(packOrderEventType, '')?.content['order'];
  return order is List ? order.whereType<String>().toList() : const [];
}

bool canEditPacks(Room room, {bool needOrder = false}) =>
    room.canChangeStateEvent(stablePackEventType) &&
    room.canChangeStateEvent(legacyPackEventType) &&
    (!needOrder || room.canChangeStateEvent(packOrderEventType));

StickerPackView? buildPackView(Room room, String stateKey) {
  final content = packContent(room, stateKey);
  if (content == null) return null;
  final parsed = BasicEvent(type: 'x', content: content).parsedImagePackContent;
  final packUsage = parsed.pack.usage;
  final name = parsed.pack.displayName?.trim().isNotEmpty == true
      ? parsed.pack.displayName!
      : (room.getLocalizedDisplayname().isNotEmpty
            ? room.getLocalizedDisplayname()
            : stateKey);
  final items = <StickerItem>[];
  for (final code in orderedImageCodes(content)) {
    final e = MapEntry(code, parsed.images[code]!);
    final usage = e.value.usage ?? packUsage;
    items.add(
      StickerItem(
        roomId: room.id,
        stateKey: stateKey,
        shortcode: e.key,
        url: e.value.url,
        body: e.value.body,
        info: e.value.info,
        searchKey: normalizeSearch('${e.key} ${e.value.body ?? ''}'),
        isSticker:
            usage == null ||
            usage.isEmpty ||
            usage.contains(ImagePackUsage.sticker),
        isEmoticon:
            usage == null ||
            usage.isEmpty ||
            usage.contains(ImagePackUsage.emoticon),
      ),
    );
  }
  final avatar = parsed.pack.avatarUrl;
  return StickerPackView(
    roomId: room.id,
    stateKey: stateKey,
    name: name,
    avatar: avatar != null && avatar.scheme == 'mxc' ? avatar : room.avatar,
    usage: [
      if (packUsage?.contains(ImagePackUsage.sticker) ?? false) 'sticker',
      if (packUsage?.contains(ImagePackUsage.emoticon) ?? false) 'emoticon',
    ],
    items: items,
    nameKey: normalizeSearch(name),
    editable: canEditPacks(room),
  );
}

StickerCatalog buildCatalog(
  Iterable<Room> rooms, {
  bool useOrder = true,
  bool Function(String roomId, String stateKey)? isOptedOut,
}) {
  final packs = <StickerPackView>[];
  for (final room in rooms) {
    final views = <StickerPackView>[];
    for (final key in packStateKeys(room)) {
      if (isOptedOut?.call(room.id, key) ?? false) continue;
      final v = buildPackView(room, key);
      if (v != null) views.add(v);
    }
    final order = useOrder ? readPackOrder(room) : const <String>[];
    packs.addAll(
      mergePackOrder<StickerPackView>(
        views,
        order,
        (p) => p.stateKey,
        fallback: (a, b) => a.nameKey.compareTo(b.nameKey),
      ),
    );
  }
  return StickerCatalog(packs);
}
