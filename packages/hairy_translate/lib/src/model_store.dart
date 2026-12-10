import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'catalog.dart';
import 'engine.dart';

class DownloadCancelled implements Exception {
  const DownloadCancelled();
}

class DownloadFailed implements Exception {
  DownloadFailed(this.message);
  final String message;

  @override
  String toString() => 'DownloadFailed: $message';
}

class CancelToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;
}

class DownloadProgress {
  const DownloadProgress(this.done, this.total);
  final int done;
  final int total;
  double get fraction => total == 0 ? 0 : done / total;
}

class InstalledModel {
  const InstalledModel({
    required this.direction,
    required this.version,
    required this.size,
    required this.directory,
    required this.hasSplitVocab,
  });

  final ModelDirection direction;
  final String version;
  final int size;
  final String directory;
  final bool hasSplitVocab;
}

class ModelStore {
  ModelStore(this.root, {http.Client? client}) : _client = client;

  final Directory root;
  final http.Client? _client;

  Directory get _models => Directory(p.join(root.path, 'models'));
  Directory _dirFor(ModelDirection d) => Directory(p.join(_models.path, d.key));
  Directory get _lidDir => Directory(p.join(root.path, 'lid'));
  File get catalogFile => File(p.join(root.path, 'catalog.json'));

  Future<InstalledModel?> installed(ModelDirection d) async {
    final dir = _dirFor(d);
    final meta = File(p.join(dir.path, 'meta.json'));
    if (!await meta.exists()) return null;
    try {
      final j = jsonDecode(await meta.readAsString()) as Map<String, Object?>;
      final files = [
        for (final f in j['files'] as List) Map<String, Object?>.from(f as Map),
      ];
      for (final f in files) {
        final file = File(p.join(dir.path, f['name'] as String));
        if (!await file.exists() || await file.length() != f['size']) {
          return null;
        }
      }
      return InstalledModel(
        direction: d,
        version: j['version'] as String,
        size: files.fold<int>(0, (s, f) => s + (f['size'] as int)),
        directory: dir.path,
        hasSplitVocab: files.any((f) => f['role'] == 'srcvocab'),
      );
    } catch (_) {
      return null;
    }
  }

  Future<List<InstalledModel>> listInstalled() async {
    if (!await _models.exists()) return [];
    final result = <InstalledModel>[];
    await for (final e in _models.list()) {
      if (e is! Directory) continue;
      final name = p.basename(e.path);
      final parts = name.split('-');
      if (name.endsWith('.partial') || parts.length < 2) continue;
      final m = await installed(
        ModelDirection(parts.first, parts.sublist(1).join('-')),
      );
      if (m != null) result.add(m);
    }
    return result;
  }

