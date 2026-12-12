// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/platform_infos.dart';

Future<Uri?> saveFileRemembering({
  required String fileName,
  required Uint8List bytes,
  String mimeType = 'application/octet-stream',
  String? dialogTitle,
}) async {
  final remember = PlatformInfos.isDesktop;
  final lastDirectory = remember ? AppSettings.lastSaveDirectory.value : '';
  final uri = await FilePicker.saveFile(
    fileName: fileName,
    bytes: bytes,
    mimeType: mimeType,
    dialogTitle: dialogTitle,
    initialDirectory: lastDirectory.isEmpty ? null : lastDirectory,
  );
  final directory = remember ? saveDirectoryOf(uri) : null;
  if (directory != null) await AppSettings.lastSaveDirectory.setItem(directory);
  return uri;
}

String? saveDirectoryOf(Uri? uri) {
  if (uri == null) return null;
  final path = uri.hasScheme
      ? (uri.isScheme('file') ? uri.toFilePath() : null)
      : uri.path;
  if (path == null || path.isEmpty) return null;
  return File(path).parent.path;
}
