// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fluffychat/translation/server_translator.dart';
import 'package:fluffychat/translation/translation_manager.dart';
import 'package:fluffychat/utils/transcription/device_conditions.dart';
import 'package:fluffychat/utils/transcription/model_manager.dart';
import 'package:fluffychat/utils/transcription/transcript_store.dart';
import 'package:fluffychat/utils/transcription/transcript_sync.dart';
import 'package:fluffychat/utils/transcription/transcription_engine.dart';
import 'package:fluffychat/utils/transcription/transcription_model.dart';
import 'package:fluffychat/utils/transcription/transcription_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_vodozemac/flutter_vodozemac.dart' as vod;
import 'package:hairy_translate/hairy_translate.dart';
import 'package:integration_test/integration_test.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../data/environment_constants.dart';

const _voice = String.fromEnvironment('VOICE_FILE');
const _serverDevice = String.fromEnvironment(
  'SERVER_DEVICE',
  defaultValue: 'HAIRYSRV',
);

class _Engine implements TranscriptionEngine {
  final started = <String>[];

  @override
  bool get isSupported => true;

  @override
  TranscriptionRun start({
    required String modelPath,
    required Uint8List audio,
    String? language,
  }) => throw StateError('the phone must not transcribe');

  @override
  Future<void> dispose() async {}
}

class _Conditions implements DeviceConditions {
  @override
  Future<bool> isBatteryConstrained() async => false;

  @override
  Future<bool> isUnmetered() async => true;
}

Future<void> _until(
  String what,
  bool Function() test, {
  Duration timeout = const Duration(seconds: 90),
}) async {
  final end = DateTime.now().add(timeout);
  while (!test()) {
    if (DateTime.now().isAfter(end)) throw TimeoutException(what);
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
}

Future<Client> _login(String name, String user, String password) async {
  final client = Client(
    'cross-$name',
    database: await MatrixSdkDatabase.init(
      'cross-$name',
      database: await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(singleInstance: false),
      ),
      sqfliteFactory: databaseFactoryFfi,
    ),
  );
  await client.checkHomeserver(Uri.parse('http://$homeserver'));
  await client.login(
    LoginType.mLoginPassword,
    identifier: AuthenticationUserIdentifier(user: user),
    password: password,
    initialDeviceDisplayName: name,
  );
  await client.roomsLoading;
  await _until('$name synced', () => client.prevBatch != null);
  return client;
}

