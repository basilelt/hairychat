import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'audio_decoder.dart';
import 'native.dart';

class WhisperException implements Exception {
  WhisperException(this.message);
  final String message;

  @override
  String toString() => 'WhisperException: $message';
}

class WhisperCancelled implements Exception {
  @override
  String toString() => 'WhisperCancelled';
}

class WhisperResult {
  const WhisperResult({
    required this.text,
    required this.language,
    required this.audioDuration,
    required this.decodeTime,
    required this.inferenceTime,
  });

  final String text;
  final String language;
  final Duration audioDuration;
  final Duration decodeTime;
  final Duration inferenceTime;

  double get realTimeFactor =>
      audioDuration.inMicroseconds == 0
          ? 0
          : inferenceTime.inMicroseconds / audioDuration.inMicroseconds;
}

class WhisperJob {
  WhisperJob._(this._cancel, this.progress, this.result);

  final void Function() _cancel;
  final Stream<double> progress;
  final Future<WhisperResult> result;

  void cancel() => _cancel();
}

/// Encoder positions needed for a clip. Whisper always pads to 30 seconds,
/// which makes short voice messages slow; this trims the padding while
/// keeping a safety margin.
int audioContextFor(int samples) {
  const maxWindow = 28 * kWhisperSampleRate;
  if (samples >= maxWindow) return 0;
  final needed = (samples / (kWhisperSampleRate / 50)).ceil() + 100;
  return math.min(1500, ((needed + 63) ~/ 64) * 64);
}

/// Cheap pre-check that skips digital silence, which Whisper would otherwise
/// turn into invented text.
bool hasSpeechEnergy(Float32List pcm) {
  const frame = kWhisperSampleRate ~/ 50;
  const threshold = 0.004;
  var loud = 0;
  var frames = 0;
  for (var i = 0; i + frame <= pcm.length; i += frame) {
    var sum = 0.0;
    for (var j = i; j < i + frame; j++) {
      sum += pcm[j] * pcm[j];
    }
    frames++;
    if (math.sqrt(sum / frame) > threshold) loud++;
  }
  return frames > 0 && loud / frames >= 0.02;
}

int defaultWhisperThreads(int cores) => math.max(2, math.min(4, cores ~/ 2));

class _Request {
  _Request({
    required this.id,
    required this.modelPath,
    required this.audio,
    required this.tempDir,
    required this.language,
    required this.threads,
    required this.flags,
  });

  final int id;
  final String modelPath;
  final TransferableTypedData audio;
  final String tempDir;
  final String? language;
  final int threads;
  final int flags;
}

class _Reply {
  _Reply.ok(this.id, WhisperResult this.value)
    : error = null,
      cancelled = false;
  _Reply.error(this.id, String this.error) : value = null, cancelled = false;
  _Reply.cancelled(this.id) : value = null, error = null, cancelled = true;

  final int id;
  final WhisperResult? value;
  final String? error;
  final bool cancelled;
}

class _Shutdown {
  const _Shutdown();
}

/// Runs transcriptions one after another on a background isolate. The model
/// stays loaded between jobs and is released once the engine has been idle for
/// [idleTimeout].
class WhisperEngine {
  WhisperEngine({this.idleTimeout = const Duration(seconds: 45)});

  final Duration idleTimeout;

  Isolate? _isolate;
  SendPort? _toWorker;
  ReceivePort? _fromWorker;
  Future<void>? _starting;
  Timer? _idleTimer;
  final Map<int, Completer<_Reply>> _pending = {};
  int _nextId = 0;

  Future<void> _ensureWorker() {
    if (_toWorker != null) return Future.value();
    return _starting ??= _start();
  }

  Future<void> _start() async {
    final from = ReceivePort();
    final ready = Completer<SendPort>();
    from.listen((message) {
      if (message is SendPort) {
        ready.complete(message);
      } else if (message is _Reply) {
        _pending.remove(message.id)?.complete(message);
      }
    });
    _fromWorker = from;
    _isolate = await Isolate.spawn(_workerMain, from.sendPort);
    _toWorker = await ready.future;
    _starting = null;
  }

  WhisperJob transcribe({
    required String modelPath,
    required Uint8List audio,
    required String tempDir,
    String? language,
    int? threads,
    Duration progressInterval = const Duration(milliseconds: 250),
  }) {
    final id = _nextId++;
    final flags = calloc<Int32>(2);
    final progress = StreamController<double>.broadcast();
    final reply = Completer<_Reply>();
    final result = Completer<WhisperResult>();
    _pending[id] = reply;
    _idleTimer?.cancel();
    var cancelled = false;
    var started = false;

    final timer = Timer.periodic(progressInterval, (_) {
      if (started && !progress.isClosed) {
        progress.add(flags[1].clamp(0, 100) / 100);
      }
    });

    final data = TransferableTypedData.fromList([audio]);
    () async {
      try {
        await _ensureWorker();
        if (cancelled) throw WhisperCancelled();
        started = true;
        _toWorker!.send(
          _Request(
            id: id,
            modelPath: modelPath,
            audio: data,
            tempDir: tempDir,
            language: language,
            threads: threads ?? defaultWhisperThreads(_cores),
            flags: flags.address,
          ),
        );
        final r = await reply.future;
        if (r.cancelled) throw WhisperCancelled();
        if (r.error != null) throw WhisperException(r.error!);
        result.complete(r.value);
      } catch (e, s) {
        _pending.remove(id);
        result.completeError(e, s);
      } finally {
        timer.cancel();
        await progress.close();
        calloc.free(flags);
        _scheduleIdle();
      }
    }();

    return WhisperJob._(
      () {
        cancelled = true;
        if (started) flags[0] = 1;
      },
      progress.stream,
      result.future,
    );
  }

