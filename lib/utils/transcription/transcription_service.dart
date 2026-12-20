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

/// What a job transcribes, for display: the service itself only uses keys.
@immutable
class TranscriptionTarget {
  const TranscriptionTarget({
    required this.roomId,
    required this.eventId,
    this.roomName,
    this.senderName,
    this.duration,
  });
  final String roomId;
  final String eventId;
  final String? roomName;
  final String? senderName;
  final Duration? duration;
}

@immutable
class TranscriptionJobView {
  const TranscriptionJobView(this.key, this.state, this.target);
  final String key;
  final TranscriptionJobState state;
  final TranscriptionTarget? target;
}

@immutable
class RemoteTranscriptionClaim {
  const RemoteTranscriptionClaim({
    required this.key,
    required this.target,
    required this.deviceName,
  });
  final String key;
  final TranscriptionTarget target;
  final String deviceName;
}

/// Whether the account has a HairyChat server device, and whether it is
/// alive.
enum ServerStatus { none, online, offline }

/// The HairyChat server gave up on a message, or did not answer.
@immutable
class RemoteTranscriptionFailure {
  const RemoteTranscriptionFailure({
    required this.key,
    required this.reason,
    required this.deviceName,
  });
  final String key;

  /// `failed`, `too_long`, `unreadable_audio`, `not_found`, `stopped` (its
  /// claim ran out without a result) or `no_response`.
  final String reason;
  final String deviceName;
}

/// Shares transcripts with the user's other devices and keeps two devices
/// from transcribing the same message. Every method must swallow its errors:
/// transcription keeps working locally when sync is unavailable.
abstract class TranscriptionCoordinator implements Listenable {
  /// Returns false when another device is already transcribing [key].
  Future<bool> claim(String key, TranscriptionTarget? target);

  ServerStatus serverStatus(String key);

  /// Asks the HairyChat server to transcribe [key]. Returns false when the
  /// request could not be sent. The outcome arrives as a remote claim, then
  /// a transcript or a [RemoteTranscriptionFailure].
  Future<bool> requestServer(String key, TranscriptionTarget? target);
  bool isWaitingForServer(String key);
  RemoteTranscriptionFailure? remoteFailureFor(String key);
  void clearRemoteFailure(String key);
  Future<void> release(String key);

  /// Returns the id of the synced event, if it was published.
  Future<String?> publish(
    String key,
    Transcript transcript,
    TranscriptionTarget? target,
  );

  /// [tombstone] tells the other devices to drop their copy too.
  Future<void> retract(String key, String? syncEventId, {bool tombstone});
  RemoteTranscriptionClaim? remoteClaimFor(String key);
  List<RemoteTranscriptionClaim> get remoteClaims;
}

class _Job {
  _Job(this.key, this.loadAudio, this.config, this.target);
  final String key;
  final Future<Uint8List> Function() loadAudio;
  final TranscriptionConfig config;
  final TranscriptionTarget? target;
  TranscriptionRun? run;
  bool cancelled = false;
}

