// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/room_mute.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  const roomId = '!room:example.org';

  Future<Room> roomWithRules(Map<String, Object?> global) async {
    final client = Client(
      'room mute test',
      httpClient: FakeMatrixApi(),
      database: await MatrixSdkDatabase.init(
        'test',
        database: await databaseFactoryFfi.openDatabase(':memory:'),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
    client.accountData['m.push_rules'] = BasicEvent(
      type: 'm.push_rules',
      content: {'global': global},
    );
    return Room(id: RoomId(roomId), client: client);
  }

  final mutedOverride = {
    'rule_id': roomId,
    'enabled': true,
    'default': false,
    'actions': <String>[],
    'conditions': [
      {'kind': 'event_match', 'key': 'room_id', 'pattern': roomId},
    ],
  };
  final mentionsRoom = {
    'rule_id': roomId,
    'enabled': true,
    'default': false,
    'actions': <String>[],
  };

  test('no rule means notifications are on', () async {
    final room = await roomWithRules({});
    expect(room.pushRuleState, PushRuleState.notify);
    expect(room.isNotificationsSilenced, isFalse);
    expect(room.muteActionIcon, Icons.notifications_on_outlined);
  });

  test('override rule with empty actions is a full mute', () async {
    final room = await roomWithRules({
      'override': [mutedOverride],
    });
    expect(room.pushRuleState, PushRuleState.dontNotify);
    expect(room.isNotificationsSilenced, isTrue);
    expect(room.muteActionIcon, Icons.notifications_off_outlined);
  });

  test('room rule with empty actions is mentions only', () async {
    final room = await roomWithRules({
      'room': [mentionsRoom],
    });
    expect(room.pushRuleState, PushRuleState.mentionsOnly);
    expect(room.isNotificationsSilenced, isTrue);
    expect(room.muteActionIcon, Icons.alternate_email);
  });
}
