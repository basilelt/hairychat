// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:fluffychat/utils/transcription/transcript_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  late TranscriptStore store;

  setUp(() async {
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 2,
        onCreate: SqliteTranscriptStore.onCreate,
      ),
    );
    store = SqliteTranscriptStore(db);
  });

  tearDown(() => store.close());

  Transcript t(String text, {DateTime? at}) => Transcript(
    text: text,
    language: 'fr',
    model: 'base-q5_1',
    createdAt: at ?? DateTime.now(),
  );

  test('stores, replaces and deletes transcripts', () async {
    expect(await store.get('k'), isNull);
    await store.put('k', t('un'));
    await store.put('k', t('deux'));
    final got = await store.get('k');
    expect(got?.text, 'deux');
    expect(got?.language, 'fr');
    expect(got?.model, 'base-q5_1');
    await store.delete('k');
    expect(await store.get('k'), isNull);
  });

  test(
    'prefix deletion is exact and does not treat % or _ as wildcards',
    () async {
      await store.put('@a_b:x|1', t('1'));
      await store.put('@aXb:x|1', t('2'));
      await store.put('@a_b:x|2', t('3'));
      await store.deleteWithPrefix('@a_b:x|');
      expect(await store.get('@a_b:x|1'), isNull);
      expect(await store.get('@a_b:x|2'), isNull);
      expect(await store.get('@aXb:x|1'), isNotNull);
    },
  );

  test('deleteOlderThan keeps recent entries', () async {
    await store.put('old', t('o', at: DateTime(2020)));
    await store.put('new', t('n'));
    await store.deleteOlderThan(DateTime(2024));
    expect(await store.get('old'), isNull);
    expect(await store.get('new'), isNotNull);
  });

  test('keeps the device and synced event id', () async {
    await store.put(
      'k',
      Transcript(
        text: 'x',
        language: 'fr',
        model: 'm',
        createdAt: DateTime.now(),
        device: 'Laptop',
        syncEventId: r'$e',
      ),
    );
    final got = await store.get('k');
    expect(got?.device, 'Laptop');
    expect(got?.syncEventId, r'$e');
  });

  test('upgrades a version 1 database', () async {
    final path = '${(await Directory.systemTemp.createTemp()).path}/t.db';
    final v1 = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) => db.execute(
          'CREATE TABLE transcripts (key TEXT PRIMARY KEY NOT NULL, '
          'text TEXT NOT NULL, language TEXT NOT NULL, model TEXT NOT NULL, '
          'created_at INTEGER NOT NULL)',
        ),
      ),
    );
    await v1.insert('transcripts', {
      'key': 'k',
      'text': 'x',
      'language': 'fr',
      'model': 'm',
      'created_at': 0,
    });
    await v1.close();
    final v2 = SqliteTranscriptStore(
      await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 2,
          onCreate: SqliteTranscriptStore.onCreate,
          onUpgrade: SqliteTranscriptStore.onUpgrade,
        ),
      ),
    );
    expect((await v2.get('k'))?.text, 'x');
    expect((await v2.get('k'))?.device, isNull);
    await v2.close();
  });
}
