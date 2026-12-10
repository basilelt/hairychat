// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class VoicePrefs {
  static const speeds = [1.0, 1.5, 2.0];
  static const _speedKey = 'voice_playback_speed';
  static const _playedPrefix = 'voice_played.';
  static const _resumePrefix = 'voice_resume.';
  static const maxPlayed = 4000;
  static const maxResume = 200;

  final SharedPreferences _store;
  final Map<String, Set<String>> _played = {};
  final Map<String, Map<String, int>> _resume = {};

  VoicePrefs(this._store);

  double get speed {
    final value = _store.getDouble(_speedKey);
    return value != null && speeds.contains(value) ? value : 1.0;
  }

  static double nextSpeed(double current) {
    final index = speeds.indexOf(current);
    return speeds[(index + 1) % speeds.length];
  }

  Future<void> setSpeed(double value) => _store.setDouble(_speedKey, value);

  Set<String> _playedFor(String userId) => _played[userId] ??=
      (_store.getStringList('$_playedPrefix$userId') ?? []).toSet();

  bool isPlayed(String userId, String eventId) =>
      _playedFor(userId).contains(eventId);

  Future<void> markPlayed(String userId, String eventId) async {
    final set = _playedFor(userId);
    if (!set.add(eventId)) return;
    while (set.length > maxPlayed) {
      set.remove(set.first);
    }
    await _store.setStringList('$_playedPrefix$userId', set.toList());
  }

  Map<String, int> _resumeFor(String userId) => _resume[userId] ??=
      _decodeResume(_store.getString('$_resumePrefix$userId'));

  static Map<String, int> _decodeResume(String? raw) {
    if (raw == null) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final e in decoded.entries)
          if (e.value is int) e.key as String: e.value as int,
      };
    } catch (_) {
      return {};
    }
  }

  Duration resumePosition(String userId, String eventId) =>
      Duration(milliseconds: _resumeFor(userId)[eventId] ?? 0);

  Future<void> setResumePosition(
    String userId,
    String eventId,
    Duration? position,
  ) async {
    final map = _resumeFor(userId);
    map.remove(eventId);
    if (position != null && position.inMilliseconds > 500) {
      map[eventId] = position.inMilliseconds;
    }
    while (map.length > maxResume) {
      map.remove(map.keys.first);
    }
    await _store.setString('$_resumePrefix$userId', jsonEncode(map));
  }
}
