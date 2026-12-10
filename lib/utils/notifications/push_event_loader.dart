// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:matrix/matrix.dart';

const pushEventLoadBudget = Duration(seconds: 14);

/// Loads (and decrypts) the event of an `event_id_only` push notification.
///
/// On top of [Client.getEventByPushNotification] this refreshes an expired or
/// revoked-but-refreshable access token and, if the megolm key is still
/// missing, waits within [budget] for the to-device message carrying it to
/// arrive via /sync (and asks key backup) before giving up. A still encrypted
/// event is returned as is, so the caller can show the sender and room.
Future<Event?> loadPushEvent(
  Client client,
  PushNotification notification, {
  Duration budget = pushEventLoadBudget,
}) async {
  final deadline = DateTime.now().add(budget);
  Duration left() {
    final d = deadline.difference(DateTime.now());
    return d.isNegative ? Duration.zero : d;
  }

  Duration serverTimeout() {
    final d = left();
    return d < const Duration(seconds: 6) ? d : const Duration(seconds: 6);
  }

  Future<Event?> fetch() => client.getEventByPushNotification(
    notification,
    storeInDatabase: false,
    timeoutForServerRequests: serverTimeout(),
  );

  Event? event;
  try {
    event = await fetch();
  } on MatrixException catch (e) {
    if (e.error != MatrixError.M_UNKNOWN_TOKEN) rethrow;
    Logs().w('Push helper: access token rejected, refreshing it', e);
    await client.refreshAccessToken().timeout(left());
    event = await fetch();
  }

  if (event == null || event.type != EventTypes.Encrypted) return event;

  final encryption = client.encryption;
  final room = event.room;
  if (encryption == null) return event;

  var attempt = 0;
  while (left() > Duration.zero) {
    attempt++;
    try {
      await client
          .oneShotSync(timeout: Duration.zero)
          .timeout(
            left() < const Duration(seconds: 8)
                ? left()
                : const Duration(seconds: 8),
          );
    } catch (e) {
      Logs().v('Push helper: sync while waiting for the room key failed', e);
    }
    MatrixEvent? raw;
    try {
      raw = await client
          .getOneRoomEvent(room.id, event.eventId)
          .timeout(serverTimeout());
    } catch (e) {
      Logs().v('Push helper: unable to refetch event', e);
    }
    final encrypted = raw == null
        ? event
        : Event.fromMatrixEvent(raw, room, status: EventStatus.sent);
    final decrypted = await encryption.decryptRoomEvent(
      encrypted,
      waitForKeyBackupAndRetry: attempt == 1,
    );
    if (decrypted.type != EventTypes.Encrypted) return decrypted;
    if (attempt >= 4) break;
    const wait = Duration(seconds: 1);
    if (left() <= wait) break;
    await Future.delayed(wait);
  }
  return event;
}