  Future<void> delete(ModelDirection d) async {
    for (final dir in [_dirFor(d), Directory('${_dirFor(d).path}.partial')]) {
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  }

  Future<void> deleteAll() async {
    if (await root.exists()) await root.delete(recursive: true);
  }

  Future<int> diskUsage() async {
    if (!await root.exists()) return 0;
    var total = 0;
    await for (final e in root.list(recursive: true)) {
      if (e is File) total += await e.length();
    }
    return total;
  }

  Future<String?> lidPath() async {
    final meta = File(p.join(_lidDir.path, 'meta.json'));
    if (!await meta.exists()) return null;
    final j = jsonDecode(await meta.readAsString()) as Map<String, Object?>;
    final file = File(p.join(_lidDir.path, j['name'] as String));
    return await file.exists() && await file.length() == j['size']
        ? file.path
        : null;
  }

  Future<void> downloadLid(
    ModelFile lid, {
    CancelToken? cancel,
    void Function(DownloadProgress)? onProgress,
  }) async {
    await _lidDir.create(recursive: true);
    await _fetch(lid, _lidDir, cancel ?? CancelToken(), (done) {
      onProgress?.call(DownloadProgress(done, lid.size));
    });
    await File(p.join(_lidDir.path, 'meta.json')).writeAsString(
      jsonEncode({'name': lid.name, 'size': lid.size, 'sha256': lid.sha256}),
    );
  }

  Future<void> download(
    ModelPackage pkg, {
    CancelToken? cancel,
    void Function(DownloadProgress)? onProgress,
  }) async {
    cancel ??= CancelToken();
    final staging = Directory('${_dirFor(pkg.direction).path}.partial');
    await staging.create(recursive: true);
    var finished = 0;
    for (final file in pkg.files) {
      await _fetch(file, staging, cancel, (done) {
        onProgress?.call(DownloadProgress(finished + done, pkg.size));
      });
      finished += file.size;
    }
    await File(p.join(staging.path, 'meta.json')).writeAsString(
      jsonEncode({
        'version': pkg.version,
        'files': [for (final f in pkg.files) f.toJson()],
      }),
    );
    final target = _dirFor(pkg.direction);
    if (await target.exists()) await target.delete(recursive: true);
    await staging.rename(target.path);
  }

  Future<void> _fetch(
    ModelFile file,
    Directory dir,
    CancelToken cancel,
    void Function(int) onBytes,
  ) async {
    final target = File(p.join(dir.path, file.name));
    if (await target.exists() &&
        await target.length() == file.size &&
        await _sha256(target) == file.sha256) {
      onBytes(file.size);
      return;
    }
    final part = File('${target.path}.part');
    var offset = await part.exists() ? await part.length() : 0;
    if (offset > file.size) {
      await part.delete();
      offset = 0;
    }
    final client = _client ?? http.Client();
    try {
      if (offset < file.size) {
        final request = http.Request('GET', Uri.parse(file.url));
        if (offset > 0) request.headers['Range'] = 'bytes=$offset-';
        final response = await client.send(request);
        if (response.statusCode == 200 && offset > 0) {
          offset = 0;
        } else if (response.statusCode != 200 && response.statusCode != 206) {
          throw DownloadFailed('HTTP ${response.statusCode} for ${file.name}');
        }
        final sink = part.openWrite(
          mode: offset > 0 ? FileMode.append : FileMode.write,
        );
        var done = offset;
        try {
          await for (final chunk in response.stream) {
            if (cancel.isCancelled) throw const DownloadCancelled();
            sink.add(chunk);
            done += chunk.length;
            onBytes(done);
          }
        } finally {
          await sink.close();
        }
      }
      if (await part.length() != file.size) {
        throw DownloadFailed('${file.name} is incomplete');
      }
      if (await _sha256(part) != file.sha256) {
        await part.delete();
        throw DownloadFailed('checksum mismatch for ${file.name}');
      }
      await part.rename(target.path);
    } finally {
      if (_client == null) client.close();
    }
  }

  static Future<String> _sha256(File f) async =>
      (await sha256.bind(f.openRead()).first).toString();

  EngineModel engineModel(InstalledModel m) {
    String file(String prefix) => p.basename(
      Directory(m.directory)
          .listSync()
          .whereType<File>()
          .firstWhere((f) => p.basename(f.path).startsWith(prefix))
          .path,
    );
    final vocabs = m.hasSplitVocab
        ? [file('srcvocab'), file('trgvocab')]
        : [file('vocab'), file('vocab')];
    return EngineModel(
      key: '${m.direction.key}@${m.version}',
      directory: m.directory,
      configYaml: modelConfig(
        model: file('model'),
        vocabs: vocabs,
        lex: file('lex'),
      ),
    );
  }

  static String modelConfig({
    required String model,
    required List<String> vocabs,
    required String lex,
    int beamSize = 1,
  }) =>
      '''
models:
  - $model
vocabs:
  - ${vocabs[0]}
  - ${vocabs[1]}
shortlist:
  - $lex
  - false
beam-size: $beamSize
normalize: 1.0
word-penalty: 0
max-length-break: 128
mini-batch-words: 1024
workspace: 128
max-length-factor: 2.0
skip-cost: true
cpu-threads: 0
quiet: true
quiet-translation: true
gemm-precision: int8shiftAlphaAll
alignment: soft
''';
}
