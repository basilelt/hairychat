// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<({String? result, List<String> writes, int legacyReads})> run({
    required bool mac,
    String? current,
    String? legacy,
    bool legacyThrows = false,
  }) async {
    final writes = <String>[];
    var legacyReads = 0;
    final result = await migrateMacKeychainValue(
      isMacOS: mac,
      readCurrent: () async => current,
      readLegacy: () async {
        legacyReads++;
        if (legacyThrows) throw Exception('-34018');
        return legacy;
      },
      writeCurrent: (v) async => writes.add(v),
    );
    return (result: result, writes: writes, legacyReads: legacyReads);
  }

  test(
    'uses the current keychain value without touching the old one',
    () async {
      final r = await run(mac: true, current: 'new', legacy: 'old');
      expect(r.result, 'new');
      expect(r.legacyReads, 0);
      expect(r.writes, isEmpty);
    },
  );

  test('moves a value from the data protection keychain once', () async {
    final r = await run(mac: true, legacy: 'old');
    expect(r.result, 'old');
    expect(r.writes, ['old']);
  });

  test('a failing old keychain, the usual ad-hoc case, yields null', () async {
    final r = await run(mac: true, legacyThrows: true);
    expect(r.result, isNull);
    expect(r.writes, isEmpty);
  });

  test('other platforms never read the old keychain', () async {
    final r = await run(mac: false, legacy: 'old');
    expect(r.result, isNull);
    expect(r.legacyReads, 0);
  });
}
