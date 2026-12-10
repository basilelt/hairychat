import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'native.dart';

class AudioDecodeException implements Exception {
  AudioDecodeException(this.message);
  final String message;

  @override
  String toString() => 'AudioDecodeException: $message';
}

const int kWhisperSampleRate = 16000;
const int kMaxAudioSamples = kWhisperSampleRate * 3600;

bool _isOgg(Uint8List b) =>
    b.length > 4 &&
    b[0] == 0x4f &&
    b[1] == 0x67 &&
    b[2] == 0x67 &&
    b[3] == 0x53;

bool _isWav(Uint8List b) =>
    b.length > 12 &&
    String.fromCharCodes(b.sublist(0, 4)) == 'RIFF' &&
    String.fromCharCodes(b.sublist(8, 12)) == 'WAVE';

/// Decodes Ogg Opus, PCM WAV or whatever the platform (or, on Linux, an
/// `ffmpeg` executable) can read into 16 kHz mono float samples.
Float32List decodeToPcm16kMono(Uint8List bytes, {required String tempDir}) {
  if (bytes.isEmpty) throw AudioDecodeException('empty audio');
  final native = HairyWhisperNative.instance;
  if (_isOgg(bytes)) {
    final out = _decodeOgg(native, bytes);
    if (out != null) return out;
  } else if (_isWav(bytes)) {
    final out = _decodeWav(bytes);
    if (out != null) return out;
  }
  final file = File(
    '$tempDir/hairy_whisper_${DateTime.now().microsecondsSinceEpoch}.bin',
  );
  file.writeAsBytesSync(bytes, flush: true);
  try {
    final out = _decodePlatform(native, file.path);
    if (out != null) return out;
    if (Platform.isLinux || Platform.isMacOS || Platform.isWindows) {
      final ff = _decodeFfmpeg(file.path);
      if (ff != null) return ff;
    }
    throw AudioDecodeException('unsupported audio format');
  } finally {
    try {
      file.deleteSync();
    } catch (_) {}
  }
}

Float32List? _decodeOgg(HairyWhisperNative native, Uint8List bytes) {
  final data = malloc<Uint8>(bytes.length);
  final out = malloc<Pointer<Float>>();
  final count = malloc<IntPtr>();
  try {
    data.asTypedList(bytes.length).setAll(0, bytes);
    final rc = native.decodeOggOpus(data, bytes.length, out, count);
    if (rc != hwOk) return null;
    return _takeFloats(native, out.value, count.value);
  } finally {
    malloc.free(data);
    malloc.free(out);
    malloc.free(count);
  }
}

Float32List? _decodePlatform(HairyWhisperNative native, String path) {
  final cPath = path.toNativeUtf8();
  final out = malloc<Pointer<Float>>();
  final count = malloc<IntPtr>();
  try {
    final rc = native.decodePlatform(cPath, out, count);
    if (rc != hwOk) return null;
    return _takeFloats(native, out.value, count.value);
  } finally {
    malloc.free(cPath);
    malloc.free(out);
    malloc.free(count);
  }
}

Float32List _takeFloats(
  HairyWhisperNative native,
  Pointer<Float> ptr,
  int count,
) {
  try {
    return Float32List.fromList(ptr.asTypedList(count));
  } finally {
    native.free(ptr.cast());
  }
}

Float32List? _decodeFfmpeg(String path) {
  try {
    final result = Process.runSync('ffmpeg', [
      '-v',
      'error',
      '-nostdin',
      '-i',
      path,
      '-f',
      'f32le',
      '-ac',
      '1',
      '-ar',
      '$kWhisperSampleRate',
      '-',
    ], stdoutEncoding: null);
    if (result.exitCode != 0) return null;
    final raw = result.stdout as List<int>;
    if (raw.length < 4 || raw.length ~/ 4 > kMaxAudioSamples) return null;
    final bytes = Uint8List.fromList(raw);
    return bytes.buffer.asFloat32List(0, bytes.length ~/ 4);
  } on ProcessException {
    return null;
  }
}

Float32List? _decodeWav(Uint8List b) {
  final d = ByteData.sublistView(b);
  var pos = 12;
  int? format, channels, rate, bits;
  while (pos + 8 <= b.length) {
    final id = String.fromCharCodes(b.sublist(pos, pos + 4));
    var size = d.getUint32(pos + 4, Endian.little);
    final body = pos + 8;
    if (id == 'fmt ' && body + 16 <= b.length) {
      format = d.getUint16(body, Endian.little);
      channels = d.getUint16(body + 2, Endian.little);
      rate = d.getUint32(body + 4, Endian.little);
      bits = d.getUint16(body + 14, Endian.little);
    } else if (id == 'data') {
      if (format != 1 || bits != 16 || channels == null || rate == null) {
        return null;
      }
      if (channels < 1 || rate < 8000 || body + size > b.length) {
        size = b.length - body;
      }
      final frames = size ~/ (2 * channels);
      final mono = Float32List(frames);
      for (var f = 0; f < frames; f++) {
        var sum = 0;
        for (var c = 0; c < channels; c++) {
          sum += d.getInt16(body + (f * channels + c) * 2, Endian.little);
        }
        mono[f] = sum / channels / 32768.0;
      }
      return resampleLinear(mono, rate, kWhisperSampleRate);
    }
    pos = body + size + (size & 1);
  }
  return null;
}

Float32List resampleLinear(Float32List input, int from, int to) {
  if (from == to || input.isEmpty) return input;
  final ratio = from / to;
  final n = (input.length / ratio).floor();
  final out = Float32List(n);
  for (var i = 0; i < n; i++) {
    final pos = i * ratio;
    final i0 = pos.floor();
    final i1 = i0 + 1 < input.length ? i0 + 1 : i0;
    final frac = pos - i0;
    out[i] = input[i0] * (1 - frac) + input[i1] * frac;
  }
  return out;
}
