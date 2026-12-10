// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fluffychat/utils/media_fit/fit_math.dart';
import 'package:fluffychat/utils/media_fit/image_fitter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

img.Image _noise(int w, int h, {bool alpha = false, int seed = 1}) {
  final rnd = math.Random(seed);
  final image = img.Image(width: w, height: h, numChannels: alpha ? 4 : 3);
  for (final p in image) {
    p
      ..r = rnd.nextInt(256)
      ..g = rnd.nextInt(256)
      ..b = rnd.nextInt(256);
    if (alpha) p.a = rnd.nextInt(256);
  }
  return image;
}

void main() {
  group('shouldFit', () {
    const target = 20 * 1000 * 1000;
    for (final enabled in [true, false]) {
      for (final kind in FitKind.values) {
        for (final size in [target - 1, target, target + 1]) {
          final expected = enabled && kind != FitKind.other && size > target;
          test('enabled=$enabled kind=$kind size=${size - target}', () {
            expect(
              shouldFit(
                enabled: enabled,
                targetBytes: target,
                sizeBytes: size,
                kind: kind,
              ),
              expected,
            );
          });
        }
      }
    }

    test('kind from mime type', () {
      expect(fitKindOf('image/gif'), FitKind.image);
      expect(fitKindOf('video/quicktime'), FitKind.video);
      expect(fitKindOf('audio/ogg'), FitKind.other);
      expect(fitKindOf(null), FitKind.other);
    });

    test('target bytes are decimal and below 20 MiB', () {
      expect(fitTargetBytes(20), 20000000);
      expect(fitTargetBytes(20) < 20 * 1024 * 1024, isTrue);
      expect(fitTargetBytes(0.5), 500000);
    });
  });

  group('video bitrate math', () {
    test('60 s into 20 MB leaves about 2.4 Mbps', () {
      final bps = videoBitrateFor(targetBytes: 20000000, durationSeconds: 60)!;
      expect(bps, inInclusiveRange(2300000, 2500000));
      final bytes = (bps + fitAudioBitrate) * 60 / 8;
      expect(bytes, lessThan(20000000 * fitSafetyMargin));
    });

    test('no audio gives more video bitrate', () {
      final a = videoBitrateFor(targetBytes: 1e7.toInt(), durationSeconds: 30)!;
      final b = videoBitrateFor(
        targetBytes: 1e7.toInt(),
        durationSeconds: 30,
        hasAudio: false,
      )!;
      expect(b - a, fitAudioBitrate);
    });

    test('invalid input', () {
      expect(videoBitrateFor(targetBytes: 1, durationSeconds: 0), isNull);
      expect(videoBitrateFor(targetBytes: 0, durationSeconds: 5), isNull);
    });

    test('planned size never exceeds the target', () {
      for (final secs in [5.0, 30.0, 60.0, 300.0, 900.0]) {
        final plan = planVideo(
          width: 1920,
          height: 1080,
          durationSeconds: secs,
          targetBytes: 20000000,
        )!;
        final est = estimateVideoBytes(
          originalBytes: 1 << 40,
          plan: plan,
          durationSeconds: secs,
        );
        expect(est, lessThanOrEqualTo(20000000));
      }
    });

    test('resolution steps down with duration, never up', () {
      int shortSide(double secs, {int w = 1920, int h = 1080}) {
        final p = planVideo(
          width: w,
          height: h,
          durationSeconds: secs,
          targetBytes: 20000000,
        )!;
        return math.min(p.width, p.height);
      }

      expect(shortSide(10), 1080);
      expect(shortSide(60), 720);
      expect(shortSide(120), 480);
      expect(shortSide(240), 360);
      expect(shortSide(600), 240);
      expect(shortSide(60, w: 640, h: 360), 360);
      expect(shortSide(5, w: 320, h: 240), 240);
    });

    test('portrait video keeps orientation and even dimensions', () {
      final p = planVideo(
        width: 1080,
        height: 1920,
        durationSeconds: 120,
        targetBytes: 20000000,
      )!;
      expect(p.height, greaterThan(p.width));
      expect(p.width.isEven && p.height.isEven, isTrue);
    });

    test('too long flagged below 200 kbps', () {
      final plan = planVideo(
        width: 1920,
        height: 1080,
        durationSeconds: 3600,
        targetBytes: 20000000,
      )!;
      expect(plan.tooLong, isTrue);
      expect(
        planVideo(
          width: 1920,
          height: 1080,
          durationSeconds: 60,
          targetBytes: 20000000,
        )!.tooLong,
        isFalse,
      );
    });

    test('retry scale shrinks bitrate toward the target', () {
      final s = nextBitrateScale(
        currentScale: 1,
        targetBytes: 20000000,
        actualBytes: 24000000,
      );
      expect(s, lessThan(0.92));
      expect(s, greaterThan(0.4));
      final big = nextBitrateScale(
        currentScale: 1,
        targetBytes: 20000000,
        actualBytes: 200000000,
      );
      expect(big, 0.4);
    });
  });

  group('image ladder', () {
    test('never upscales and keeps a minimum size', () {
      final steps = imageLadder(width: 4000, height: 3000);
      expect(steps.every((s) => s.scale <= 1), isTrue);
      expect(steps.first.scale, 1);
      final small = imageLadder(width: 200, height: 200);
      expect(small.every((s) => 200 * s.scale >= minImageSide), isTrue);
    });

    test('quality never rises within a scale', () {
      final steps = imageLadder(width: 4000, height: 3000);
      for (var i = 1; i < steps.length; i++) {
        if (steps[i].scale == steps[i - 1].scale) {
          expect(steps[i].quality, lessThan(steps[i - 1].quality));
        } else {
          expect(steps[i].scale, lessThan(steps[i - 1].scale));
        }
      }
    });

    test('animated ladder shrinks size then drops frames', () {
      final steps = imageLadder(width: 800, height: 600, animated: true);
      expect(steps.first.frameStep, 1);
      expect(steps.last.frameStep, greaterThan(1));
      expect(steps.last.scale, lessThan(steps.first.scale));
    });
  });

  group('image fitter', () {
    test('big noisy image ends under target as JPEG without EXIF', () {
      final src = _noise(1600, 1200);
      src.exif.imageIfd.orientation = 6;
      final bytes = img.encodePng(src);
      expect(bytes.length, greaterThan(3000000));
      const target = 800000;
      final result = fitImageSync(ImageFitRequest(bytes, target))!;
      expect(result.bytes.length, lessThanOrEqualTo(target));
      expect(result.mimeType, 'image/jpeg');
      expect(result.extension, 'jpg');
      final out = img.decodeJpg(result.bytes)!;
      expect(out.exif.gpsIfd.isEmpty, isTrue);
      expect(out.width, lessThanOrEqualTo(1600));
      expect(out.width, result.width);
    });

    test('orientation is baked into pixels', () {
      final src = _noise(400, 200);
      src.exif.imageIfd.orientation = 6;
      final bytes = img.encodeJpg(src, quality: 100);
      final result = fitImageSync(ImageFitRequest(bytes, 30000))!;
      expect(result.height, greaterThan(result.width));
    });

    test('alpha image stays PNG', () {
      final bytes = img.encodePng(_noise(600, 600, alpha: true));
      final result = fitImageSync(ImageFitRequest(bytes, 700000))!;
      expect(result.mimeType, 'image/png');
      expect(result.bytes.length, lessThanOrEqualTo(700000));
    });

    test('animated GIF stays animated and fits', () {
      final first = _noise(320, 240, seed: 1)..frameDuration = 100;
      for (var i = 2; i < 12; i++) {
        first.addFrame(_noise(320, 240, seed: i)..frameDuration = 100);
      }
      final bytes = img.encodeGif(first);
      final target = bytes.length ~/ 3;
      final result = fitImageSync(ImageFitRequest(bytes, target))!;
      expect(result.animated, isTrue);
      expect(result.mimeType, 'image/gif');
      expect(result.bytes.length, lessThanOrEqualTo(target));
      expect(img.decodeGif(result.bytes)!.numFrames, greaterThan(1));
    });

    test('impossible target returns null', () {
      final bytes = img.encodePng(_noise(300, 300));
      expect(fitImageSync(ImageFitRequest(bytes, 100)), isNull);
    });

    test('undecodable data returns null', () {
      expect(fitImageSync(ImageFitRequest(Uint8List(10), 1000)), isNull);
    });
  });
}
