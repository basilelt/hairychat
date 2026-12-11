// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/space_descendants.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// ignore_for_file: invalid_use_of_internal_member

void main() {
  test('collects rooms of nested spaces and survives cycles', () async {
    final client = Client(
      'space descendants test',
      httpClient: FakeMatrixApi(),
      database: await MatrixSdkDatabase.init(
        'test',
        database: await databaseFactoryFfi.openDatabase(':memory:'),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
    Room space(String id, List<String> children) {
      final room = Room(id: RoomId(id), client: client);
      room.setState(
        StrippedStateEvent(
          type: EventTypes.RoomCreate,
          content: {'type': RoomCreationTypes.mSpace},
          senderId: UserId('@a:x'),
          stateKey: '',
        ),
      );
      for (final child in children) {
        room.setState(
          StrippedStateEvent(
            type: EventTypes.SpaceChild,
            content: {
              'via': ['x'],
            },
            senderId: UserId('@a:x'),
            stateKey: child,
          ),
        );
      }
      return room;
    }

    final root = space('!discord:x', ['!guild:x', '!dm:x']);
    client.rooms = [
      root,
      space('!guild:x', ['!general:x', '!discord:x']),
    ];

    expect(root.descendantRoomIds, {'!guild:x', '!general:x', '!dm:x'});
  });
}
