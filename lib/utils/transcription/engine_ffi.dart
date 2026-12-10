// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';

import 'package:fluffychat/utils/transcription/transcription_engine.dart';
import 'package:hairy_whisper/hairy_whisper.dart';

TranscriptionEngine createNativeEngine(String tempDir) =>
    _NativeEngine(tempDir);

class _NativeEngine implements TranscriptionEngine {
  _NativeEngine(this._tempDir);

  final String _tempDir;
  final WhisperEngine _engine = WhisperEngine();

  @override
  bool get isSupported =>
      Platform.isAndroid ||
      Platform.isIOS ||
      Platform.isMacOS ||
      Platform.isLinux;

  @override
  TranscriptionRun start({
    required String modelPath,
    required Uint8List audio,
    String? language,
  }) {
    final job = _engine.transcribe(
      modelPath: modelPath,
      audio: audio,
      tempDir: _tempDir,
      language: language,
    );
    return _Run(job);
  }

  @override
  Future<void> dispose() => _engine.dispose();
}

class _Run implements TranscriptionRun {
  _Run(this._job);

  final WhisperJob _job;

  @override
  late final Future<EngineResult> result = _job.result.then(
    (r) => EngineResult(
      text: r.text,
      language: r.language,
      audioDuration: r.audioDuration,
    ),
    onError: (Object e) {
      if (e is WhisperCancelled) throw EngineCancelled();
      throw EngineFailure(e.toString());
    },
  );

  @override
  Stream<double> get progress => _job.progress;

  @override
  void cancel() => _job.cancel();
}
