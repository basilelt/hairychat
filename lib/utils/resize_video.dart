// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:light_compressor_v2/light_compressor_v2.dart';
import 'package:matrix/matrix.dart';
import 'package:mime/mime.dart';

/// WebM video and audio share the EBML magic number, which `mime` maps to
/// `audio/weba`; bridges then refuse an `m.video` with an audio mimetype.
String videoMimeType(String? declared, String name, Uint8List bytes) {
  for (final candidate in [
    declared,
    lookupMimeType(name),
    lookupMimeType('', headerBytes: bytes),
  ]) {
    if (candidate == null) continue;
    if (candidate.startsWith('video/')) return candidate;
    if (candidate == 'audio/weba' || candidate == 'audio/webm') {
      return 'video/webm';
    }
  }
  return 'video/mp4';
}

extension ResizeImage on XFile {
  Future<MatrixVideoFile> getVideoInfo({bool compress = true}) async {
    MediaInfo? mediaInfo;
    String? destinationPath;
    try {
      if (PlatformInfos.isMobile || PlatformInfos.isMacOS) {
        if (compress) {
          final result = await LightCompressor().compressVideo(
            path: path,
            videoQuality: VideoQuality.medium,
            android: AndroidConfig(isSharedStorage: false),
            ios: IOSConfig(saveInGallery: false),
            video: Video(videoName: name, targetSizeMb: 5),
          );
          if (result is OnFailure) {
            Logs().e('Failed to compress video!', result);
          }
          if (result is OnSuccess) {
            destinationPath = result.destinationPath;
          }
        }
        mediaInfo = await LightCompressor().getMediaInfo(
          destinationPath ?? path,
        );
      }
    } catch (e, s) {
      Logs().w('Error while fetching video media info', e, s);
    }

    final bytes = destinationPath != null
        ? await XFile(destinationPath).readAsBytes()
        : await readAsBytes();
    return MatrixVideoFile(
      bytes: bytes,
      name: name,
      mimeType: videoMimeType(
        destinationPath != null ? lookupMimeType(destinationPath) : mimeType,
        destinationPath ?? name,
        bytes,
      ),
      width: mediaInfo?.width,
      height: mediaInfo?.height,
      duration: mediaInfo?.duration?.inMilliseconds,
    );
  }

  Future<MatrixImageFile?> getVideoThumbnail() async {
    if (!PlatformInfos.isMobile) return null;

    try {
      final thumbnailPath = await LightCompressor().getVideoThumbnail(path);
      final bytes = await XFile(thumbnailPath).readAsBytes();
      return MatrixImageFile(bytes: bytes, name: name);
    } catch (e, s) {
      Logs().w('Error while compressing video', e, s);
    }
    return null;
  }
}
