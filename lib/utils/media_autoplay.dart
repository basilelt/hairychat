// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

enum AutoplayMode {
  always,
  wifi,
  never;

  static AutoplayMode parse(String? name) => AutoplayMode.values.firstWhere(
    (m) => m.name == name,
    orElse: () => AutoplayMode.always,
  );
}

enum AutoplayKind {
  still,

  /// image/gif, apng or an image flagged animated by a bridge.
  gifImage,

  /// image/webp: may or may not be animated, only the bytes tell.
  maybeAnimatedImage,

  /// Bridged GIF-as-video (`fi.mau.gif`, `fi.mau.autoplay`).
  gifVideo,
  video,
}

bool _flag(Map<String, Object?> info, String key) => info[key] == true;

AutoplayKind classifyMedia(String msgType, Map<String, Object?> info) {
  final mime = info['mimetype'];
  if (msgType == MessageTypes.Image) {
    if (mime == 'image/gif' ||
        mime == 'image/apng' ||
        _flag(info, 'fi.mau.gif') ||
        _flag(info, 'is_animated')) {
      return AutoplayKind.gifImage;
    }
    if (mime == 'image/webp') return AutoplayKind.maybeAnimatedImage;
    return AutoplayKind.still;
  }
  if (msgType == MessageTypes.Video) {
    return _flag(info, 'fi.mau.gif') ||
            _flag(info, 'fi.mau.autoplay') ||
            _flag(info, 'fi.mau.discord.gifv')
        ? AutoplayKind.gifVideo
        : AutoplayKind.video;
  }
  return AutoplayKind.still;
}

extension MediaAutoplayEvent on Event {
  AutoplayKind get autoplayKind => classifyMedia(
    messageType,
    content.tryGetMap<String, Object?>('info') ?? const {},
  );

  bool get isMutedGifVideo => autoplayKind == AutoplayKind.gifVideo;

  bool get hidesVideoControls =>
      content.tryGetMap<String, Object?>('info')?['fi.mau.hide_controls'] ==
      true;
}

bool shouldAutoplay({
  required AutoplayMode mode,
  required bool unmetered,
  required bool reduceMotion,
}) {
  if (reduceMotion) return false;
  return switch (mode) {
    AutoplayMode.always => true,
    AutoplayMode.wifi => unmetered,
    AutoplayMode.never => false,
  };
}

/// Only a cellular-only connection counts as metered. Desktop platforms, or a
/// platform where the connectivity query fails, are treated as unmetered.
bool isUnmetered(List<ConnectivityResult> results) {
  if (results.contains(ConnectivityResult.wifi) ||
      results.contains(ConnectivityResult.ethernet)) {
    return true;
  }
  return !results.contains(ConnectivityResult.mobile);
}

class MediaAutoplay {
  MediaAutoplay._();

  static final MediaAutoplay instance = MediaAutoplay._();

  final ValueNotifier<bool> unmetered = ValueNotifier(true);
  StreamSubscription<List<ConnectivityResult>>? _sub;

  Future<void> dispose() async {
    await _sub?.cancel();
    _sub = null;
  }

  @visibleForTesting
  static Future<List<ConnectivityResult>> Function() checkConnectivity = () =>
      Connectivity().checkConnectivity();

  @visibleForTesting
  static Stream<List<ConnectivityResult>> Function() connectivityStream = () =>
      Connectivity().onConnectivityChanged;

  void ensureStarted() {
    if (_sub != null || !PlatformInfos.isMobile) return;
    _sub = connectivityStream().listen(
      (r) => unmetered.value = isUnmetered(r),
      onError: (_) => unmetered.value = true,
    );
    unawaited(
      checkConnectivity().then(
        (r) => unmetered.value = isUnmetered(r),
        onError: (_) => unmetered.value = true,
      ),
    );
  }

  AutoplayMode get gifMode =>
      AutoplayMode.parse(AppSettings.autoplayGifs.value);

  AutoplayMode get videoMode =>
      AutoplayMode.parse(AppSettings.autoplayVideos.value);

  bool allowed(AutoplayMode mode, {required bool reduceMotion}) =>
      shouldAutoplay(
        mode: mode,
        unmetered: unmetered.value,
        reduceMotion: reduceMotion,
      );
}

/// Caps how many videos run at once. Requesters beyond the cap are queued and
/// notified when a slot frees up.
class PlaybackSlots extends ChangeNotifier {
  PlaybackSlots(this.max);

  final int max;
  final List<Object> _active = [];
  final List<Object> _waiting = [];

  bool has(Object owner) => _active.contains(owner);

  bool acquire(Object owner) {
    if (_active.contains(owner)) return true;
    if (_active.length < max) {
      _waiting.remove(owner);
      _active.add(owner);
      return true;
    }
    if (!_waiting.contains(owner)) _waiting.add(owner);
    return false;
  }

  void release(Object owner) {
    _waiting.remove(owner);
    if (!_active.remove(owner)) return;
    while (_active.length < max && _waiting.isNotEmpty) {
      _active.add(_waiting.removeAt(0));
    }
    notifyListeners();
  }

  static final videos = PlaybackSlots(2);
  static final gifVideos = PlaybackSlots(4);
}
