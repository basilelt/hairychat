// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:fluffychat/utils/media_fit/fit_math.dart';
import 'package:fluffychat/utils/media_fit/video_fitter.dart';
import 'package:light_compressor_v2/light_compressor_v2.dart';
import 'package:matrix/matrix.dart';

class LightVideoFitEngine implements VideoFitEngine {
  final LightCompressor _compressor = LightCompressor();

  @override
  Future<VideoProbe?> probe(String path) async {
    try {
      final info = await _compressor.getMediaInfo(path);
      final duration = info.duration?.inMilliseconds;
      var width = info.width;
      var height = info.height;
      if (duration == null || width == null || height == null) return null;
      final rotation = info.rotation ?? 0;
      if (rotation == 90 || rotation == 270) {
        final t = width;
        width = height;
        height = t;
      }
      return VideoProbe(
        width: width,
        height: height,
        durationSeconds: duration / 1000,
        hasAudio: true,
        bytes: info.fileSize ?? await XFile(path).length(),
      );
    } catch (e, s) {
      Logs().w('Unable to probe video', e, s);
      return null;
    }
  }

  @override
  Future<String?> encode({
    required String input,
    required String outputDir,
    required String outputName,
    required VideoFitPlan plan,
    required VideoProbe source,
    required void Function(double fraction) onProgress,
    required FitCancelToken cancel,
  }) async {
    cancel.bind(_compressor.cancelCompression);
    final sub = _compressor.onProgressUpdated.listen(
      (p) => onProgress((p / 100).clamp(0.0, 1.0)),
    );
    try {
      final result = await _compressor.compressVideo(
        path: input,
        videoQuality: VideoQuality.medium,
        android: AndroidConfig(isSharedStorage: false),
        ios: IOSConfig(saveInGallery: false),
        video: Video(
          videoName: outputName,
          videoBitrateInMbps: plan.bitrate / 1000000,
          videoWidth: plan.width,
          videoHeight: plan.height,
        ),
        audio: const AudioConfig(bitrate: fitAudioBitrate),
        isMinBitrateCheckEnabled: false,
      );
      if (result is OnSuccess) return result.destinationPath;
      if (result is OnFailure) Logs().w('Video fit failed: ${result.message}');
      return null;
    } finally {
      cancel.bind(null);
      await sub.cancel();
    }
  }

  @override
  Future<Uint8List?> thumbnail(String path, String workDir) async {
    try {
      return await XFile(
        await _compressor.getVideoThumbnail(path),
      ).readAsBytes();
    } catch (e, s) {
      Logs().w('Unable to create video thumbnail', e, s);
      return null;
    }
  }
}
