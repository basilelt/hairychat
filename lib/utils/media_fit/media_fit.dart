// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:math' as math;

import 'package:cross_file/cross_file.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_file_extension.dart';
import 'package:fluffychat/utils/media_fit/fit_math.dart';
import 'package:fluffychat/utils/media_fit/image_fitter.dart';
import 'package:fluffychat/utils/media_fit/video_fitter.dart';
import 'package:matrix/matrix.dart';
import 'package:mime/mime.dart';

int get configuredFitTargetBytes =>
    fitTargetBytes(AppSettings.fitTargetMb.value);

class FitInfo {
  final FitKind kind;
  final int originalBytes;
  final bool needsFit;
  final bool supported;
  final bool tooLong;
  final int? estimatedBytes;
  final VideoProbe? probe;

  const FitInfo({
    required this.kind,
    required this.originalBytes,
    required this.needsFit,
    required this.supported,
    this.tooLong = false,
    this.estimatedBytes,
    this.probe,
  });
}

Future<FitInfo> describeFit(XFile file, int targetBytes) async {
  final mimeType = file.mimeType ?? lookupMimeType(file.name);
  final kind = fitKindOf(mimeType);
  final size = await file.length();
  final needs = shouldFit(
    enabled: true,
    targetBytes: targetBytes,
    sizeBytes: size,
    kind: kind,
  );
  if (kind == FitKind.video) {
    final engine = await VideoFitEngine.detect();
    final hasPath = file.path.isNotEmpty && await File(file.path).exists();
    if (engine == null || !hasPath) {
      return FitInfo(
        kind: kind,
        originalBytes: size,
        needsFit: needs,
        supported: false,
      );
    }
    if (!needs) {
      return FitInfo(
        kind: kind,
        originalBytes: size,
        needsFit: false,
        supported: true,
      );
    }
    final probe = await engine.probe(file.path);
    final plan = probe == null
        ? null
        : planVideo(
            width: probe.width,
            height: probe.height,
            durationSeconds: probe.durationSeconds,
            targetBytes: targetBytes,
            hasAudio: probe.hasAudio,
          );
    return FitInfo(
      kind: kind,
      originalBytes: size,
      needsFit: true,
      supported: probe != null,
      tooLong: plan?.tooLong ?? false,
      estimatedBytes: plan == null
          ? null
          : estimateVideoBytes(
              originalBytes: size,
              plan: plan,
              durationSeconds: probe!.durationSeconds,
              hasAudio: probe.hasAudio,
            ),
      probe: probe,
    );
  }
  return FitInfo(
    kind: kind,
    originalBytes: size,
    needsFit: needs,
    supported: kind == FitKind.image,
    estimatedBytes: needs
        ? math.min(size, (targetBytes * fitSafetyMargin).floor())
        : null,
  );
}

class FitPrepared {
  final MatrixFile file;
  final MatrixImageFile? thumbnail;
  final bool fitted;
  final bool stillTooBig;

  const FitPrepared({
    required this.file,
    this.thumbnail,
    this.fitted = false,
    this.stillTooBig = false,
  });
}

String _renamed(String name, String extension) {
  final dot = name.lastIndexOf('.');
  final base = dot > 0 ? name.substring(0, dot) : name;
  return '$base.$extension';
}

Future<FitPrepared> prepareFitted({
  required XFile xfile,
  required FitInfo info,
  required int targetBytes,
  required void Function(double fraction) onProgress,
  required FitCancelToken cancel,
}) async {
  final mimeType = xfile.mimeType ?? lookupMimeType(xfile.name);
  if (info.kind == FitKind.image) {
    final bytes = await xfile.readAsBytes();
    final result = await fitImage(bytes, targetBytes);
    cancel.throwIfCancelled();
    if (result == null) {
      return FitPrepared(
        file: MatrixFile(
          bytes: bytes,
          name: xfile.name,
          mimeType: mimeType,
        ).detectFileType,
        stillTooBig: true,
      );
    }
    return FitPrepared(
      file: MatrixImageFile(
        bytes: result.bytes,
        name: _renamed(xfile.name, result.extension),
        mimeType: result.mimeType,
        width: result.width,
        height: result.height,
      ),
      fitted: true,
    );
  }

  final engine = await VideoFitEngine.detect();
  final probe = info.probe;
  if (engine == null || probe == null) {
    return FitPrepared(
      file: MatrixFile(
        bytes: await xfile.readAsBytes(),
        name: xfile.name,
        mimeType: mimeType,
      ).detectFileType,
      stillTooBig: true,
    );
  }
  final outcome = await fitVideo(
    engine: engine,
    inputPath: xfile.path,
    source: probe,
    targetBytes: targetBytes,
    onProgress: onProgress,
    cancel: cancel,
  );
  if (outcome == null) {
    return FitPrepared(
      file: MatrixFile(
        bytes: await xfile.readAsBytes(),
        name: xfile.name,
        mimeType: mimeType,
      ).detectFileType,
      stillTooBig: true,
    );
  }
  try {
    final thumbBytes = await engine.thumbnail(
      outcome.path,
      outcome.workDir.path,
    );
    return FitPrepared(
      file: MatrixVideoFile(
        bytes: await File(outcome.path).readAsBytes(),
        name: _renamed(xfile.name, 'mp4'),
        mimeType: 'video/mp4',
        width: outcome.plan.width,
        height: outcome.plan.height,
        duration: (probe.durationSeconds * 1000).round(),
      ),
      thumbnail: thumbBytes == null
          ? null
          : MatrixImageFile(
              bytes: thumbBytes,
              name: _renamed(xfile.name, 'jpg'),
            ),
      fitted: true,
      stillTooBig: !outcome.fits,
    );
  } finally {
    await disposeFitOutcome(outcome);
  }
}
