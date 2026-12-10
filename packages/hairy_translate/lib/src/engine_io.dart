import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'bindings.dart' as bt;
import 'engine.dart';

const _htmlFlag = 1;
const _maxLoadedModels = 4;

final class _Cmd {
  _Cmd(this.id, this.op, this.args);
  final int id;
  final String op;
  final List<Object?> args;
}

final class _Reply {
  _Reply(this.id, this.value, this.error);
  final int id;
  final Object? value;
  final String? error;
}

Future<TranslationEngine?> startEngine() => IoEngine.start();

class IoEngine implements TranslationEngine {
  IoEngine._(this._commands, this._replies, this._isolate);

  final SendPort _commands;
  final ReceivePort _replies;
  final Isolate _isolate;
  final _pending = <int, Completer<Object?>>{};
  var _nextId = 0;
  var _closed = false;

  static Future<IoEngine?> start() async {
    try {
      final replies = ReceivePort();
      final isolate = await Isolate.spawn(_entry, replies.sendPort);
      final iterator = StreamIterator(replies);
      await iterator.moveNext();
      final commands = iterator.current as SendPort;
      final engine = IoEngine._(commands, replies, isolate);
      unawaited(engine._listen(iterator));
      await engine._call('init', const []);
      return engine;
    } catch (_) {
      return null;
    }
  }

  Future<void> _listen(StreamIterator<Object?> iterator) async {
    while (await iterator.moveNext()) {
      final reply = iterator.current as _Reply;
      final completer = _pending.remove(reply.id);
      if (completer == null) continue;
      if (reply.error != null) {
        completer.completeError(EngineException(reply.error!));
      } else {
        completer.complete(reply.value);
      }
    }
  }

  Future<Object?> _call(String op, List<Object?> args) {
    if (_closed) return Future.error(EngineException('engine closed'));
    final id = _nextId++;
    final completer = Completer<Object?>();
    _pending[id] = completer;
    _commands.send(_Cmd(id, op, args));
    return completer.future;
  }

  @override
  Future<void> loadLanguageIdentifier(String path) => _call('loadLid', [path]);

  @override
  Future<List<LanguageGuess>> detect(String text, {int k = 3}) async {
    final raw = await _call('detect', [text, k]) as String;
    return [
      for (final line in raw.split('\n'))
        if (line.contains('\t'))
          LanguageGuess(
            line.split('\t').first,
            double.tryParse(line.split('\t').last) ?? 0,
          ),
    ];
  }

  @override
  Future<List<String>> translate(
    List<EngineModel> chain,
    List<String> texts, {
    bool html = false,
  }) async {
    final out = await _call('translate', [
      [for (final m in chain) m.key],
      [for (final m in chain) m.directory],
      [for (final m in chain) m.configYaml],
      texts,
      html,
    ]);
    return List<String>.from(out as List);
  }

  @override
  Future<void> unloadModels() => _call('unload', const []);

  @override
  Future<String> version() async => await _call('version', const []) as String;

  @override
  Future<void> dispose() async {
    if (_closed) return;
    try {
      await _call('dispose', const []);
    } catch (_) {}
    _closed = true;
    _replies.close();
    _isolate.kill(priority: Isolate.beforeNextEvent);
  }
}

void _entry(SendPort main) {
  final port = ReceivePort();
  main.send(port.sendPort);
  final worker = _Worker();
  port.listen((message) {
    final cmd = message as _Cmd;
    try {
      main.send(_Reply(cmd.id, worker.handle(cmd), null));
    } on EngineException catch (e) {
      main.send(_Reply(cmd.id, null, e.message));
    } catch (e) {
      main.send(_Reply(cmd.id, null, e.toString()));
    }
    if (cmd.op == 'dispose') port.close();
  });
}

class _Worker {
  bt.BtService? _service;
  bt.BtLid? _lid;
  final _models = <String, bt.BtModel>{};

