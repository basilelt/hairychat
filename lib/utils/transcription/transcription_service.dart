// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:collection';

import 'package:fluffychat/utils/transcription/device_conditions.dart';
import 'package:fluffychat/utils/transcription/model_manager.dart';
import 'package:fluffychat/utils/transcription/transcript_store.dart';
import 'package:fluffychat/utils/transcription/transcription_engine.dart';
import 'package:fluffychat/utils/transcription/transcription_model.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

enum TranscriptionPhase { downloading, queued, loading, running }

enum TranscriptionFailure {
  modelMissing,
  wifiRequired,
  download,
  audio,
  engine,
}

@immutable
class TranscriptionJobState {
  const TranscriptionJobState(this.phase, [this.progress = 0]);
  final TranscriptionPhase phase;
  final double progress;
}

@immutable
class TranscriptionConfig {
  const TranscriptionConfig({required this.model, required this.language});
  final TranscriptionModel model;
  final String? language;
}

class _Job {
  _Job(this.key, this.loadAudio, this.config);
  final String key;
  final Future<Uint8List> Function() loadAudio;
  final TranscriptionConfig config;
  TranscriptionRun? run;
  bool cancelled = false;
}

/// Local, on-device voice message transcription. Transcripts never leave the
/// device: they are only kept in [TranscriptStore].
class TranscriptionService extends ChangeNotifier {
  TranscriptionService({
    required this.engine,
    required this.models,
    required this.store,
    required this.conditions,
    this.retention = const Duration(days: 365),
  });

  final TranscriptionEngine engine;
  final TranscriptionModelManager models;
  final TranscriptStore store;
  final DeviceConditions conditions;
  final Duration retention;

  final Queue<_Job> _queue = Queue();
  final Map<String, _Job> _jobs = {};
  final Map<String, TranscriptionJobState> _states = {};
  final Map<String, TranscriptionFailure> _failures = {};
  final Map<String, Transcript> _memo = {};
  final Map<String, TranscriptionModel> _downloadingFor = {};
  bool _pumping = false;

  bool get isSupported => engine.isSupported;

  Transcript? transcriptFor(String key) => _memo[key];

  TranscriptionJobState? stateFor(String key) => _states[key];

  TranscriptionFailure? failureFor(String key) => _failures[key];

  Future<void> init() async {
    await models.scan();
    unawaited(
      store
          .deleteOlderThan(DateTime.now().subtract(retention))
          .catchError((Object e) => Logs().w('Transcript cleanup failed', e)),
    );
  }

  Future<Transcript?> load(String key) async {
    final memo = _memo[key];
    if (memo != null) return memo;
    final stored = await store.get(key);
    if (stored != null) {
      _memo[key] = stored;
      notifyListeners();
    }
    return stored;
  }

  /// Queues a transcription. Returns false if it was not queued because no
  /// model is available or the engine is unsupported.
  Future<bool> enqueue({
    required String key,
    required Future<Uint8List> Function() loadAudio,
    required TranscriptionConfig config,
  }) async {
    if (!isSupported || _jobs.containsKey(key)) return false;
    if (!models.isReady(config.model)) {
      _failures[key] = TranscriptionFailure.modelMissing;
      notifyListeners();
      return false;
    }
    _failures.remove(key);
    final job = _Job(key, loadAudio, config);
    _jobs[key] = job;
    _queue.add(job);
    _states[key] = const TranscriptionJobState(TranscriptionPhase.queued);
    notifyListeners();
    unawaited(_pump());
    return true;
  }

  /// Downloads the model if needed (resuming a partial file), then queues the
  /// transcription.
  Future<void> downloadAndEnqueue({
    required String key,
    required Future<Uint8List> Function() loadAudio,
    required TranscriptionConfig config,
    required bool wifiOnly,
  }) async {
    if (!isSupported || _jobs.containsKey(key)) return;
    if (!models.isReady(config.model)) {
      if (_downloadingFor.containsKey(key)) return;
      _failures.remove(key);
      _downloadingFor[key] = config.model;
      void onModels() {
        final d = models.downloadState(config.model);
        _states[key] = TranscriptionJobState(
          TranscriptionPhase.downloading,
          d?.fraction ?? 0,
        );
        notifyListeners();
      }

      models.addListener(onModels);
      _states[key] = const TranscriptionJobState(
        TranscriptionPhase.downloading,
      );
      notifyListeners();
      try {
        await models.download(config.model, wifiOnly: wifiOnly);
      } on WifiRequiredException {
        _failures[key] = TranscriptionFailure.wifiRequired;
      } on ModelDownloadCancelled {
        // cancelled by the user
      } catch (e) {
        Logs().w('Model download failed', e);
        _failures[key] = TranscriptionFailure.download;
      } finally {
        models.removeListener(onModels);
        _downloadingFor.remove(key);
        _states.remove(key);
        notifyListeners();
      }
      if (!models.isReady(config.model)) return;
    }
    await enqueue(key: key, loadAudio: loadAudio, config: config);
  }

