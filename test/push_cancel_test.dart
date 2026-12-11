// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/notifications/push_helper.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

class FakeNotificationsPlugin implements FlutterLocalNotificationsPlugin {
  final cancelled = <int>[];
  var active = <ActiveNotification>[];

  @override
  Future<List<ActiveNotification>> getActiveNotifications() async => active;

  @override
  Future<void> cancel({required int id, String? tag}) async {
    cancelled.add(id);
    active = active.where((n) => n.id != id).toList();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  group('cancel logic', () {
    ActiveNotification active(int id, String client, String room) =>
        ActiveNotification(
          id: id,
          groupKey: client,
          payload: '$client|$room|\$event',
        );

    test('unread count is read from nested counts and flat FCM data', () {
      expect(
        PushNotification.fromJson({
          'counts': {'unread': 0},
        }).unreadCount,
        0,
      );
      expect(PushNotification.fromJson({'unread': '0'}).unreadCount, 0);
      expect(PushNotification.fromJson({'unread': '3'}).unreadCount, 3);
      expect(
        PushNotification.fromJson({'room_id': '!a:b'}).unreadCount,
        isNull,
      );
    });

    test('cancelRoomNotifications cancels only that room and client', () async {
      final plugin = FakeNotificationsPlugin();
      await cancelRoomNotifications(plugin, 'c1', '!a:b');
      expect(plugin.cancelled, ['c1_!a:b'.hashCode]);
    });

    test('cancelClientNotifications keeps other clients', () async {
      final plugin = FakeNotificationsPlugin()
        ..active = [
          active(1, 'c1', '!a:b'),
          active(2, 'c1', '!c:d'),
          active(3, 'c2', '!a:b'),
          const ActiveNotification(id: 4, groupKey: 'c1'),
        ];
      await cancelClientNotifications(plugin, 'c1');
      expect(plugin.cancelled, [1, 2, 4]);
      expect(plugin.active.map((n) => n.id), [3]);
    });
  });
}
