// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/translation/server_translator.dart';
import 'package:fluffychat/translation/translation_manager.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/flutter_matrix_dart_sdk_database/builder.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/flutter_matrix_dart_sdk_database/cipher.dart';
import 'package:fluffychat/utils/transcription/device_conditions.dart';
import 'package:fluffychat/utils/transcription/engine_stub.dart'
    if (dart.library.ffi) 'package:fluffychat/utils/transcription/engine_ffi.dart';
import 'package:fluffychat/utils/transcription/model_manager.dart';
import 'package:fluffychat/utils/transcription/transcript_store.dart';
import 'package:fluffychat/utils/transcription/transcript_sync.dart';
import 'package:fluffychat/utils/transcription/transcription_model.dart';
import 'package:fluffychat/utils/transcription/transcription_service.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class TranscriptionProvider {
  TranscriptionProvider._();

  static TranscriptionService? _service;
  static Future<TranscriptionService?>? _starting;
  static final Map<String, StreamSubscription<Event>> _subs = {};
  static final Map<String, Client> _clients = {};
  static final TranscriptSyncHub syncHub = TranscriptSyncHub();

  static bool get isAvailableOnThisPlatform =>
      !kIsWeb &&
      (Platform.isAndroid ||
          Platform.isIOS ||
          Platform.isMacOS ||
          Platform.isLinux);

  static TranscriptionService? get current => _service;

  static String keyFor(Event event) =>
      '${keyPrefix(event.room.client.userID)}${event.eventId}';

  static String keyPrefix(String? userId) => '$userId|';

  static TranscriptionConfig get config {
    final language = AppSettings.transcriptionLanguage.value;
    return TranscriptionConfig(
      model: TranscriptionModel.fromName(AppSettings.transcriptionModel.value),
      language: language == 'auto' ? null : language,
    );
  }

  static Future<TranscriptionService?> ensure() =>
      _starting ??= _create().catchError((Object e, StackTrace s) {
        Logs().w('Unable to start local transcription', e, s);
        _starting = null;
        return null;
      });

  static Future<TranscriptionService?> _create() async {
    if (kIsWeb) return null;
    final tempDir = (await getTemporaryDirectory()).path;
    final engine = createNativeEngine(tempDir);
    if (!engine.isSupported) return null;

    final support = await getApplicationSupportDirectory();
    final conditions = PlatformDeviceConditions();
    final models = TranscriptionModelManager(
      directory: Directory(p.join(support.path, 'transcription_models')),
      isUnmetered: conditions.isUnmetered,
    );
    final store = await _openStore();
    final service = TranscriptionService(
      engine: engine,
      models: models,
      store: store,
      conditions: conditions,
      retention: const Duration(days: 90),
    );
    await service.init();
    _service = service;
    if (AppSettings.transcriptionSync.value) {
      for (final client in _clients.values) {
        _startSync(service, client);
      }
    }
    return service;
  }

  static Future<TranscriptStore> _openStore() async {
    final dir = await getDatabaseDirectory();
    final path = p.join(dir, 'hairy_transcripts.sqlite');
    final cipher = await getDatabaseCipher();
    final factory = createDatabaseFactoryFfi();

    Future<Database> open() async {
      final helper = cipher == null
          ? null
          : SQfLiteEncryptionHelper(
              factory: factory,
              path: path,
              cipher: cipher,
            );
      await helper?.ensureDatabaseFileEncrypted();
      return factory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 2,
          onCreate: SqliteTranscriptStore.onCreate,
          onUpgrade: SqliteTranscriptStore.onUpgrade,
          onConfigure: (db) =>
              helper?.applyPragmaKey(db, ensureIncrementalAutoVacuum: true),
        ),
      );
    }

    try {
      return SqliteTranscriptStore(await open());
    } catch (e, s) {
      Logs().w('Unable to open transcript cache, recreating it', e, s);
      final file = File(path);
      if (await file.exists()) await file.delete();
      return SqliteTranscriptStore(await open());
    }
  }

  /// Turns end-to-end encrypted transcript sync on or off for every account.
  static Future<void> setSyncEnabled(bool enabled) async {
    await AppSettings.transcriptionSync.setItem(enabled);
    final service = await ensure();
    if (service == null) return;
    for (final client in _clients.values) {
      if (enabled) {
        _startSync(service, client);
      } else {
        await _stopSync(client.userID);
      }
    }
    if (!enabled) service.coordinator = null;
  }

  static void _startSync(TranscriptionService service, Client client) {
    final userId = client.userID;
    if (userId == null || syncHub.has(userId)) return;
    final sync = TranscriptSync(
      client: client,
      service: service,
      prefs: AppSettings.store,
    );
    syncHub.add(userId, sync);
    service.coordinator ??= syncHub;
    TranslationManager.instance.remote ??= ServerTranslator(syncHub);
    unawaited(sync.start());
  }

  static Future<void> _stopSync(String? userId) async {
    if (userId == null) return;
    await AppSettings.store.remove(TranscriptSync.backfillKeyFor(userId));
    final sync = syncHub.remove(userId);
    await sync?.stop();
    sync?.dispose();
  }

  static void attach(Client client) {
    final name = client.clientName;
    _clients[name] = client;
    if (AppSettings.transcriptionSync.value) {
      final service = _service;
      if (service != null) {
        _startSync(service, client);
      } else if (isAvailableOnThisPlatform) {
        unawaited(ensure());
      }
    }
    _subs[name] ??= client.onTimelineEvent.stream
        .where((e) => e.type == EventTypes.Redaction && e.redacts != null)
        .listen((e) async {
          final service = await ensure();
          if (service == null) return;
          await service.delete('${keyPrefix(client.userID)}${e.redacts}');
        });
  }

  /// Stops working for a client that is still logged in, keeping its data.
  static Future<void> release(String clientName, String? userId) async {
    await _subs.remove(clientName)?.cancel();
    _clients.remove(clientName);
    await _stopSync(userId);
  }

  static Future<void> detach(String clientName, String? userId) async {
    await release(clientName, userId);
    if (kIsWeb) return;
    final service = await ensure();
    await service?.deleteWithPrefix(keyPrefix(userId));
  }
}