  /// Same as [enqueue] but only when the device is not low on battery.
  Future<bool> enqueueAutomatically({
    required String key,
    required Future<Uint8List> Function() loadAudio,
    required TranscriptionConfig config,
  }) async {
    if (await load(key) != null) return false;
    if (await conditions.isBatteryConstrained()) return false;
    return enqueue(key: key, loadAudio: loadAudio, config: config);
  }

  void cancel(String key) {
    final downloading = _downloadingFor[key];
    if (downloading != null) models.cancelDownload(downloading);
    final job = _jobs[key];
    if (job == null) return;
    job.cancelled = true;
    job.run?.cancel();
    if (_queue.remove(job)) _finish(job);
  }

  void cancelAll() {
    for (final key in _jobs.keys.toList()) {
      cancel(key);
    }
  }

  Future<void> delete(String key) async {
    cancel(key);
    _memo.remove(key);
    _failures.remove(key);
    await store.delete(key);
    notifyListeners();
  }

  Future<void> deleteWithPrefix(String prefix) async {
    for (final key in _jobs.keys.where((k) => k.startsWith(prefix)).toList()) {
      cancel(key);
    }
    _memo.removeWhere((k, _) => k.startsWith(prefix));
    await store.deleteWithPrefix(prefix);
    notifyListeners();
  }

  void _finish(_Job job) {
    _jobs.remove(job.key);
    _states.remove(job.key);
    notifyListeners();
  }

  Future<void> _pump() async {
    if (_pumping) return;
    _pumping = true;
    try {
      while (_queue.isNotEmpty) {
        final job = _queue.removeFirst();
        if (job.cancelled) {
          _finish(job);
          continue;
        }
        await _run(job);
      }
    } finally {
      _pumping = false;
    }
  }

  Future<void> _run(_Job job) async {
    StreamSubscription<double>? sub;
    try {
      _states[job.key] = const TranscriptionJobState(
        TranscriptionPhase.loading,
      );
      notifyListeners();
      final audio = await job.loadAudio();
      if (job.cancelled) return;
      final file = await models.readyFile(job.config.model);
      if (file == null) {
        _failures[job.key] = TranscriptionFailure.modelMissing;
        return;
      }
      final run = job.run = engine.start(
        modelPath: file.path,
        audio: audio,
        language: job.config.language,
      );
      if (job.cancelled) run.cancel();
      _states[job.key] = const TranscriptionJobState(
        TranscriptionPhase.running,
      );
      notifyListeners();
      sub = run.progress.listen((p) {
        _states[job.key] = TranscriptionJobState(TranscriptionPhase.running, p);
        notifyListeners();
      });
      final result = await run.result;
      if (job.cancelled) return;
      final transcript = Transcript(
        text: result.text.trim(),
        language: result.language,
        model: job.config.model.id,
        createdAt: DateTime.now(),
      );
      _memo[job.key] = transcript;
      await store.put(job.key, transcript);
    } on EngineCancelled {
      return;
    } on EngineFailure catch (e) {
      Logs().w('Transcription failed: ${e.message}');
      _failures[job.key] =
          e.message.contains('audio') || e.message.contains('format')
          ? TranscriptionFailure.audio
          : TranscriptionFailure.engine;
    } catch (e, s) {
      Logs().w('Transcription failed', e, s);
      _failures[job.key] = TranscriptionFailure.audio;
    } finally {
      await sub?.cancel();
      _finish(job);
    }
  }

  @override
  void dispose() {
    cancelAll();
    unawaited(engine.dispose());
    unawaited(store.close());
    super.dispose();
  }
}