TranslationSource _plain(Event e) =>
    TranslationSource(e.calcUnlocalizedBody(hideReply: true), false);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Client phone;
  late Client bob;
  late Room dm;
  late TranscriptionService service;
  late TranscriptSync sync;
  late TranscriptSyncHub hub;

  setUpAll(() async {
    await vod.init();
    sqfliteFfiInit();
    SharedPreferences.setMockInitialValues({});
    phone = await _login('Phone', user1Name, user1Pw);
    bob = await _login('Bob', user2Name, user2Pw);

    final dir = await Directory.systemTemp.createTemp('cross_models');
    await File(
      '${dir.path}/${TranscriptionModel.fast.fileName}',
    ).writeAsBytes([1]);
    service = TranscriptionService(
      engine: _Engine(),
      models: TranscriptionModelManager(
        directory: dir,
        specFor: (_) => const ModelSpec(sizeBytes: 1, sha256: ''),
      ),
      store: MemoryTranscriptStore(),
      conditions: _Conditions(),
    );
    await service.init();
    sync = TranscriptSync(
      client: phone,
      service: service,
      prefs: await SharedPreferences.getInstance(),
    );
    hub = TranscriptSyncHub()..add(phone.userID!, sync);
    service.coordinator = hub;
    await sync.start();
    await _until(
      'the phone knows the server device',
      () => sync.server?.deviceId == _serverDevice,
    );
    final roomId = await bob.startDirectChat(
      phone.userID!,
      enableEncryption: true,
    );
    await _until(
      'the phone is invited',
      () => phone.getRoomById(RoomId(roomId)) != null,
    );
    await phone.getRoomById(RoomId(roomId))!.join();
    await _until(
      'bob sees the phone in the room',
      () =>
          bob
              .getRoomById(RoomId(roomId))
              ?.getParticipants()
              .any(
                (u) => u.id == phone.userID && u.membership == Membership.join,
              ) ??
          false,
    );
    dm = bob.getRoomById(RoomId(roomId))!;
  });

  testWidgets('the server advertises transcription and translation', (_) async {
    expect(sync.transcriptionStatus, ServerStatus.online);
    expect(sync.translationStatus, ServerStatus.online);
    expect(sync.server!.languages, containsAll(['en', 'fr']));
  });

  testWidgets('a voice message is transcribed by the server, not the phone', (
    _,
  ) async {
    final bytes = await File(_voice).readAsBytes();
    final eventId = await dm.sendFileEvent(
      MatrixAudioFile(bytes: bytes, name: 'voice.ogg', mimeType: 'audio/ogg'),
      extraContent: {
        'info': {'duration': 3761, 'mimetype': 'audio/ogg'},
        'org.matrix.msc3245.voice': <String, Object?>{},
      },
    );
    final key = '${phone.userID}|$eventId';
    final target = TranscriptionTarget(
      roomId: dm.id,
      eventId: eventId!,
      duration: const Duration(milliseconds: 3761),
    );
    final queued = await service.enqueueAutomatically(
      key: key,
      loadAudio: () async => bytes,
      config: const TranscriptionConfig(
        model: TranscriptionModel.fast,
        language: null,
      ),
      target: target,
    );
    expect(queued, isFalse);
    await _until(
      'the transcript arrives on the phone',
      () => service.transcriptFor(key) != null,
    );
    final t = service.transcriptFor(key)!;
    expect(t.text.toLowerCase(), contains('adresse'));
    expect(t.device, isNot(phone.deviceID));
    expect(service.remoteClaimFor(key), isNull);
  });

  testWidgets('a message the server cannot handle shows its failure', (
    _,
  ) async {
    final key = '${phone.userID}|\$doesnotexist';
    final sent = await service.sendToServer(
      key,
      TranscriptionTarget(roomId: dm.id, eventId: r'$doesnotexist'),
    );
    expect(sent, isTrue);
    expect(service.isWaitingForServer(key), isTrue);
    await _until(
      'the failure reaches the phone',
      () => service.remoteFailureFor(key) != null,
    );
    expect(service.remoteFailureFor(key)!.reason, 'not_found');
    expect(service.isWaitingForServer(key), isFalse);
  });

  testWidgets('text and edited messages are translated by the server', (
    _,
  ) async {
    final translator = ServerTranslator(hub);
    final phoneRoom = phone.getRoomById(RoomId(dm.id))!;

    final textId = await dm.sendTextEvent(
      'Bonjour, est-ce que tu viens dîner ce soir ?',
    );
    await _until(
      'the phone decrypts the message',
      () => phone.getRoomById(RoomId(dm.id))?.lastEvent?.eventId == textId,
    );
    final original = (await phoneRoom.getEventById(EventId(textId!)))!;
    expect(translator.statusFor(original), ServerStatus.online);
    final result = await translator.translate(original, _plain(original), 'en');
    expect(result.outcome, TranslationOutcome.translated);
    expect(result.source, 'fr');
    expect(result.html!.toLowerCase(), contains('dinner'));

    final editId = await dm.sendTextEvent(
      '* Bonjour, tu viens déjeuner demain ?',
      editEventId: EventId(textId),
    );
    await _until(
      'the phone decrypts the edit',
      () => phone.getRoomById(RoomId(dm.id))?.lastEvent?.eventId == editId,
    );
    final edit = (await phoneRoom.getEventById(EventId(editId!)))!;
    final display = Event.fromJson({
      ...edit.toJson(),
      'content': edit.content['m.new_content'],
    }, phoneRoom);
    expect(display.eventId, editId);
    final edited = await translator.translate(display, _plain(display), 'en');
    expect(edited.html!.toLowerCase(), contains('lunch'));
    expect(edited.html, isNot(startsWith('*')));

    final same = await translator.translate(original, _plain(original), 'fr');
    expect(same.outcome, TranslationOutcome.sameLanguage);
    translator.dispose();
  });
}
