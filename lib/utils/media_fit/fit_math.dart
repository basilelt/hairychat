// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

const int defaultFitTargetMb = 20;

const double fitSafetyMargin = 0.95;
const int fitAudioBitrate = 128000;
const double fitContainerOverhead = 0.02;
const int minWatchableVideoBitrate = 200000;
const int maxVideoAttempts = 4;

enum FitKind { image, video, other }

FitKind fitKindOf(String? mimeType) {
  if (mimeType == null) return FitKind.other;
  if (mimeType.startsWith('image/')) return FitKind.image;
  if (mimeType.startsWith('video/')) return FitKind.video;
  return FitKind.other;
}

int fitTargetBytes(double targetMb) => (targetMb * 1000 * 1000).floor();

bool shouldFit({
  required bool enabled,
  required int targetBytes,
  required int sizeBytes,
  required FitKind kind,
}) => enabled && kind != FitKind.other && sizeBytes > targetBytes;

int? videoBitrateFor({
  required int targetBytes,
  required double durationSeconds,
  bool hasAudio = true,
  int audioBitrate = fitAudioBitrate,
}) {
  if (durationSeconds <= 0 || targetBytes <= 0) return null;
  final totalBits =
      targetBytes * 8 * fitSafetyMargin * (1 - fitContainerOverhead);
  final total = totalBits / durationSeconds;
  final video = total - (hasAudio ? audioBitrate : 0);
  return video.floor();
}

const List<int> videoShortSideLadder = [1080, 720, 480, 360, 240];

const double _minBitsPerPixel = 0.06;
const double _assumedFps = 30;

class VideoFitPlan {
  final int width;
  final int height;
  final int bitrate;
  final bool tooLong;

  const VideoFitPlan({
    required this.width,
    required this.height,
    required this.bitrate,
    required this.tooLong,
  });

  @override
  String toString() =>
      'VideoFitPlan(${width}x$height @ $bitrate bps, tooLong: $tooLong)';
}

int _even(num v) => math.max(2, (v / 2).round() * 2);

(int, int) scaleToShortSide(int width, int height, int shortSide) {
  final current = math.min(width, height);
  if (shortSide >= current) return (_even(width), _even(height));
  final f = shortSide / current;
  return (_even(width * f), _even(height * f));
}

VideoFitPlan? planVideo({
  required int width,
  required int height,
  required double durationSeconds,
  required int targetBytes,
  bool hasAudio = true,
  int attempt = 0,
  double bitrateScale = 1.0,
}) {
  final base = videoBitrateFor(
    targetBytes: targetBytes,
    durationSeconds: durationSeconds,
    hasAudio: hasAudio,
  );
  if (base == null) return null;
  final bitrate = math.max(1, (base * bitrateScale).floor());
  final short = math.min(width, height);
  final rungs = <int>[short, ...videoShortSideLadder.where((r) => r < short)];
  var chosen = rungs.last;
  for (final rung in rungs) {
    final (w, h) = scaleToShortSide(width, height, rung);
    if (bitrate >= w * h * _assumedFps * _minBitsPerPixel) {
      chosen = rung;
      break;
    }
  }
  final (w, h) = scaleToShortSide(width, height, chosen);
  return VideoFitPlan(
    width: w,
    height: h,
    bitrate: bitrate,
    tooLong: bitrate < minWatchableVideoBitrate,
  );
}

double nextBitrateScale({
  required double currentScale,
  required int targetBytes,
  required int actualBytes,
}) {
  final ratio = targetBytes * fitSafetyMargin / actualBytes;
  return currentScale * ratio.clamp(0.4, 0.92);
}

int estimateVideoBytes({
  required int originalBytes,
  required VideoFitPlan plan,
  required double durationSeconds,
  bool hasAudio = true,
}) {
  final bits =
      (plan.bitrate + (hasAudio ? fitAudioBitrate : 0)) * durationSeconds;
  final bytes = (bits / 8 * (1 + fitContainerOverhead)).ceil();
  return math.min(originalBytes, bytes);
}

class ImageFitStep {
  final double scale;
  final int quality;
  final int frameStep;

  const ImageFitStep(this.scale, this.quality, [this.frameStep = 1]);

  @override
  String toString() => 'ImageFitStep($scale, q$quality, every $frameStep)';

  @override
  bool operator ==(Object other) =>
      other is ImageFitStep &&
      other.scale == scale &&
      other.quality == quality &&
      other.frameStep == frameStep;

  @override
  int get hashCode => Object.hash(scale, quality, frameStep);
}

const int minImageSide = 96;

List<ImageFitStep> imageLadder({
  required int width,
  required int height,
  bool animated = false,
}) {
  final raw = animated
      ? const [
          ImageFitStep(0.75, 0, 1),
          ImageFitStep(0.5, 0, 1),
          ImageFitStep(0.5, 0, 2),
          ImageFitStep(0.35, 0, 2),
          ImageFitStep(0.25, 0, 2),
          ImageFitStep(0.25, 0, 3),
        ]
      : const [
          ImageFitStep(1, 90),
          ImageFitStep(1, 80),
          ImageFitStep(1, 70),
          ImageFitStep(0.75, 80),
          ImageFitStep(0.75, 65),
          ImageFitStep(0.5, 75),
          ImageFitStep(0.5, 55),
          ImageFitStep(0.35, 60),
          ImageFitStep(0.25, 50),
        ];
  final short = math.min(width, height);
  return raw.where((s) => short * s.scale >= minImageSide).toList();
}

List<ImageFitStep> imageLadderLossless({
  required int width,
  required int height,
}) {
  final short = math.min(width, height);
  return const [1.0, 0.75, 0.5, 0.35, 0.25]
      .where((s) => short * s >= minImageSide)
      .map((s) => ImageFitStep(s, 0))
      .toList();
}

String formatMb(double mb) =>
    mb == mb.roundToDouble() ? mb.round().toString() : mb.toStringAsFixed(1);
