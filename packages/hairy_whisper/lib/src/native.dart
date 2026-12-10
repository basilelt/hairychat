import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

final class HwModel extends Opaque {}

typedef HwVersionC = Pointer<Utf8> Function();
typedef HwLoadC = Pointer<HwModel> Function(Pointer<Utf8>);
typedef HwLoadD = Pointer<HwModel> Function(Pointer<Utf8>);
typedef HwModelFreeC = Void Function(Pointer<HwModel>);
typedef HwModelFreeD = void Function(Pointer<HwModel>);
typedef HwDecodeOggC =
    Int32 Function(
      Pointer<Uint8>,
      IntPtr,
      Pointer<Pointer<Float>>,
      Pointer<IntPtr>,
    );
typedef HwDecodeOggD =
    int Function(Pointer<Uint8>, int, Pointer<Pointer<Float>>, Pointer<IntPtr>);
typedef HwDecodePlatformC =
    Int32 Function(Pointer<Utf8>, Pointer<Pointer<Float>>, Pointer<IntPtr>);
typedef HwDecodePlatformD =
    int Function(Pointer<Utf8>, Pointer<Pointer<Float>>, Pointer<IntPtr>);
typedef HwTranscribeC =
    Int32 Function(
      Pointer<HwModel>,
      Pointer<Float>,
      IntPtr,
      Pointer<Utf8>,
      Int32,
      Int32,
      Pointer<Int32>,
      Pointer<Int32>,
      Pointer<Pointer<Utf8>>,
      Pointer<Utf8>,
    );
typedef HwTranscribeD =
    int Function(
      Pointer<HwModel>,
      Pointer<Float>,
      int,
      Pointer<Utf8>,
      int,
      int,
      Pointer<Int32>,
      Pointer<Int32>,
      Pointer<Pointer<Utf8>>,
      Pointer<Utf8>,
    );
typedef HwFreeC = Void Function(Pointer<Void>);
typedef HwFreeD = void Function(Pointer<Void>);

const int hwOk = 0;
const int hwErrArgs = -1;
const int hwErrModel = -2;
const int hwErrDecode = -3;
const int hwErrUnsupported = -4;
const int hwErrCancelled = -5;
const int hwErrInference = -6;
const int hwErrMemory = -7;

class HairyWhisperNative {
  HairyWhisperNative._(DynamicLibrary lib)
    : version = lib.lookupFunction<HwVersionC, HwVersionC>('hw_version'),
      modelLoad = lib.lookupFunction<HwLoadC, HwLoadD>('hw_model_load'),
      modelFree = lib.lookupFunction<HwModelFreeC, HwModelFreeD>(
        'hw_model_free',
      ),
      decodeOggOpus = lib.lookupFunction<HwDecodeOggC, HwDecodeOggD>(
        'hw_decode_ogg_opus',
      ),
      decodePlatform = lib.lookupFunction<HwDecodePlatformC, HwDecodePlatformD>(
        'hw_decode_platform',
      ),
      transcribe = lib.lookupFunction<HwTranscribeC, HwTranscribeD>(
        'hw_transcribe',
      ),
      free = lib.lookupFunction<HwFreeC, HwFreeD>('hw_free');

  final HwVersionC version;
  final HwLoadD modelLoad;
  final HwModelFreeD modelFree;
  final HwDecodeOggD decodeOggOpus;
  final HwDecodePlatformD decodePlatform;
  final HwTranscribeD transcribe;
  final HwFreeD free;

  static HairyWhisperNative? _instance;

  static HairyWhisperNative get instance =>
      _instance ??= HairyWhisperNative._(_open());

  static DynamicLibrary _open() {
    final override = Platform.environment['HAIRY_WHISPER_LIB'];
    if (override != null && override.isNotEmpty) {
      return DynamicLibrary.open(override);
    }
    if (Platform.isAndroid || Platform.isLinux) {
      return DynamicLibrary.open('libhairy_whisper.so');
    }
    if (Platform.isIOS || Platform.isMacOS) return DynamicLibrary.process();
    throw UnsupportedError('Local transcription is not available here');
  }
}
