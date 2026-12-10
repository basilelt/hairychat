// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:collection/collection.dart';

const stablePackEventType = 'm.room.image_pack';
const legacyPackEventType = 'im.ponies.room_emotes';
const stablePackRoomsType = 'm.image_pack.rooms';
const legacyPackRoomsType = 'im.ponies.emote_rooms';

const maxPackBytes = 60000;
const maxUploadBytes = 2 * 1024 * 1024;
const maxStickerSide = 512;
const maxRecents = 24;

final _shortcodeRe = RegExp(r'^[A-Za-z0-9_-]{1,100}$');

class PackTooLargeException implements Exception {
  final int bytes;
  const PackTooLargeException(this.bytes);

  @override
  String toString() => 'Pack is $bytes bytes, limit is $maxPackBytes';
}

int serializedSize(Map<String, Object?> content) =>
    utf8.encode(jsonEncode(content)).length;

void ensurePackFits(Map<String, Object?> content) {
  final size = serializedSize(content);
  if (size > maxPackBytes) throw PackTooLargeException(size);
}

bool isValidShortcode(String s) => _shortcodeRe.hasMatch(s);

String sanitizeShortcode(String raw) {
  final s = raw
      .trim()
      .replaceAll(RegExp(r'\s+'), '_')
      .replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '');
  return s.length > 100 ? s.substring(0, 100) : s;
}

String uniqueShortcode(String wanted, Iterable<String> taken) {
  final used = taken.toSet();
  final base = sanitizeShortcode(wanted);
  final start = base.isEmpty ? 'sticker' : base;
  if (!used.contains(start)) return start;
  var i = 2;
  while (used.contains('${start}_$i')) {
    i++;
  }
  return '${start}_$i';
}

const _accents = {
  'à': 'a',
  'á': 'a',
  'â': 'a',
  'ä': 'a',
  'ã': 'a',
  'å': 'a',
  'ā': 'a',
  'ç': 'c',
  'ć': 'c',
  'č': 'c',
  'è': 'e',
  'é': 'e',
  'ê': 'e',
  'ë': 'e',
  'ē': 'e',
  'ę': 'e',
  'ì': 'i',
  'í': 'i',
  'î': 'i',
  'ï': 'i',
  'ī': 'i',
  'ñ': 'n',
  'ń': 'n',
  'ò': 'o',
  'ó': 'o',
  'ô': 'o',
  'ö': 'o',
  'õ': 'o',
  'ø': 'o',
  'ō': 'o',
  'ù': 'u',
  'ú': 'u',
  'û': 'u',
  'ü': 'u',
  'ū': 'u',
  'ý': 'y',
  'ÿ': 'y',
  'š': 's',
  'ś': 's',
  'ž': 'z',
  'ź': 'z',
  'ł': 'l',
  'ß': 'ss',
  'œ': 'oe',
  'æ': 'ae',
};