  Object? handle(_Cmd cmd) {
    switch (cmd.op) {
      case 'init':
        final out = calloc<bt.BtService>();
        final error = calloc<Pointer<Utf8>>();
        try {
          _check(bt.btServiceCreate(0, out, error), error);
          _service = out.value;
        } finally {
          calloc.free(out);
          calloc.free(error);
        }
        return null;
      case 'version':
        return bt.btVersion().toDartString();
      case 'loadLid':
        _loadLid(cmd.args[0] as String);
        return null;
      case 'detect':
        return _detect(cmd.args[0] as String, cmd.args[1] as int);
      case 'translate':
        return _translate(
          cmd.args[0] as List,
          cmd.args[1] as List,
          cmd.args[2] as List,
          List<String>.from(cmd.args[3] as List),
          cmd.args[4] as bool,
        );
      case 'unload':
        _unloadAll();
        return null;
      case 'dispose':
        _unloadAll();
        if (_lid != null) bt.btLidFree(_lid!);
        _lid = null;
        if (_service != null) bt.btServiceFree(_service!);
        _service = null;
        return null;
    }
    throw EngineException('unknown op ${cmd.op}');
  }

  void _unloadAll() {
    for (final m in _models.values) {
      bt.btModelFree(m);
    }
    _models.clear();
  }

  void _check(int status, Pointer<Pointer<Utf8>> error) {
    if (status == 0) return;
    var message = 'engine error $status';
    if (error.value != nullptr) {
      message = error.value.toDartString();
      bt.btFreeString(error.value);
    }
    throw EngineException(message);
  }

  void _loadLid(String path) {
    if (_lid != null) return;
    final p = path.toNativeUtf8();
    final out = calloc<bt.BtLid>();
    final error = calloc<Pointer<Utf8>>();
    try {
      _check(bt.btLidLoad(p, out, error), error);
      _lid = out.value;
    } finally {
      calloc.free(p);
      calloc.free(out);
      calloc.free(error);
    }
  }

  String _detect(String text, int k) {
    final lid = _lid;
    if (lid == null) throw EngineException('language identifier not loaded');
    final t = text.toNativeUtf8();
    final out = calloc<Pointer<Utf8>>();
    final error = calloc<Pointer<Utf8>>();
    try {
      _check(bt.btLidDetect(lid, t, k, out, error), error);
      final result = out.value.toDartString();
      bt.btFreeString(out.value);
      return result;
    } finally {
      calloc.free(t);
      calloc.free(out);
      calloc.free(error);
    }
  }

  bt.BtModel _model(String key, String dir, String config) {
    final cached = _models.remove(key);
    if (cached != null) {
      _models[key] = cached;
      return cached;
    }
    while (_models.length >= _maxLoadedModels) {
      final oldest = _models.keys.first;
      bt.btModelFree(_models.remove(oldest)!);
    }
    final c = config.toNativeUtf8();
    final d = dir.toNativeUtf8();
    final out = calloc<bt.BtModel>();
    final error = calloc<Pointer<Utf8>>();
    try {
      _check(bt.btModelLoad(c, d, out, error), error);
      return _models[key] = out.value;
    } finally {
      calloc.free(c);
      calloc.free(d);
      calloc.free(out);
      calloc.free(error);
    }
  }

  List<String> _translate(
    List keys,
    List dirs,
    List configs,
    List<String> texts,
    bool html,
  ) {
    final service = _service;
    if (service == null) throw EngineException('engine not initialised');
    final models = [
      for (var i = 0; i < keys.length; i++)
        _model(keys[i] as String, dirs[i] as String, configs[i] as String),
    ];
    final input = calloc<Pointer<Utf8>>(texts.length);
    for (var i = 0; i < texts.length; i++) {
      input[i] = texts[i].toNativeUtf8();
    }
    final out = calloc<Pointer<Pointer<Utf8>>>();
    final error = calloc<Pointer<Utf8>>();
    try {
      _check(
        bt.btTranslate(
          service,
          models.first,
          models.length > 1 ? models[1] : nullptr,
          input,
          texts.length,
          html ? _htmlFlag : 0,
          out,
          error,
        ),
        error,
      );
      final result = [
        for (var i = 0; i < texts.length; i++) out.value[i].toDartString(),
      ];
      bt.btFreeStrings(out.value, texts.length);
      return result;
    } finally {
      for (var i = 0; i < texts.length; i++) {
        calloc.free(input[i]);
      }
      calloc.free(input);
      calloc.free(out);
      calloc.free(error);
    }
  }
}
