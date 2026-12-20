// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:fluffychat/utils/transcription/device_conditions.dart';
import 'package:fluffychat/utils/transcription/model_manager.dart';
import 'package:fluffychat/utils/transcription/transcript_store.dart';
import 'package:fluffychat/utils/transcription/transcription_engine.dart';
import 'package:fluffychat/utils/transcription/transcription_model.dart';
import 'package:fluffychat/utils/transcription/transcription_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeRun implements TranscriptionRun {
  FakeRun(this.audio);
  final Uint8List audio;
  final _result = Completer<EngineResult>();
  final _progress = StreamController<double>.broadcast();
  bool cancelled = false;

  @override
  Future<EngineResult> get result => _result.future;

  @override
  Stream<double> get progress => _progress.stream;

  @override
  void cancel() {
    cancelled = true;
    if (!_result.isCompleted) _result.completeError(EngineCancelled());
  }

  void finish(String text) {
    _progress.close();
    _result.complete(
      EngineResult(
        text: text,
        language: 'fr',
        audioDuration: const Duration(seconds: 3),
      ),
    );
  }

  void fail(Object error) {
    _progress.close();
    _result.completeError(error);
  }
}

class FakeEngine implements TranscriptionEngine {
  final runs = <FakeRun>[];
  final started = <String>[];
  Completer<void> startSignal = Completer();

  @override
  bool get isSupported => true;

  @override
  TranscriptionRun start({
    required String modelPath,
    required Uint8List audio,
    String? language,
  }) {
    final run = FakeRun(audio);
    runs.add(run);
    started.add(String.fromCharCodes(audio));
    if (!startSignal.isCompleted) startSignal.complete();
    return run;
  }

  @override
  Future<void> dispose() async {}
}

class FakeConditions implements DeviceConditions {
  bool constrained = false;
  bool unmetered = true;

  @override
  Future<bool> isBatteryConstrained() async => constrained;

  @override
  Future<bool> isUnmetered() async => unmetered;
}

