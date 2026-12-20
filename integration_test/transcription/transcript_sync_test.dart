// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fluffychat/utils/transcription/device_conditions.dart';
import 'package:fluffychat/utils/transcription/model_manager.dart';
import 'package:fluffychat/utils/transcription/transcript_store.dart';
import 'package:fluffychat/utils/transcription/transcript_sync.dart';
import 'package:fluffychat/utils/transcription/transcription_engine.dart';
import 'package:fluffychat/utils/transcription/transcription_model.dart';
import 'package:fluffychat/utils/transcription/transcription_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_vodozemac/flutter_vodozemac.dart' as vod;
import 'package:integration_test/integration_test.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../data/environment_constants.dart';

class _Run implements TranscriptionRun {
  final _result = Completer<EngineResult>();

  @override
  Future<EngineResult> get result => _result.future;

  @override
  Stream<double> get progress => const Stream.empty();

  @override
  void cancel() {
    if (!_result.isCompleted) _result.completeError(EngineCancelled());
  }

  void finish(String text) => _result.complete(
    EngineResult(
      text: text,
      language: 'fr',
      audioDuration: const Duration(seconds: 2),
    ),
  );

  void fail() => _result.completeError(EngineFailure('boom'));
}

class _Engine implements TranscriptionEngine {
  final runs = <String, _Run>{};

  @override
  bool get isSupported => true;

  @override
  TranscriptionRun start({
    required String modelPath,
    required Uint8List audio,
    String? language,
  }) => runs[String.fromCharCodes(audio)] = _Run();

  @override
  Future<void> dispose() async {}
}

class _Conditions implements DeviceConditions {
  @override
  Future<bool> isBatteryConstrained() async => false;

  @override
  Future<bool> isUnmetered() async => true;
}

class _Device {
  _Device(this.client, this.engine, this.service, this.sync);
  final Client client;
  final _Engine engine;
  final TranscriptionService service;
  final TranscriptSync sync;
}

const _config = TranscriptionConfig(
  model: TranscriptionModel.fast,
  language: null,
);

