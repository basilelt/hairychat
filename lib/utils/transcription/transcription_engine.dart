// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

class EngineResult {
  const EngineResult({
    required this.text,
    required this.language,
    required this.audioDuration,
  });

  final String text;
  final String language;
  final Duration audioDuration;
}

class EngineCancelled implements Exception {}

class EngineFailure implements Exception {
  EngineFailure(this.message);
  final String message;

  @override
  String toString() => 'EngineFailure: $message';
}

abstract class TranscriptionRun {
  Future<EngineResult> get result;
  Stream<double> get progress;
  void cancel();
}

abstract class TranscriptionEngine {
  bool get isSupported;

  TranscriptionRun start({
    required String modelPath,
    required Uint8List audio,
    String? language,
  });

  Future<void> dispose();
}
