// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fluffychat/utils/transcription/transcription_model.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

@immutable
class ModelSpec {
  const ModelSpec({required this.sizeBytes, required this.sha256});
  final int sizeBytes;
  final String sha256;
}

class WifiRequiredException implements Exception {
  @override
  String toString() => 'WifiRequiredException';
}

class ModelDownloadException implements Exception {
  ModelDownloadException(this.message);
  final String message;

  @override
  String toString() => 'ModelDownloadException: $message';
}

class ModelDownloadCancelled implements Exception {
  @override
  String toString() => 'ModelDownloadCancelled';
}

@immutable
class ModelDownloadState {
  const ModelDownloadState(this.received, this.total);
  final int received;
  final int total;
  double get fraction => total == 0 ? 0 : received / total;
}

class TranscriptionModelManager extends ChangeNotifier {
  TranscriptionModelManager({
    required this.directory,
    http.Client? client,
    this.isUnmetered,
    Uri Function(TranscriptionModel model)? urlFor,
    ModelSpec Function(TranscriptionModel model)? specFor,
  }) : _client = client ?? http.Client(),
       _urlFor = urlFor ?? ((m) => m.url),
       _specFor =
           specFor ??
           ((m) => ModelSpec(sizeBytes: m.sizeBytes, sha256: m.sha256));

  final Directory directory;
  final http.Client _client;
  final Future<bool> Function()? isUnmetered;
  final Uri Function(TranscriptionModel model) _urlFor;
  final ModelSpec Function(TranscriptionModel model) _specFor;

  final Map<TranscriptionModel, ModelDownloadState> _downloads = {};
  final Map<TranscriptionModel, bool> _cancelFlags = {};
  final Map<TranscriptionModel, Future<void>> _inflight = {};
  final Set<TranscriptionModel> _ready = {};
  bool _scanned = false;

  File fileFor(TranscriptionModel model) =>
      File(p.join(directory.path, model.fileName));

  File _partFor(TranscriptionModel model) =>
      File(p.join(directory.path, '${model.fileName}.part'));

  ModelDownloadState? downloadState(TranscriptionModel model) =>
      _downloads[model];

  bool isDownloading(TranscriptionModel model) => _downloads.containsKey(model);

  bool isReady(TranscriptionModel model) => _ready.contains(model);

  Future<int> partialBytes(TranscriptionModel model) async {
    final part = _partFor(model);
    return await part.exists() ? await part.length() : 0;
  }

  Future<void> scan() async {
    await directory.create(recursive: true);
    for (final model in TranscriptionModel.values) {
      final file = fileFor(model);
      if (await file.exists() &&
          await file.length() == _specFor(model).sizeBytes) {
        _ready.add(model);
      } else {
        _ready.remove(model);
      }
    }
    _scanned = true;
    notifyListeners();
  }

  Future<File?> readyFile(TranscriptionModel model) async {
    if (!_scanned) await scan();
    return isReady(model) ? fileFor(model) : null;
  }

  Future<void> download(TranscriptionModel model, {bool wifiOnly = true}) {
    final running = _inflight[model];
    if (running != null) return running;
    _cancelFlags[model] = false;
    return _inflight[model] = _download(
      model,
      wifiOnly: wifiOnly,
    ).whenComplete(() {
      _inflight.remove(model);
      _cancelFlags.remove(model);
    });
  }

  Future<void> _download(
    TranscriptionModel model, {
    required bool wifiOnly,
  }) async {
    if (wifiOnly && isUnmetered != null && !await isUnmetered!()) {
      throw WifiRequiredException();
    }
    await directory.create(recursive: true);
    _downloads[model] = ModelDownloadState(0, _specFor(model).sizeBytes);
    notifyListeners();
    try {
      await _fetch(model);
      await _verifyAndFinalize(model);
      _ready.add(model);
    } finally {
      _downloads.remove(model);
      notifyListeners();
    }
  }

  void cancelDownload(TranscriptionModel model) {
    if (_inflight.containsKey(model)) _cancelFlags[model] = true;
  }

  Future<void> delete(TranscriptionModel model) async {
    cancelDownload(model);
    for (final f in [fileFor(model), _partFor(model)]) {
      if (await f.exists()) await f.delete();
    }
    _ready.remove(model);
    notifyListeners();
  }

  Future<int> totalBytesOnDisk() async {
    var sum = 0;
    for (final model in TranscriptionModel.values) {
      final f = fileFor(model);
      if (await f.exists()) sum += await f.length();
      sum += await partialBytes(model);
    }
    return sum;
  }

  Future<void> _fetch(TranscriptionModel model) async {
    final part = _partFor(model);
    var offset = await part.exists() ? await part.length() : 0;
    if (offset > _specFor(model).sizeBytes) {
      await part.delete();
      offset = 0;
    }
    if (offset == _specFor(model).sizeBytes) return;

    final request = http.Request('GET', _urlFor(model));
    if (offset > 0) request.headers['Range'] = 'bytes=$offset-';
    final response = await _client.send(request);
    if (response.statusCode != 200 && response.statusCode != 206) {
      throw ModelDownloadException('HTTP ${response.statusCode}');
    }
    if (response.statusCode == 200 && offset > 0) {
      offset = 0;
    }
    final sink = part.openWrite(
      mode: offset > 0 ? FileMode.append : FileMode.write,
    );
    var received = offset;
    var lastNotify = DateTime.now();
    try {
      await for (final chunk in response.stream) {
        if (_cancelFlags[model] == true) throw ModelDownloadCancelled();
        sink.add(chunk);
        received += chunk.length;
        final now = DateTime.now();
        if (now.difference(lastNotify) > const Duration(milliseconds: 200)) {
          lastNotify = now;
          _downloads[model] = ModelDownloadState(
            received,
            _specFor(model).sizeBytes,
          );
          notifyListeners();
        }
      }
    } finally {
      await sink.flush();
      await sink.close();
    }
    if (received != _specFor(model).sizeBytes) {
      throw ModelDownloadException(
        'incomplete download ($received of ${_specFor(model).sizeBytes} bytes)',
      );
    }
  }

  Future<void> _verifyAndFinalize(TranscriptionModel model) async {
    final part = _partFor(model);
    final digest = await sha256.bind(part.openRead()).first;
    if (digest.toString() != _specFor(model).sha256) {
      await part.delete();
      throw ModelDownloadException('checksum mismatch');
    }
    final target = fileFor(model);
    if (await target.exists()) await target.delete();
    await part.rename(target.path);
  }

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }
}