  static final int _cores = Platform.numberOfProcessors;

  void _scheduleIdle() {
    _idleTimer?.cancel();
    if (_pending.isNotEmpty) return;
    _idleTimer = Timer(idleTimeout, () {
      if (_pending.isEmpty) unawaited(dispose());
    });
  }

  Future<void> dispose() async {
    _idleTimer?.cancel();
    final to = _toWorker;
    _toWorker = null;
    _starting = null;
    to?.send(const _Shutdown());
    final isolate = _isolate;
    _isolate = null;
    _fromWorker?.close();
    _fromWorker = null;
    isolate?.kill(priority: Isolate.beforeNextEvent);
  }
}

void _workerMain(SendPort toMain) {
  final port = ReceivePort();
  toMain.send(port.sendPort);
  final native = HairyWhisperNative.instance;
  Pointer<HwModel> model = nullptr;
  String? modelPath;

  void freeModel() {
    if (model != nullptr) native.modelFree(model);
    model = nullptr;
    modelPath = null;
  }

  port.listen((message) {
    if (message is _Shutdown) {
      freeModel();
      port.close();
      return;
    }
    if (message is! _Request) return;
    final flags = Pointer<Int32>.fromAddress(message.flags);
    if (flags[0] != 0) {
      toMain.send(_Reply.cancelled(message.id));
      return;
    }
    final sw = Stopwatch()..start();
    try {
      final bytes = message.audio.materialize().asUint8List();
      final pcm = decodeToPcm16kMono(bytes, tempDir: message.tempDir);
      final decodeTime = sw.elapsed;
      if (flags[0] != 0) {
        toMain.send(_Reply.cancelled(message.id));
        return;
      }
      if (pcm.length < kWhisperSampleRate ~/ 10 || !hasSpeechEnergy(pcm)) {
        toMain.send(
          _Reply.ok(
            message.id,
            WhisperResult(
              text: '',
              language: '',
              audioDuration: Duration(
                microseconds: pcm.length * 1000000 ~/ kWhisperSampleRate,
              ),
              decodeTime: decodeTime,
              inferenceTime: Duration.zero,
            ),
          ),
        );
        return;
      }
      if (modelPath != message.modelPath) {
        freeModel();
        final cPath = message.modelPath.toNativeUtf8();
        try {
          model = native.modelLoad(cPath);
        } finally {
          malloc.free(cPath);
        }
        if (model == nullptr) {
          toMain.send(_Reply.error(message.id, 'could not load model'));
          return;
        }
        modelPath = message.modelPath;
      }
      final samples = malloc<Float>(pcm.length);
      final lang =
          (message.language == null || message.language == 'auto')
              ? nullptr
              : message.language!.toNativeUtf8();
      final text = malloc<Pointer<Utf8>>();
      final detected = malloc<Uint8>(8);
      sw
        ..reset()
        ..start();
      try {
        samples.asTypedList(pcm.length).setAll(0, pcm);
        final rc = native.transcribe(
          model,
          samples,
          pcm.length,
          lang.cast(),
          message.threads,
          audioContextFor(pcm.length),
          flags,
          flags + 1,
          text,
          detected.cast(),
        );
        final inferTime = sw.elapsed;
        if (rc == hwErrCancelled) {
          toMain.send(_Reply.cancelled(message.id));
        } else if (rc != hwOk) {
          toMain.send(_Reply.error(message.id, 'inference failed ($rc)'));
        } else {
          final out = text.value.toDartString();
          native.free(text.value.cast());
          toMain.send(
            _Reply.ok(
              message.id,
              WhisperResult(
                text: out,
                language: detected.cast<Utf8>().toDartString(),
                audioDuration: Duration(
                  microseconds: pcm.length * 1000000 ~/ kWhisperSampleRate,
                ),
                decodeTime: decodeTime,
                inferenceTime: inferTime,
              ),
            ),
          );
        }
      } finally {
        malloc.free(samples);
        if (lang != nullptr) malloc.free(lang);
        malloc.free(text);
        malloc.free(detected);
      }
    } on AudioDecodeException catch (e) {
      toMain.send(_Reply.error(message.id, e.message));
    } catch (e) {
      toMain.send(_Reply.error(message.id, e.toString()));
    }
  });
}
