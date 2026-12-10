// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hairy_whisper/hairy_whisper.dart';

void main() {
  final libPath = Platform.environment['HAIRY_WHISPER_LIB'];
  final hasNative = libPath != null && File(libPath).existsSync();
  final modelPath = Platform.environment['HAIRY_WHISPER_MODEL'];
  final audioPath = Platform.environment['HAIRY_WHISPER_AUDIO'];
  final expected = Platform.environment['HAIRY_WHISPER_EXPECT'];
  final tmp = Directory.systemTemp.path;

  group('helpers', () {
    test('audio context trims the 30 s window for short clips only', () {
      expect(audioContextFor(16000 * 3), lessThan(400));
      expect(audioContextFor(16000 * 3) % 64, 0);
      expect(audioContextFor(16000 * 20), lessThan(1500));
      expect(audioContextFor(16000 * 28), 0);
      expect(audioContextFor(16000 * 120), 0);
    });

    test('thread count stays between 2 and 4', () {
      expect(defaultWhisperThreads(1), 2);
      expect(defaultWhisperThreads(6), 3);
      expect(defaultWhisperThreads(16), 4);
    });

    test('speech energy detection ignores silence and keeps tones', () {
      expect(hasSpeechEnergy(Float32List(16000 * 3)), isFalse);
      final quiet = Float32List(16000 * 3)..fillRange(0, 16000 * 3, 0.0005);
      expect(hasSpeechEnergy(quiet), isFalse);
      final tone = Float32List.fromList([
        for (var i = 0; i < 16000 * 2; i++) 0.3 * math.sin(i * 0.1),
      ]);
      expect(hasSpeechEnergy(tone), isTrue);
    });
  });

  group('engine isolate', () {
    test('a missing model is reported as an error', () async {
      final engine = WhisperEngine(idleTimeout: const Duration(seconds: 1));
      final audio = File(
        'test/transcription/fixtures/tone_1500ms.ogg',
      ).readAsBytesSync();
      final job = engine.transcribe(
        modelPath: '$tmp/does-not-exist.bin',
        audio: audio,
        tempDir: tmp,
      );
      await expectLater(job.result, throwsA(isA<WhisperException>()));
      await engine.dispose();
    }, skip: !hasNative);

    test(
      'cancelling before the worker starts never produces a result',
      () async {
        final engine = WhisperEngine(idleTimeout: const Duration(seconds: 1));
        final job = engine.transcribe(
          modelPath: '$tmp/does-not-exist.bin',
          audio: Uint8List(10),
          tempDir: tmp,
        );
        job.cancel();
        await expectLater(job.result, throwsA(isA<WhisperCancelled>()));
        await engine.dispose();
      },
      skip: !hasNative,
    );

    test('undecodable audio is reported before the model is touched', () async {
      final engine = WhisperEngine(idleTimeout: const Duration(seconds: 1));
      final job = engine.transcribe(
        modelPath: '$tmp/does-not-exist.bin',
        audio: Uint8List.fromList(List.filled(2000, 7)),
        tempDir: tmp,
      );
      await expectLater(
        job.result,
        throwsA(
          isA<WhisperException>().having(
            (e) => e.message,
            'message',
            contains('audio'),
          ),
        ),
      );
      await engine.dispose();
    }, skip: !hasNative);
  });

  group('real model', () {
    test(
      'transcribes the given audio',
      () async {
        final engine = WhisperEngine();
        final job = engine.transcribe(
          modelPath: modelPath!,
          audio: File(audioPath!).readAsBytesSync(),
          tempDir: tmp,
        );
        final progress = <double>[];
        job.progress.listen(progress.add);
        final result = await job.result;
        expect(result.text.toLowerCase(), contains(expected!.toLowerCase()));
        expect(result.audioDuration.inMilliseconds, greaterThan(500));
        await engine.dispose();
      },
      skip:
          !hasNative ||
          modelPath == null ||
          audioPath == null ||
          expected == null,
    );
  });
}
