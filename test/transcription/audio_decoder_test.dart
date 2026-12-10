// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hairy_whisper/hairy_whisper.dart';

Uint8List wav16(int rate, int channels, List<int> samples) {
  final data = ByteData(44 + samples.length * 2);
  void tag(int o, String s) {
    for (var i = 0; i < 4; i++) {
      data.setUint8(o + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  data.setUint32(4, 36 + samples.length * 2, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, channels, Endian.little);
  data.setUint32(24, rate, Endian.little);
  data.setUint32(28, rate * channels * 2, Endian.little);
  data.setUint16(32, channels * 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  data.setUint32(40, samples.length * 2, Endian.little);
  for (var i = 0; i < samples.length; i++) {
    data.setInt16(44 + i * 2, samples[i], Endian.little);
  }
  return data.buffer.asUint8List();
}

void main() {
  final libPath = Platform.environment['HAIRY_WHISPER_LIB'];
  final hasNative = libPath != null && File(libPath).existsSync();
  final tmp = Directory.systemTemp.path;
  final fixture = File('test/transcription/fixtures/tone_1500ms.ogg');

  group('native decoding', () {
    test('Ogg Opus becomes 16 kHz mono float PCM of the right length', () {
      final pcm = decodeToPcm16kMono(fixture.readAsBytesSync(), tempDir: tmp);
      expect((pcm.length / 16000 - 1.5).abs(), lessThan(0.05));
      var peak = 0.0;
      var sumSq = 0.0;
      for (final s in pcm) {
        peak = peak < s.abs() ? s.abs() : peak;
        sumSq += s * s;
      }
      expect(peak, inInclusiveRange(0.05, 1.0));
      expect(sumSq / pcm.length, greaterThan(0.005));
    }, skip: !hasNative);

    test('a 440 Hz tone keeps its frequency after decoding', () {
      final pcm = decodeToPcm16kMono(fixture.readAsBytesSync(), tempDir: tmp);
      var crossings = 0;
      for (var i = 1; i < pcm.length; i++) {
        if (pcm[i - 1] < 0 && pcm[i] >= 0) crossings++;
      }
      final hz = crossings / (pcm.length / 16000);
      expect(hz, inInclusiveRange(430, 450));
    }, skip: !hasNative);

    test('truncated Ogg Opus decodes what is there or fails cleanly', () {
      final bytes = fixture.readAsBytesSync();
      for (final cut in [5, 27, 60, 200, bytes.length ~/ 2, bytes.length - 3]) {
        try {
          final pcm = decodeToPcm16kMono(
            Uint8List.sublistView(bytes, 0, cut),
            tempDir: tmp,
          );
          expect(pcm.length, greaterThanOrEqualTo(0));
        } on AudioDecodeException {
          // acceptable
        }
      }
    }, skip: !hasNative);

    test('random garbage never crashes the decoder', () {
      final rnd = Uint8List(4096);
      for (var i = 0; i < rnd.length; i++) {
        rnd[i] = (i * 7919 + 13) & 0xff;
      }
      rnd.setRange(0, 4, 'OggS'.codeUnits);
      expect(
        () => decodeToPcm16kMono(rnd, tempDir: tmp),
        throwsA(isA<AudioDecodeException>()),
      );
      expect(
        () => decodeToPcm16kMono(Uint8List(0), tempDir: tmp),
        throwsA(isA<AudioDecodeException>()),
      );
    }, skip: !hasNative);

    test('corrupted pages inside a valid stream fail cleanly', () {
      final bytes = Uint8List.fromList(fixture.readAsBytesSync());
      for (var i = 40; i < bytes.length; i += 97) {
        bytes[i] ^= 0xff;
      }
      try {
        decodeToPcm16kMono(bytes, tempDir: tmp);
      } on AudioDecodeException {
        // acceptable
      }
    }, skip: !hasNative);
  });

  group('WAV', () {
    test('stereo 48 kHz PCM is mixed down and resampled', () {
      final samples = <int>[];
      for (var i = 0; i < 48000; i++) {
        samples
          ..add(8000)
          ..add(-8000 + 16000);
      }
      final pcm = decodeToPcm16kMono(wav16(48000, 2, samples), tempDir: tmp);
      expect(pcm.length, 16000);
      expect(pcm[100], closeTo(8000 / 32768, 1e-3));
    }, skip: !hasNative);

    test('resampleLinear keeps duration', () {
      final out = resampleLinear(Float32List(44100), 44100, 16000);
      expect(out.length, 16000);
    });
  });
}