/// Local, on-device voice message transcription. Transcripts are kept in
/// [TranscriptStore] and only leave the device through [coordinator], which
/// is only set when the user turned on end-to-end encrypted sync.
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
  final Map<String, TranscriptionTarget> _downloadTargets = {};
  bool _pumping = false;

  TranscriptionCoordinator? _coordinator;
  TranscriptionCoordinator? get coordinator => _coordinator;
  set coordinator(TranscriptionCoordinator? value) {
    _coordinator?.removeListener(notifyListeners);
    _coordinator = value;
    value?.addListener(notifyListeners);
    notifyListeners();
  }

  /// Model downloads first, then the running job, then the queue in order.
  List<TranscriptionJobView> get jobs => [
    for (final key in _downloadingFor.keys)
      TranscriptionJobView(
        key,
        _states[key] ??
            const TranscriptionJobState(TranscriptionPhase.downloading),
        _downloadTargets[key],
      ),
    for (final job in _jobs.values)
      TranscriptionJobView(
        job.key,
        _states[job.key] ??
            const TranscriptionJobState(TranscriptionPhase.queued),
        job.target,
      ),
  ];

  RemoteTranscriptionClaim? remoteClaimFor(String key) =>
      _coordinator?.remoteClaimFor(key);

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
    TranscriptionTarget? target,
  }) async {
    if (!isSupported || _jobs.containsKey(key)) return false;
    if (!models.isReady(config.model)) {
      _failures[key] = TranscriptionFailure.modelMissing;
      notifyListeners();
      return false;
    }
    _failures.remove(key);
    _coordinator?.clearRemoteFailure(key);
    final job = _Job(key, loadAudio, config, target);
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
    TranscriptionTarget? target,
  }) async {
    if (!isSupported || _jobs.containsKey(key)) return;
    if (!models.isReady(config.model)) {
      if (_downloadingFor.containsKey(key)) return;
      _failures.remove(key);
      _downloadingFor[key] = config.model;
      if (target != null) _downloadTargets[key] = target;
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
        _downloadTargets.remove(key);
        _states.remove(key);
        notifyListeners();
      }
      if (!models.isReady(config.model)) return;
    }
    await enqueue(
      key: key,
      loadAudio: loadAudio,
      config: config,
      target: target,
    );
  }

  ServerStatus serverStatus(String key) =>
      _coordinator?.serverStatus(key) ?? ServerStatus.none;

  bool isWaitingForServer(String key) =>
      _coordinator?.isWaitingForServer(key) ?? false;

  RemoteTranscriptionFailure? remoteFailureFor(String key) =>
      _coordinator?.remoteFailureFor(key);

  /// Sends [key] to the account's HairyChat server when it is online.
  /// Returns true when the server is handling it.
  Future<bool> sendToServer(String key, TranscriptionTarget? target) async {
    final coordinator = _coordinator;
    if (coordinator == null ||
        coordinator.serverStatus(key) != ServerStatus.online) {
      return false;
    }
    if (_jobs.containsKey(key) || await load(key) != null) return true;
    _failures.remove(key);
    return coordinator.requestServer(key, target);
  }

  /// Same as [enqueue] but only when the device is not low on battery. While
  /// the HairyChat server is online, the message goes to the server instead.
  Future<bool> enqueueAutomatically({
    required String key,
    required Future<Uint8List> Function() loadAudio,
    required TranscriptionConfig config,
    TranscriptionTarget? target,
  }) async {
    if (await load(key) != null) return false;
    if (remoteClaimFor(key) != null) return false;
    if (remoteFailureFor(key) != null || isWaitingForServer(key)) return false;
    if (await sendToServer(key, target)) return false;
    if (await conditions.isBatteryConstrained()) return false;
    return enqueue(
      key: key,
      loadAudio: loadAudio,
      config: config,
      target: target,
    );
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

  /// Deletes a transcript here and its synced copy. [tombstone] also deletes
  /// it on the other devices, which is only wanted when the user asked for
  /// it: a redacted message is already deleted everywhere by each device.
  Future<void> delete(String key, {bool tombstone = false}) async {
    cancel(key);
    final syncEventId =
        (_memo.remove(key) ?? await store.get(key))?.syncEventId;
    _failures.remove(key);
    await store.delete(key);
    notifyListeners();
    await _coordinator?.retract(key, syncEventId, tombstone: tombstone);
  }

  /// Applies a transcript received from another device. The newest wins.
  Future<void> applyRemote(String key, Transcript transcript) async {
    if (_jobs.containsKey(key)) return;
    final current = await load(key);
    if (current != null && current.createdAt.isAfter(transcript.createdAt)) {
      return;
    }
    _memo[key] = transcript;
    _failures.remove(key);
    await store.put(key, transcript);
    notifyListeners();
  }

  /// Applies a deletion made on another device at [at].
  Future<void> applyRemoteDelete(String key, DateTime at) async {
    final current = await load(key);
    if (current == null || current.createdAt.isAfter(at)) return;
    _memo.remove(key);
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
    var claimed = false;
    var done = false;
    try {
      _states[job.key] = const TranscriptionJobState(
        TranscriptionPhase.loading,
      );
      notifyListeners();
      final coordinator = _coordinator;
      if (coordinator != null) {
        if (!await coordinator.claim(job.key, job.target)) return;
        claimed = true;
        if (job.cancelled) return;
      }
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
      var transcript = Transcript(
        text: result.text.trim(),
        language: result.language,
        model: job.config.model.id,
        createdAt: DateTime.now(),
      );
      _memo[job.key] = transcript;
      await store.put(job.key, transcript);
      done = true;
      final syncEventId = await _coordinator?.publish(
        job.key,
        transcript,
        job.target,
      );
      if (syncEventId != null) {
        transcript = transcript.withSyncEventId(syncEventId);
        _memo[job.key] = transcript;
        await store.put(job.key, transcript);
      }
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
      if (claimed && !done) unawaited(_coordinator?.release(job.key));
      _finish(job);
    }
  }

  @override
  void dispose() {
    _coordinator?.removeListener(notifyListeners);
    cancelAll();
    unawaited(engine.dispose());
    unawaited(store.close());
    super.dispose();
  }
}
