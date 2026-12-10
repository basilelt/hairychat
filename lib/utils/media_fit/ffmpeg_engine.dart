// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fluffychat/utils/media_fit/fit_math.dart';
import 'package:fluffychat/utils/media_fit/video_fitter.dart';
import 'package:matrix/matrix.dart';

class FfmpegVideoFitEngine implements VideoFitEngine {
  final String ffmpeg;
  final String ffprobe;

  FfmpegVideoFitEngine._(this.ffmpeg, this.ffprobe);

  static Future<FfmpegVideoFitEngine?> detect() async {
    try {
      final encoders = await Process.run('ffmpeg', [
        '-hide_banner',
        '-encoders',
      ]);
      if (encoders.exitCode != 0) return null;
      final out = encoders.stdout.toString();
      if (!out.contains('libx264') || !RegExp(r'\saac\s').hasMatch(out)) {
        return null;
      }
      final probe = await Process.run('ffprobe', ['-version']);
      if (probe.exitCode != 0) return null;
      return FfmpegVideoFitEngine._('ffmpeg', 'ffprobe');
    } catch (_) {
      return null;
    }
  }

  @override
  Future<VideoProbe?> probe(String path) async {
    try {
      final result = await Process.run(ffprobe, [
        '-v',
        'error',
        '-print_format',
        'json',
        '-show_format',
        '-show_streams',
        path,
      ]);
      if (result.exitCode != 0) return null;
      final json = jsonDecode(result.stdout.toString()) as Map<String, dynamic>;
      final streams = (json['streams'] as List).cast<Map<String, dynamic>>();
      final video = streams.firstWhere(
        (s) => s['codec_type'] == 'video',
        orElse: () => {},
      );
      if (video.isEmpty) return null;
      var width = (video['width'] as num).toInt();
      var height = (video['height'] as num).toInt();
      final rotation = _rotationOf(video);
      if (rotation == 90 || rotation == 270) {
        final t = width;
        width = height;
        height = t;
      }
      final format = json['format'] as Map<String, dynamic>;
      final duration =
          double.tryParse('${format['duration'] ?? video['duration']}') ?? 0;
      if (duration <= 0) return null;
      return VideoProbe(
        width: width,
        height: height,
        durationSeconds: duration,
        hasAudio: streams.any((s) => s['codec_type'] == 'audio'),
        bytes: await File(path).length(),
      );
    } catch (e, s) {
      Logs().w('Unable to probe video', e, s);
      return null;
    }
  }

  int _rotationOf(Map<String, dynamic> video) {
    final tag = (video['tags'] as Map?)?['rotate'];
    if (tag != null) return (int.tryParse('$tag') ?? 0).abs() % 360;
    for (final side in (video['side_data_list'] as List? ?? const [])) {
      final r = (side as Map)['rotation'];
      if (r != null) return ((r as num).toInt()).abs() % 360;
    }
    return 0;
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
    final output = '$outputDir/$outputName';
    final bitrate = plan.bitrate.clamp(1000, 1 << 30);
    final process = await Process.start(ffmpeg, [
      '-y',
      '-hide_banner',
      '-nostdin',
      '-loglevel',
      'error',
      '-i',
      input,
      '-map',
      '0:v:0',
      '-map',
      '0:a:0?',
      '-vf',
      'scale=${plan.width}:${plan.height}:flags=lanczos,format=yuv420p',
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-b:v',
      '$bitrate',
      '-maxrate',
      '${(bitrate * 1.15).round()}',
      '-bufsize',
      '${bitrate * 2}',
      '-c:a',
      'aac',
      '-b:a',
      '$fitAudioBitrate',
      '-movflags',
      '+faststart',
      '-progress',
      'pipe:1',
      '-nostats',
      output,
    ]);
    cancel.bind(() async {
      process.kill();
    });
    final stderr = process.stderr.transform(utf8.decoder).join();
    final sub = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          if (line.startsWith('out_time_us=')) {
            final us = int.tryParse(line.substring(12));
            if (us != null && source.durationSeconds > 0) {
              onProgress((us / 1e6 / source.durationSeconds).clamp(0.0, 1.0));
            }
          }
        });
    final code = await process.exitCode;
    await sub.cancel();
    cancel.bind(null);
    if (cancel.isCancelled) return null;
    if (code != 0) {
      Logs().w('ffmpeg failed ($code): ${await stderr}');
      return null;
    }
    return output;
  }

  @override
  Future<Uint8List?> thumbnail(String path, String workDir) async {
    try {
      final out = '$workDir/thumb.jpg';
      final result = await Process.run(ffmpeg, [
        '-y',
        '-hide_banner',
        '-loglevel',
        'error',
        '-ss',
        '1',
        '-i',
        path,
        '-frames:v',
        '1',
        '-vf',
        'scale=400:-2',
        out,
      ]);
      var file = File(out);
      if (result.exitCode != 0 || !await file.exists()) {
        await Process.run(ffmpeg, [
          '-y',
          '-hide_banner',
          '-loglevel',
          'error',
          '-i',
          path,
          '-frames:v',
          '1',
          '-vf',
          'scale=400:-2',
          out,
        ]);
        file = File(out);
      }
      return await file.exists() ? await file.readAsBytes() : null;
    } catch (e, s) {
      Logs().w('Unable to create video thumbnail', e, s);
      return null;
    }
  }
}
