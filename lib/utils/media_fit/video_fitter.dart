// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';

import 'package:fluffychat/utils/media_fit/ffmpeg_engine.dart';
import 'package:fluffychat/utils/media_fit/fit_math.dart';
import 'package:fluffychat/utils/media_fit/light_engine.dart';
import 'package:fluffychat/utils/platform_infos.dart';

class FitCancelled implements Exception {
  const FitCancelled();
}

class FitCancelToken {
  bool _cancelled = false;
  Future<void> Function()? _onCancel;

  bool get isCancelled => _cancelled;

  void bind(Future<void> Function()? onCancel) => _onCancel = onCancel;

  Future<void> cancel() async {
    _cancelled = true;
    await _onCancel?.call();
  }

  void throwIfCancelled() {
    if (_cancelled) throw const FitCancelled();
  }
}

class VideoProbe {
  final int width;
  final int height;
  final double durationSeconds;
  final bool hasAudio;
  final int bytes;

  const VideoProbe({
    required this.width,
    required this.height,
    required this.durationSeconds,
    required this.hasAudio,
    required this.bytes,
  });
}

abstract class VideoFitEngine {
  Future<VideoProbe?> probe(String path);

  Future<String?> encode({
    required String input,
    required String outputDir,
    required String outputName,
    required VideoFitPlan plan,
    required VideoProbe source,
    required void Function(double fraction) onProgress,
    required FitCancelToken cancel,
  });

  Future<Uint8List?> thumbnail(String path, String workDir);

  static VideoFitEngine? _cached;
  static bool _detected = false;

  static Future<VideoFitEngine?> detect() async {
    if (_detected) return _cached;
    if (PlatformInfos.isMobile || PlatformInfos.isMacOS) {
      _cached = LightVideoFitEngine();
    } else if (PlatformInfos.isLinux || PlatformInfos.isWindows) {
      _cached = await FfmpegVideoFitEngine.detect();
    }
    _detected = true;
    return _cached;
  }

  static Future<bool> isSupported() async => await detect() != null;
}

class VideoFitOutcome {
  final String path;
  final VideoFitPlan plan;
  final int bytes;
  final bool fits;
  final VideoProbe source;
  final Directory workDir;

  const VideoFitOutcome({
    required this.path,
    required this.plan,
    required this.bytes,
    required this.fits,
    required this.source,
    required this.workDir,
  });
}

Future<VideoFitOutcome?> fitVideo({
  required VideoFitEngine engine,
  required String inputPath,
  required VideoProbe source,
  required int targetBytes,
  required void Function(double fraction) onProgress,
  required FitCancelToken cancel,
}) async {
  final workDir = await Directory.systemTemp.createTemp('hairy_fit_');
  var scale = 1.0;
  VideoFitOutcome? best;
  try {
    for (var attempt = 0; attempt < maxVideoAttempts; attempt++) {
      cancel.throwIfCancelled();
      final plan = planVideo(
        width: source.width,
        height: source.height,
        durationSeconds: source.durationSeconds,
        targetBytes: targetBytes,
        hasAudio: source.hasAudio,
        bitrateScale: scale,
      );
      if (plan == null) return null;
      final outName = 'fit_$attempt.mp4';
      final out = await engine.encode(
        input: inputPath,
        outputDir: workDir.path,
        outputName: outName,
        plan: plan,
        source: source,
        onProgress: (f) => onProgress((attempt + f) / maxVideoAttempts),
        cancel: cancel,
      );
      cancel.throwIfCancelled();
      if (out == null) break;
      final bytes = await File(out).length();
      final fits = bytes <= targetBytes;
      if (best == null || bytes < best.bytes) {
        best = VideoFitOutcome(
          path: out,
          plan: plan,
          bytes: bytes,
          fits: fits,
          source: source,
          workDir: workDir,
        );
      }
      if (fits) break;
      scale = nextBitrateScale(
        currentScale: scale,
        targetBytes: targetBytes,
        actualBytes: bytes,
      );
    }
    return best;
  } catch (_) {
    await _cleanup(workDir);
    rethrow;
  } finally {
    if (best == null) await _cleanup(workDir);
  }
}

Future<void> _cleanup(Directory dir) async {
  try {
    if (await dir.exists()) await dir.delete(recursive: true);
  } catch (_) {}
}

Future<void> disposeFitOutcome(VideoFitOutcome? outcome) async {
  if (outcome != null) await _cleanup(outcome.workDir);
}
