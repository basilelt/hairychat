// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';

class VoiceMediaSession {
  static bool get supported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS || Platform.isMacOS);

  final Future<void> Function() onPlay;
  final Future<void> Function() onPause;
  final Future<void> Function(Duration) onSeek;
  final Future<void> Function() onStop;
  final Future<void> Function() onSkipToNext;

  _Handler? _handler;

  VoiceMediaSession({
    required this.onPlay,
    required this.onPause,
    required this.onSeek,
    required this.onStop,
    required this.onSkipToNext,
  });

  Future<void> init() async {
    _handler = await AudioService.init(
      builder: () => _Handler(this),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'voice_playback',
        androidNotificationChannelName: 'Voice messages',
        androidNotificationIcon: 'drawable/notifications_icon',
        androidStopForegroundOnPause: true,
      ),
    );
  }

  void update({
    required String? title,
    required String? album,
    required bool loading,
    required bool active,
    required bool playing,
    required Duration position,
    required Duration? duration,
    required double speed,
  }) {
    final handler = _handler;
    if (handler == null) return;
    handler.apply(
      title: title,
      album: album,
      loading: loading,
      active: active,
      playing: playing,
      position: position,
      duration: duration,
      speed: speed,
    );
  }
}

class _Handler extends BaseAudioHandler with SeekHandler {
  final VoiceMediaSession _owner;
  _Handler(this._owner);

  String? _title;
  Duration? _duration;

  void apply({
    required String? title,
    required String? album,
    required bool loading,
    required bool active,
    required bool playing,
    required Duration position,
    required Duration? duration,
    required double speed,
  }) {
    if (!active) {
      playbackState.add(
        PlaybackState(processingState: AudioProcessingState.idle),
      );
      _title = null;
      return;
    }
    if (title != _title || duration != _duration) {
      _title = title;
      _duration = duration;
      mediaItem.add(
        MediaItem(
          id: 'voice',
          title: title ?? 'Voice message',
          album: album,
          duration: duration,
        ),
      );
    }
    playbackState.add(
      PlaybackState(
        controls: [
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.stop,
        ],
        systemActions: const {MediaAction.seek},
        androidCompactActionIndices: const [0, 1],
        processingState: loading
            ? AudioProcessingState.loading
            : AudioProcessingState.ready,
        playing: playing,
        updatePosition: position,
        speed: speed,
      ),
    );
  }

  @override
  Future<void> play() => _owner.onPlay();

  @override
  Future<void> pause() => _owner.onPause();

  @override
  Future<void> seek(Duration position) => _owner.onSeek(position);

  @override
  Future<void> skipToNext() => _owner.onSkipToNext();

  @override
  Future<void> stop() => _owner.onStop();
}
