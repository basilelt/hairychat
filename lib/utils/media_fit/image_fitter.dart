// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'fit_math.dart';

class ImageFitRequest {
  final Uint8List bytes;
  final int targetBytes;

  const ImageFitRequest(this.bytes, this.targetBytes);
}

class ImageFitResult {
  final Uint8List bytes;
  final String mimeType;
  final String extension;
  final int width;
  final int height;
  final bool animated;

  const ImageFitResult({
    required this.bytes,
    required this.mimeType,
    required this.extension,
    required this.width,
    required this.height,
    required this.animated,
  });
}

Future<ImageFitResult?> fitImage(Uint8List bytes, int targetBytes) =>
    compute(fitImageSync, ImageFitRequest(bytes, targetBytes));

ImageFitResult? fitImageSync(ImageFitRequest request) {
  final decoder = img.findDecoderForData(request.bytes);
  if (decoder == null) return null;
  final decoded = decoder.decode(request.bytes);
  if (decoded == null) return null;
  final target = (request.targetBytes * fitSafetyMargin).floor();

  if (decoded.numFrames > 1) return _fitAnimated(decoded, target);

  final source = img.bakeOrientation(decoded)..exif = img.ExifData();
  final hasAlpha = _usesAlpha(source);
  final steps = hasAlpha
      ? imageLadderLossless(width: source.width, height: source.height)
      : imageLadder(width: source.width, height: source.height);

  ImageFitResult? best;
  double? lastScale;
  img.Image? scaled;
  for (final step in steps) {
    if (step.scale != lastScale) {
      scaled = step.scale == 1
          ? source
          : img.copyResize(
              source,
              width: (source.width * step.scale).round(),
              height: (source.height * step.scale).round(),
              interpolation: img.Interpolation.average,
            );
      lastScale = step.scale;
    }
    final current = scaled!;
    final out = hasAlpha
        ? img.encodePng(current, level: 9)
        : img.encodeJpg(
            current.numChannels == 4
                ? current.convert(numChannels: 3)
                : current,
            quality: step.quality,
            chroma: step.quality >= 90
                ? img.JpegChroma.yuv444
                : img.JpegChroma.yuv420,
          );
    best = ImageFitResult(
      bytes: out,
      mimeType: hasAlpha ? 'image/png' : 'image/jpeg',
      extension: hasAlpha ? 'png' : 'jpg',
      width: current.width,
      height: current.height,
      animated: false,
    );
    if (out.length <= target) return best;
  }
  return best != null && best.bytes.length <= request.targetBytes ? best : null;
}

bool _usesAlpha(img.Image image) {
  if (!image.hasAlpha) return false;
  final max = image.maxChannelValue;
  for (final p in image) {
    if (p.a < max) return true;
  }
  return false;
}

ImageFitResult? _fitAnimated(img.Image animation, int target) {
  final steps = imageLadder(
    width: animation.width,
    height: animation.height,
    animated: true,
  );
  final frames = animation.frames;
  ImageFitResult? best;
  for (final step in steps) {
    final width = (animation.width * step.scale).round();
    final height = (animation.height * step.scale).round();
    img.Image? out;
    var carried = 0;
    for (var i = 0; i < frames.length; i++) {
      final duration = frames[i].frameDuration;
      if (i % step.frameStep != 0) {
        carried += duration;
        continue;
      }
      final rgba = frames[i].convert(numChannels: 4, noAnimation: true);
      final resized = step.scale == 1
          ? rgba
          : img.copyResize(
              rgba,
              width: width,
              height: height,
              interpolation: img.Interpolation.average,
            );
      resized.frameDuration = duration + carried;
      carried = 0;
      if (out == null) {
        out = resized;
      } else {
        out.addFrame(resized);
      }
    }
    if (out == null) continue;
    if (carried > 0) out.frames.last.frameDuration += carried;
    final encoded = img.encodeGif(out, samplingFactor: 20);
    best = ImageFitResult(
      bytes: encoded,
      mimeType: 'image/gif',
      extension: 'gif',
      width: width,
      height: height,
      animated: true,
    );
    if (encoded.length <= target) return best;
  }
  return null;
}