class FakeCoordinator extends ChangeNotifier
    implements TranscriptionCoordinator {
  bool grant = true;
  final claimed = <String>[];
  final released = <String>[];
  final published = <String>[];
  final retracted = <(String, String?, bool)>[];
  final Map<String, RemoteTranscriptionClaim> remote = {};
  ServerStatus status = ServerStatus.none;
  final requested = <String>[];
  final Map<String, RemoteTranscriptionFailure> failures = {};

  @override
  ServerStatus serverStatus(String key) => status;

  @override
  Future<bool> requestServer(String key, TranscriptionTarget? target) async {
    requested.add(key);
    return true;
  }

  @override
  bool isWaitingForServer(String key) => requested.contains(key);

  @override
  RemoteTranscriptionFailure? remoteFailureFor(String key) => failures[key];

  @override
  void clearRemoteFailure(String key) => failures.remove(key);

  @override
  Future<bool> claim(String key, TranscriptionTarget? target) async {
    claimed.add(key);
    return grant;
  }

  @override
  Future<void> release(String key) async => released.add(key);

  @override
  Future<String?> publish(
    String key,
    Transcript transcript,
    TranscriptionTarget? target,
  ) async {
    published.add(key);
    return '\$sync_$key';
  }

  @override
  Future<void> retract(
    String key,
    String? syncEventId, {
    bool tombstone = false,
  }) async => retracted.add((key, syncEventId, tombstone));

  @override
  RemoteTranscriptionClaim? remoteClaimFor(String key) => remote[key];

  @override
  List<RemoteTranscriptionClaim> get remoteClaims => remote.values.toList();
}

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  late Directory dir;
  late FakeEngine engine;
  late FakeConditions conditions;
  late TranscriptionModelManager models;
  late MemoryTranscriptStore store;
  late TranscriptionService service;
  const config = TranscriptionConfig(
    model: TranscriptionModel.fast,
    language: null,
  );

  Future<Uint8List> audio(String s) async => Uint8List.fromList(s.codeUnits);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('service_test');
    await File(
      '${dir.path}/${TranscriptionModel.fast.fileName}',
    ).writeAsBytes([1]);
    engine = FakeEngine();
    conditions = FakeConditions();
    models = TranscriptionModelManager(
      directory: dir,
      specFor: (_) => const ModelSpec(sizeBytes: 1, sha256: ''),
    );
    store = MemoryTranscriptStore();
    service = TranscriptionService(
      engine: engine,
      models: models,
      store: store,
      conditions: conditions,
    );
    await service.init();
  });

  tearDown(() async {
    await dir.delete(recursive: true);
  });

  test('runs one job at a time in order and caches the results', () async {
    await service.enqueue(
      key: 'a',
      loadAudio: () => audio('A'),
      config: config,
    );
    await service.enqueue(
      key: 'b',
      loadAudio: () => audio('B'),
      config: config,
    );
    await settle();
    expect(engine.started, ['A']);
    expect(service.stateFor('a')?.phase, TranscriptionPhase.running);
    expect(service.stateFor('b')?.phase, TranscriptionPhase.queued);

    engine.runs[0].finish(' bonjour ');
    await settle();
    expect(engine.started, ['A', 'B']);
    expect(service.transcriptFor('a')?.text, 'bonjour');
    expect(service.stateFor('a'), isNull);

    engine.runs[1].finish('hello');
    await settle();
    expect((await store.get('b'))?.text, 'hello');
    expect(service.stateFor('b'), isNull);
  });

  test('cancelling a queued job never starts it', () async {
    await service.enqueue(
      key: 'a',
      loadAudio: () => audio('A'),
      config: config,
    );
    await service.enqueue(
      key: 'b',
      loadAudio: () => audio('B'),
      config: config,
    );
    await settle();
    service.cancel('b');
    expect(service.stateFor('b'), isNull);
    engine.runs[0].finish('x');
    await settle();
    expect(engine.started, ['A']);
    expect(await store.get('b'), isNull);
  });

  test(
    'cancelling the running job stops the engine and stores nothing',
    () async {
      await service.enqueue(
        key: 'a',
        loadAudio: () => audio('A'),
        config: config,
      );
      await settle();
      service.cancel('a');
      await settle();
      expect(engine.runs.single.cancelled, isTrue);
      expect(service.transcriptFor('a'), isNull);
      expect(await store.get('a'), isNull);
      expect(service.failureFor('a'), isNull);
    },
  );

  test('an engine failure is reported and the queue continues', () async {
    await service.enqueue(
      key: 'a',
      loadAudio: () => audio('A'),
      config: config,
    );
    await service.enqueue(
      key: 'b',
      loadAudio: () => audio('B'),
      config: config,
    );
    await settle();
    engine.runs[0].fail(EngineFailure('unsupported audio format'));
    await settle();
    expect(service.failureFor('a'), TranscriptionFailure.audio);
    expect(engine.started, ['A', 'B']);
  });

  test('a failing audio download is reported', () async {
    await service.enqueue(
      key: 'a',
      loadAudio: () async => throw const SocketException('offline'),
      config: config,
    );
    await settle();
    expect(service.failureFor('a'), TranscriptionFailure.audio);
    expect(engine.started, isEmpty);
  });

  test('automatic transcription is skipped on low battery', () async {
    conditions.constrained = true;
    final queued = await service.enqueueAutomatically(
      key: 'a',
      loadAudio: () => audio('A'),
      config: config,
    );
    expect(queued, isFalse);
    expect(engine.started, isEmpty);

    conditions.constrained = false;
    expect(
      await service.enqueueAutomatically(
        key: 'a',
        loadAudio: () => audio('A'),
        config: config,
      ),
      isTrue,
    );
  });

  test('automatic transcription skips already transcribed messages', () async {
    await store.put(
      'a',
      Transcript(
        text: 'old',
        language: 'en',
        model: 'x',
        createdAt: DateTime.now(),
      ),
    );
    expect(
      await service.enqueueAutomatically(
        key: 'a',
        loadAudio: () => audio('A'),
        config: config,
      ),
      isFalse,
    );
    expect(service.transcriptFor('a')?.text, 'old');
  });

  test('a missing model is reported and nothing runs', () async {
    final missing = TranscriptionConfig(
      model: TranscriptionModel.accurate,
      language: 'fr',
    );
    final queued = await service.enqueue(
      key: 'a',
      loadAudio: () => audio('A'),
      config: missing,
    );
    expect(queued, isFalse);
    expect(service.failureFor('a'), TranscriptionFailure.modelMissing);
  });

  test('delete removes the cached transcript', () async {
    await service.enqueue(
      key: 'a',
      loadAudio: () => audio('A'),
      config: config,
    );
    await settle();
    engine.runs[0].finish('x');
    await settle();
    await service.delete('a');
    expect(service.transcriptFor('a'), isNull);
    expect(await store.get('a'), isNull);
  });

  test('deleteWithPrefix drops all transcripts of an account', () async {
    for (final k in ['@u:x|1', '@u:x|2', '@v:x|1']) {
      await store.put(
        k,
        Transcript(
          text: k,
          language: 'en',
          model: 'm',
          createdAt: DateTime.now(),
        ),
      );
      await service.load(k);
    }
    await service.deleteWithPrefix('@u:x|');
    expect(await store.get('@u:x|1'), isNull);
    expect(await store.get('@u:x|2'), isNull);
    expect(await store.get('@v:x|1'), isNotNull);
    expect(service.transcriptFor('@v:x|1'), isNotNull);
  });

  test('expired transcripts are purged on init', () async {
    await store.put(
      'old',
      Transcript(
        text: 'x',
        language: 'en',
        model: 'm',
        createdAt: DateTime.now().subtract(const Duration(days: 400)),
      ),
    );
    await service.init();
    await settle();
    expect(await store.get('old'), isNull);
  });
  test('jobs lists the running job first, then the queue', () async {
    const target = TranscriptionTarget(roomId: '!r', eventId: r'$a');
    await service.enqueue(
      key: 'a',
      loadAudio: () => audio('A'),
      config: config,
      target: target,
    );
    await service.enqueue(
      key: 'b',
      loadAudio: () => audio('B'),
      config: config,
    );
    await settle();
    final jobs = service.jobs;
    expect(jobs.map((j) => j.key), ['a', 'b']);
    expect(jobs[0].state.phase, TranscriptionPhase.running);
    expect(jobs[0].target, same(target));
    expect(jobs[1].state.phase, TranscriptionPhase.queued);
    engine.runs[0].finish('x');
    await settle();
    expect(service.jobs.map((j) => j.key), ['b']);
  });

  group('with a coordinator', () {
    late FakeCoordinator coordinator;

    setUp(() => service.coordinator = coordinator = FakeCoordinator());

    test('publishes the result and keeps the synced event id', () async {
      await service.enqueue(
        key: 'a',
        loadAudio: () => audio('A'),
        config: config,
      );
      await settle();
      engine.runs.single.finish('salut');
      await settle();
      expect(coordinator.claimed, ['a']);
      expect(coordinator.published, ['a']);
      expect(coordinator.released, isEmpty);
      expect((await store.get('a'))?.syncEventId, r'$sync_a');
    });

    test('skips a message another device claimed first', () async {
      coordinator.grant = false;
      await service.enqueue(
        key: 'a',
        loadAudio: () => audio('A'),
        config: config,
      );
      await settle();
      expect(engine.started, isEmpty);
      expect(service.stateFor('a'), isNull);
      expect(service.failureFor('a'), isNull);
    });

    test('releases the claim when the job fails', () async {
      await service.enqueue(
        key: 'a',
        loadAudio: () => audio('A'),
        config: config,
      );
      await settle();
      engine.runs.single.fail(EngineFailure('boom'));
      await settle();
      expect(coordinator.released, ['a']);
      expect(coordinator.published, isEmpty);
    });

    test('does not auto-transcribe what another device is doing', () async {
      coordinator.remote['a'] = const RemoteTranscriptionClaim(
        key: 'a',
        target: TranscriptionTarget(roomId: '!r', eventId: r'$a'),
        deviceName: 'Laptop',
      );
      final queued = await service.enqueueAutomatically(
        key: 'a',
        loadAudio: () => audio('A'),
        config: config,
      );
      expect(queued, isFalse);
      expect(service.remoteClaimFor('a')?.deviceName, 'Laptop');
    });

    test('automatic jobs go to the server while it is online', () async {
      coordinator.status = ServerStatus.online;
      final queued = await service.enqueueAutomatically(
        key: 'a',
        loadAudio: () => audio('A'),
        config: config,
      );
      expect(queued, isFalse);
      expect(coordinator.requested, ['a']);
      expect(engine.started, isEmpty);
      expect(service.isWaitingForServer('a'), isTrue);
    });

    test('automatic jobs run here while the server is offline', () async {
      coordinator.status = ServerStatus.offline;
      final queued = await service.enqueueAutomatically(
        key: 'a',
        loadAudio: () => audio('A'),
        config: config,
      );
      await settle();
      expect(queued, isTrue);
      expect(coordinator.requested, isEmpty);
      expect(engine.started, hasLength(1));
    });

    test('a server failure is never retried here on its own', () async {
      coordinator
        ..status = ServerStatus.online
        ..failures['a'] = const RemoteTranscriptionFailure(
          key: 'a',
          reason: 'failed',
          deviceName: 'HairyChat server',
        );
      final queued = await service.enqueueAutomatically(
        key: 'a',
        loadAudio: () => audio('A'),
        config: config,
      );
      expect(queued, isFalse);
      expect(engine.started, isEmpty);
      expect(coordinator.requested, isEmpty);
    });

    test('choosing this device clears the server failure', () async {
      coordinator.failures['a'] = const RemoteTranscriptionFailure(
        key: 'a',
        reason: 'failed',
        deviceName: 'HairyChat server',
      );
      await service.enqueue(
        key: 'a',
        loadAudio: () => audio('A'),
        config: config,
      );
      await settle();
      expect(service.remoteFailureFor('a'), isNull);
      expect(engine.started, hasLength(1));
    });

    test('nothing goes to a server that is offline or missing', () async {
      expect(await service.sendToServer('a', null), isFalse);
      coordinator.status = ServerStatus.offline;
      expect(await service.sendToServer('a', null), isFalse);
      expect(coordinator.requested, isEmpty);
    });

    test('delete retracts the synced copy', () async {
      await store.put(
        'a',
        Transcript(
          text: 'x',
          language: 'en',
          model: 'm',
          createdAt: DateTime.now(),
          syncEventId: r'$s',
        ),
      );
      await service.delete('a', tombstone: true);
      expect(coordinator.retracted, [('a', r'$s', true)]);
      expect(await store.get('a'), isNull);
    });
  });

  test('remote transcripts and deletions apply newest first', () async {
    Transcript t(String text, DateTime at) =>
        Transcript(text: text, language: 'en', model: 'm', createdAt: at);
    await service.applyRemote('a', t('new', DateTime(2026, 2)));
    await service.applyRemote('a', t('old', DateTime(2026, 1)));
    expect(service.transcriptFor('a')?.text, 'new');
    await service.applyRemoteDelete('a', DateTime(2026, 1, 15));
    expect((await store.get('a'))?.text, 'new');
    await service.applyRemoteDelete('a', DateTime(2026, 3));
    expect(await store.get('a'), isNull);
    expect(service.transcriptFor('a'), isNull);
  });
}