Future<void> _until(
  String what,
  bool Function() test, {
  Duration timeout = const Duration(seconds: 45),
}) async {
  final end = DateTime.now().add(timeout);
  while (!test()) {
    if (DateTime.now().isAfter(end)) throw TimeoutException(what);
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
}

Future<Client> _login(String name) async {
  final client = Client(
    'sync-$name',
    database: await MatrixSdkDatabase.init(
      'sync-$name',
      database: await databaseFactoryFfi.openDatabase(inMemoryDatabasePath),
      sqfliteFactory: databaseFactoryFfi,
    ),
  );
  await client.checkHomeserver(Uri.parse('http://$homeserver'));
  await client.login(
    LoginType.mLoginPassword,
    identifier: AuthenticationUserIdentifier(user: user1Name),
    password: user1Pw,
    initialDeviceDisplayName: name,
  );
  await client.roomsLoading;
  await client.onSync.stream.first;
  return client;
}

Future<_Device> _device(Client client, SharedPreferences prefs) async {
  final dir = await Directory.systemTemp.createTemp('sync_models');
  await File(
    '${dir.path}/${TranscriptionModel.fast.fileName}',
  ).writeAsBytes([1]);
  final models = TranscriptionModelManager(
    directory: dir,
    specFor: (_) => const ModelSpec(sizeBytes: 1, sha256: ''),
  );
  final engine = _Engine();
  final service = TranscriptionService(
    engine: engine,
    models: models,
    store: MemoryTranscriptStore(),
    conditions: _Conditions(),
  );
  await service.init();
  final sync = TranscriptSync(client: client, service: service, prefs: prefs);
  final hub = TranscriptSyncHub()..add(client.userID!, sync);
  service.coordinator = hub;
  return _Device(client, engine, service, sync);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late _Device a;
  late _Device b;
  late String user;
  var n = 0;

  String newKey() =>
      '$user|\$voice${DateTime.now().millisecondsSinceEpoch}${n++}';

  TranscriptionTarget target(String key) => TranscriptionTarget(
    roomId: '!source:localhost',
    eventId: key.split('|').last,
    duration: const Duration(seconds: 2),
  );

  Future<void> enqueue(_Device d, String key) => d.service.enqueue(
    key: key,
    loadAudio: () async => Uint8List.fromList(key.codeUnits),
    config: _config,
    target: target(key),
  );

  setUpAll(() async {
    await vod.init();
    sqfliteFfiInit();
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final clientA = await _login('Device A');
    final clientB = await _login('Device B');
    user = clientA.userID!;
    await _until(
      'devices know each other',
      () =>
          (clientA.userDeviceKeys[user]?.deviceKeys.containsKey(
                clientB.deviceID,
              ) ??
              false) &&
          (clientB.userDeviceKeys[user]?.deviceKeys.containsKey(
                clientA.deviceID,
              ) ??
              false),
    );
    a = await _device(clientA, prefs);
    await a.sync.start();
    String? pointer(Client c) => c
        .accountData[TranscriptSync.pointerType]
        ?.content
        .tryGet<String>('room_id');
    await _until('A sees its room pointer', () => pointer(clientA) != null);
    final roomId = pointer(clientA);
    await _until(
      'device B sees the sync room',
      () =>
          clientB.accountData[TranscriptSync.pointerType]?.content
                  .tryGet<String>('room_id') ==
              roomId &&
          clientB.getRoomById(RoomId(roomId!))?.membership == Membership.join,
    );
    b = await _device(clientB, prefs);
    await b.sync.start();
  });

  testWidgets('the sync room is encrypted and marked as hidden', (_) async {
    final roomId = a.client.accountData[TranscriptSync.pointerType]!.content
        .tryGet<String>('room_id')!;
    final room = a.client.getRoomById(RoomId(roomId))!;
    expect(room.encrypted, isTrue);
    expect(room.isTranscriptSyncRoom, isTrue);
  });

  testWidgets('a transcript made on one device appears on the other', (
    _,
  ) async {
    final key = newKey();
    await enqueue(a, key);
    await _until('A starts', () => a.engine.runs.containsKey(key));
    a.engine.runs[key]!.finish('bonjour depuis A');
    await _until(
      'B receives it',
      () => b.service.transcriptFor(key)?.text == 'bonjour depuis A',
    );
    expect(b.service.transcriptFor(key)!.device, 'Device A');
    expect(a.service.transcriptFor(key)!.syncEventId, isNotNull);
  });

  testWidgets('only one device runs a message both queued', (_) async {
    final key = newKey();
    await Future.wait([enqueue(a, key), enqueue(b, key)]);
    await _until(
      'someone starts',
      () => a.engine.runs.containsKey(key) || b.engine.runs.containsKey(key),
    );
    await Future<void>.delayed(const Duration(seconds: 12));
    final runners = [
      if (a.engine.runs.containsKey(key)) a,
      if (b.engine.runs.containsKey(key)) b,
    ];
    expect(runners, hasLength(1));
    final winner = runners.single;
    final other = identical(winner, a) ? b : a;
    expect(other.service.remoteClaimFor(key), isNotNull);
    winner.engine.runs[key]!.finish('une seule fois');
    await _until(
      'the other device gets the result',
      () => other.service.transcriptFor(key)?.text == 'une seule fois',
    );
    expect(other.service.remoteClaimFor(key), isNull);
  });

  testWidgets('a failed job releases its claim on the other device', (_) async {
    final key = newKey();
    await enqueue(a, key);
    await _until('A starts', () => a.engine.runs.containsKey(key));
    await _until(
      'B sees the claim',
      () => b.service.remoteClaimFor(key)?.deviceName == 'Device A',
    );
    a.engine.runs[key]!.fail();
    await _until(
      'B sees the release',
      () => b.service.remoteClaimFor(key) == null,
    );
  });

  testWidgets('deleting a transcript deletes it on the other device', (
    _,
  ) async {
    final key = newKey();
    await enqueue(a, key);
    await _until('A starts', () => a.engine.runs.containsKey(key));
    a.engine.runs[key]!.finish('à supprimer');
    await _until(
      'B receives it',
      () => b.service.transcriptFor(key)?.text == 'à supprimer',
    );
    await a.service.delete(key, tombstone: true);
    await _until('B drops it', () => b.service.transcriptFor(key) == null);
  });
}