String normalizeSearch(String input) {
  final buf = StringBuffer();
  for (final r in input.toLowerCase().runes) {
    final c = String.fromCharCode(r);
    if (c == '_' || c == '-') {
      buf.write(' ');
    } else if (r >= 0x300 && r <= 0x36f) {
      continue;
    } else {
      buf.write(_accents[c] ?? c);
    }
  }
  return buf.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

bool matchesSearch(String haystackNormalized, String queryNormalized) {
  if (queryNormalized.isEmpty) return true;
  return queryNormalized
      .split(' ')
      .every((term) => haystackNormalized.contains(term));
}

List<T> mergePackOrder<T>(
  List<T> packs,
  List<String> order,
  String Function(T) keyOf, {
  int Function(T, T)? fallback,
}) {
  final byKey = {for (final p in packs) keyOf(p): p};
  final result = <T>[];
  final seen = <String>{};
  for (final k in order) {
    final p = byKey[k];
    if (p != null && seen.add(k)) result.add(p);
  }
  final rest = packs.where((p) => !seen.contains(keyOf(p))).toList();
  if (fallback != null) rest.sort(fallback);
  return [...result, ...rest];
}

Map<String, Set<String>> readRoomsMap(Map<String, Object?>? content) {
  final rooms = content?['rooms'];
  final out = <String, Set<String>>{};
  if (rooms is! Map) return out;
  for (final e in rooms.entries) {
    final v = e.value;
    out[e.key.toString()] = v is Map
        ? v.keys.map((k) => k.toString()).toSet()
        : <String>{};
  }
  return out;
}

Map<String, Object?>? computeEmoteRooms({
  required Map<String, Object?>? current,
  required Map<String, Set<String>> available,
  required Set<String> enabled,
}) {
  final currentRooms = <String, Object?>{};
  final raw = current?['rooms'];
  if (raw is Map) {
    for (final e in raw.entries) {
      currentRooms[e.key.toString()] = e.value;
    }
  }
  final desiredRooms = <String, Object?>{};
  for (final e in currentRooms.entries) {
    if (!available.containsKey(e.key)) desiredRooms[e.key] = e.value;
  }
  for (final e in available.entries) {
    final prev = currentRooms[e.key];
    final prevMap = prev is Map ? prev : const {};
    if (!enabled.contains(e.key) || e.value.isEmpty) continue;
    desiredRooms[e.key] = {
      for (final k in e.value.sorted((a, b) => a.compareTo(b)))
        k: prevMap[k] is Map
            ? Map<String, Object?>.from(prevMap[k] as Map)
            : {},
    };
  }
  final result = <String, Object?>{...?current, 'rooms': desiredRooms};
  final prevJson = jsonEncode(_canon(current ?? const {}));
  final nextJson = jsonEncode(_canon(result));
  if (current != null && prevJson == nextJson) return null;
  if (current == null && desiredRooms.isEmpty) return null;
  return result;
}

Set<String> enabledRoomsUnion(
  Map<String, Object?>? stable,
  Map<String, Object?>? legacy,
) => {...readRoomsMap(stable).keys, ...readRoomsMap(legacy).keys};

Set<String> decideEnabledRooms({
  required Set<String> current,
  required Set<String> sources,
  required Set<String> seen,
}) => {...current.intersection(sources), ...sources.difference(seen)};

String canonicalEncode(Object? v) => jsonEncode(_canon(v));

Object? _canon(Object? v) {
  if (v is Map) {
    final keys = v.keys.map((k) => k.toString()).toList()..sort();
    return {for (final k in keys) k: _canon(v[k])};
  }
  if (v is List) return v.map(_canon).toList();
  return v;
}

bool packContentIsEmpty(Map<String, Object?> content) =>
    content['images'] is! Map && content['pack'] is! Map;

List<String> pushRecent(
  List<String> recents,
  String mxc, {
  int max = maxRecents,
}) {
  final out = [mxc, ...recents.where((r) => r != mxc)];
  return out.length > max ? out.sublist(0, max) : out;
}

class UploadDecision {
  final bool reject;
  final bool resize;
  final String? reason;
  const UploadDecision.ok({this.resize = false})
    : reject = false,
      reason = null;
  const UploadDecision.reject(this.reason) : reject = true, resize = false;
}

bool isAnimatedImage(List<int> b) {
  if (b.length > 10 && b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46) {
    var frames = 0;
    for (var i = 13; i < b.length - 8; i++) {
      if (b[i] == 0x21 && b[i + 1] == 0xF9 && b[i + 2] == 0x04) {
        frames++;
        if (frames > 1) return true;
      }
    }
    return false;
  }
  if (b.length > 30 && b[0] == 0x52 && b[1] == 0x49 && b[8] == 0x57) {
    for (var i = 12; i < b.length - 4 && i < 200; i++) {
      if (b[i] == 0x41 &&
          b[i + 1] == 0x4E &&
          b[i + 2] == 0x49 &&
          b[i + 3] == 0x4D) {
        return true;
      }
    }
    return false;
  }
  if (b.length > 8 && b[0] == 0x89 && b[1] == 0x50) {
    for (var i = 8; i < b.length - 4 && i < 4096; i++) {
      if (b[i] == 0x61 &&
          b[i + 1] == 0x63 &&
          b[i + 2] == 0x54 &&
          b[i + 3] == 0x4C) {
        return true;
      }
    }
  }
  return false;
}

UploadDecision decideUpload({
  required int bytes,
  required bool animated,
  required int? width,
  required int? height,
}) {
  final tooBig =
      (width ?? 0) > maxStickerSide || (height ?? 0) > maxStickerSide;
  if (animated) {
    if (bytes <= maxUploadBytes) return const UploadDecision.ok();
    return const UploadDecision.reject('animated_too_large');
  }
  if (tooBig) return const UploadDecision.ok(resize: true);
  if (bytes > maxUploadBytes) return const UploadDecision.ok(resize: true);
  return const UploadDecision.ok();
}

const imageOrderKey = 'io.github.basilelt.hairychat.order';

Map<String, Object?> _copy(Map<String, Object?> m) =>
    (jsonDecode(jsonEncode(m)) as Map).cast<String, Object?>();

Map<String, Object?> _images(Map<String, Object?> content) =>
    (content['images'] as Map?)?.cast<String, Object?>() ?? {};

List<String> _storedOrder(Map<String, Object?> content) {
  final o = (content['pack'] as Map?)?[imageOrderKey] ?? content[imageOrderKey];
  return o is List ? o.whereType<String>().toList() : const [];
}

/// Synapse re-sorts JSON keys, so image order cannot live in the map itself.
/// Unlisted shortcodes follow the stored order, alphabetically.
List<String> orderedImageCodes(Map<String, Object?> content) {
  final codes = _images(content).keys.toList();
  return mergePackOrder<String>(
    codes,
    _storedOrder(content),
    (c) => c,
    fallback: (a, b) => a.toLowerCase().compareTo(b.toLowerCase()),
  );
}

Map<String, Object?> _withOrder(
  Map<String, Object?> content,
  List<String> order,
) {
  final out = _copy(content);
  final pack = (out['pack'] as Map?)?.cast<String, Object?>() ?? {};
  pack[imageOrderKey] = order;
  out['pack'] = pack;
  return out;
}

Map<String, Object?> _pruneOrder(Map<String, Object?> content) {
  if (_storedOrder(content).isEmpty) return content;
  return _withOrder(content, orderedImageCodes(content));
}

Map<String, Object?> renameImageInContent(
  Map<String, Object?> content,
  String oldCode,
  String newCode,
) {
  final out = _copy(content);
  final images = _images(out);
  if (!images.containsKey(oldCode)) return out;
  if (oldCode != newCode && images.containsKey(newCode)) {
    throw ArgumentError('shortcode exists');
  }
  final order = orderedImageCodes(out);
  out['images'] = {
    for (final e in images.entries)
      (e.key == oldCode ? newCode : e.key): e.value,
  };
  if (_storedOrder(out).isEmpty) return out;
  return _withOrder(out, [for (final c in order) c == oldCode ? newCode : c]);
}

Map<String, Object?> removeImagesFromContent(
  Map<String, Object?> content,
  Set<String> codes,
) {
  final out = _copy(content);
  out['images'] = {
    for (final e in _images(out).entries)
      if (!codes.contains(e.key)) e.key: e.value,
  };
  return _pruneOrder(out);
}

Map<String, Object?> reorderImagesInContent(
  Map<String, Object?> content,
  List<String> order,
) {
  final out = _copy(content);
  final known = _images(out).keys.toSet();
  return _withOrder(out, [
    for (final k in order)
      if (known.contains(k)) k,
  ]);
}

Map<String, Object?> moveImageWithinContent(
  Map<String, Object?> content,
  String code,
  String beforeCode,
) {
  final keys = orderedImageCodes(content);
  if (!keys.remove(code)) return content;
  final i = keys.indexOf(beforeCode);
  keys.insert(i < 0 ? keys.length : i, code);
  return reorderImagesInContent(content, keys);
}

Map<String, Object?> addImageToContent(
  Map<String, Object?> content,
  String code,
  Map<String, Object?> image,
) {
  final out = _copy(content);
  final order = orderedImageCodes(out);
  final images = _images(out);
  images[code] = image;
  out['images'] = images;
  if (_storedOrder(out).isEmpty) return out;
  return _withOrder(out, [...order.where((c) => c != code), code]);
}

Map<String, Object?> setPackMeta(
  Map<String, Object?> content, {
  String? displayName,
  String? avatarUrl,
  List<String>? usage,
  bool clearUsage = false,
}) {
  final out = _copy(content);
  final pack = (out['pack'] as Map?)?.cast<String, Object?>() ?? {};
  if (displayName != null) pack['display_name'] = displayName;
  if (avatarUrl != null) pack['avatar_url'] = avatarUrl;
  if (usage != null) pack['usage'] = usage;
  if (clearUsage) pack.remove('usage');
  out['pack'] = pack;
  return out;
}
