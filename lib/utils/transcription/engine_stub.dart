// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:fluffychat/utils/transcription/transcription_engine.dart';

TranscriptionEngine createNativeEngine(String tempDir) => _UnsupportedEngine();

class _UnsupportedEngine implements TranscriptionEngine {
  @override
  bool get isSupported => false;

  @override
  TranscriptionRun start({
    required String modelPath,
    required Uint8List audio,
    String? language,
  }) => throw UnsupportedError('Local transcription is not available');

  @override
  Future<void> dispose() async {}
}
