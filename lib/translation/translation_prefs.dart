import 'dart:convert';

import 'package:fluffychat/config/setting_keys.dart';

class RoomTranslationPrefs {
  const RoomTranslationPrefs({this.auto = false, this.target});

  final bool auto;
  final String? target;

  Map<String, Object?> toJson() => {
    if (auto) 'auto': true,
    if (target != null) 'target': target,
  };

  bool get isDefault => !auto && target == null;
}

class TranslationPrefs {
  const TranslationPrefs();

  Map<String, RoomTranslationPrefs> _load() {
    try {
      final raw = jsonDecode(AppSettings.translationRoomPrefs.value);
      if (raw is! Map) return {};
      return {
        for (final e in raw.entries)
          if (e.value is Map)
            e.key as String: RoomTranslationPrefs(
              auto: (e.value as Map)['auto'] == true,
              target: (e.value as Map)['target'] as String?,
            ),
      };
    } catch (_) {
      return {};
    }
  }

  RoomTranslationPrefs room(String roomId) =>
      _load()[roomId] ?? const RoomTranslationPrefs();

  Future<void> setRoom(String roomId, RoomTranslationPrefs prefs) {
    final all = _load();
    if (prefs.isDefault) {
      all.remove(roomId);
    } else {
      all[roomId] = prefs;
    }
    return AppSettings.translationRoomPrefs.setItem(
      jsonEncode({for (final e in all.entries) e.key: e.value.toJson()}),
    );
  }

  String? get globalTarget {
    final v = AppSettings.translationTarget.value;
    return v.isEmpty ? null : v;
  }

  Future<void> setGlobalTarget(String? code) =>
      AppSettings.translationTarget.setItem(code ?? '');

  bool get wifiOnly => AppSettings.translationWifiOnly.value;
}
