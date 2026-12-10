// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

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
        version: 1,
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
}
