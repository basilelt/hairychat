// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/notifications/push_helper.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'utils/set_up_vodozemac.dart';

final homeserver = Uri.parse(
  Platform.environment['HAIRY_TEST_SYNAPSE'] ?? 'http://localhost:18109',
);

class RecordedNotification {
  final int id;
  final String? title, body, payload;
  RecordedNotification(this.id, this.title, this.body, this.payload);
}

class FakeNotificationsPlugin implements FlutterLocalNotificationsPlugin {
  final shown = <RecordedNotification>[];
  var cancelledAll = false;
  final cancelled = <int>[];
  var active = <ActiveNotification>[];

  @override
  Future<void> show({
    required int id,
    String? title,
    String? body,
    NotificationDetails? notificationDetails,
    String? payload,
  }) async => shown.add(RecordedNotification(id, title, body, payload));

  @override
  Future<void> cancelAll() async => cancelledAll = true;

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

class FlakyHttpClient extends http.BaseClient {
  final _inner = http.Client();
  Duration delay = Duration.zero;
  bool offline = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (offline) throw const SocketException('Network is unreachable');
    if (delay > Duration.zero) await Future.delayed(delay);
    return _inner.send(request);
  }
}

var _dbCounter = 0;

Future<(Client, FlakyHttpClient)> newClient(String name) async {
  final http = FlakyHttpClient();
  final client = Client(
    name,
    httpClient: http,
    database: await MatrixSdkDatabase.init(
      '$name${_dbCounter++}',
      database: await databaseFactoryFfi.openDatabase(
        ':memory:',
        options: OpenDatabaseOptions(singleInstance: false),
      ),
      sqfliteFactory: databaseFactoryFfi,
    ),
    shareKeysWith: ShareKeysWith.all,
    onSoftLogout: (c) => c.refreshAccessToken(),
    supportedLoginTypes: {AuthenticationTypes.password},
  )..backgroundSync = false;
  await client.checkHomeserver(homeserver);
  final user = '${name.toLowerCase()}${Random().nextInt(1 << 30)}';
  await client.register(
    username: user,
    password: 'Passw0rd-$user',
    initialDeviceDisplayName: name,
    auth: AuthenticationData(type: 'm.login.dummy'),
    refreshToken: true,
  );
  return (client, http);
}

Future<void> sync(Client c) => c.oneShotSync(timeout: Duration.zero);

Future<Room> roomOf(Client c, String roomId) async {
  for (var i = 0; i < 50; i++) {
    final room = c.getRoomById(RoomId(roomId));
    if (room != null && room.membership == Membership.join) return room;
    await sync(c);
    await Future.delayed(const Duration(milliseconds: 100));
  }
  throw StateError('${c.userID} never saw $roomId');
}

class Scenario {
  late Client alice, bob;
  late FlakyHttpClient bobHttp;
  late String roomId, eventId;
}

Future<Scenario> setUpScenario({
  required bool encrypted,
  required bool bobSyncsMessage,
}) async {
  final s = Scenario();
  s.alice = (await newClient('Alice')).$1;
  final bob = await newClient('Bob');
  s.bob = bob.$1;
  s.bobHttp = bob.$2;
  await sync(s.alice);
  await sync(s.bob);

  s.roomId = await s.alice.createRoom(
    invite: [s.bob.userID!],
    isDirect: true,
    preset: CreateRoomPreset.trustedPrivateChat,
    initialState: [
      if (encrypted)
        StateEvent(
          type: EventTypes.Encryption,
          content: {'algorithm': 'm.megolm.v1.aes-sha2'},
        ),
    ],
  );
  await s.bob.joinRoom(s.roomId);
  await roomOf(s.bob, s.roomId);
  final aliceRoom = await roomOf(s.alice, s.roomId);
  for (var i = 0; i < 50; i++) {
    final members = await aliceRoom.requestParticipants();
    if (members.any((m) => m.id == s.bob.userID)) break;
    await sync(s.alice);
    await Future.delayed(const Duration(milliseconds: 100));
  }
  await s.alice.updateUserDeviceKeys();

  final id = await aliceRoom.sendTextEvent('hello bob');
  s.eventId = id!;
  if (bobSyncsMessage) {
    await sync(s.bob);
    await sync(s.bob);
  }
  return s;
}

Future<(FakeNotificationsPlugin, Duration)> runPush(
  Scenario s, {
  Map<String, Object?>? extra,
}) async {
  final plugin = FakeNotificationsPlugin();
  final l10n = await L10n.delegate.load(const Locale('en'));
  final watch = Stopwatch()..start();
  await pushHelper(
    PushNotification.fromJson({
      'room_id': s.roomId,
      'event_id': s.eventId,
      'counts': {'unread': 1},
      'devices': [],
      ...?extra,
    }),
    clients: [s.bob],
    l10n: l10n,
    flutterLocalNotificationsPlugin: plugin,
  );
  return (plugin, watch.elapsed);
}

void main() {
  late bool serverUp;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null;
    sqfliteFfiInit();
    await setUpVodozemac();
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    try {
      final r = await http.get(homeserver.resolve('/_matrix/client/versions'));
      serverUp = r.statusCode == 200;
    } catch (_) {
      serverUp = false;
    }
    if (!serverUp && Platform.environment.containsKey('HAIRY_TEST_SYNAPSE')) {
      fail('HAIRY_TEST_SYNAPSE is set but $homeserver is unreachable');
    }
  });

  void check(String name, Future<void> Function() body) {
    test(name, () async {
      if (!serverUp) {
        markTestSkipped('No Synapse at $homeserver (HAIRY_TEST_SYNAPSE)');
        return;
      }
      await body();
    }, timeout: const Timeout(Duration(minutes: 2)));
  }

  void expectContent(FakeNotificationsPlugin plugin, Duration took) {
    // ignore: avoid_print
    print('handler took ${took.inMilliseconds} ms');
    expect(plugin.shown, hasLength(1));
    final n = plugin.shown.single;
    expect(n.body, 'hello bob');
    expect(n.title, isNot(contains('New message')));
    expect(n.payload, contains(n.payload!.split('|')[1]));
  }

  check('a) unencrypted message', () async {
    final s = await setUpScenario(encrypted: false, bobSyncsMessage: false);
    final (plugin, took) = await runPush(s);
    expectContent(plugin, took);
  });

  check('b) encrypted, key already known', () async {
    final s = await setUpScenario(encrypted: true, bobSyncsMessage: true);
    final (plugin, took) = await runPush(s);
    expectContent(plugin, took);
  });

  check('c) encrypted, key only arrives via sync', () async {
    final s = await setUpScenario(encrypted: true, bobSyncsMessage: false);
    final (plugin, took) = await runPush(s);
    expectContent(plugin, took);
  });

  check('d) expired access token, key via sync', () async {
    final s = await setUpScenario(encrypted: true, bobSyncsMessage: false);
    s.bob.accessToken = 'syt_invalid';
    final (plugin, took) = await runPush(s);
    expectContent(plugin, took);
  });

  check('e) slow network (1.5 s per request), key via sync', () async {
    final s = await setUpScenario(encrypted: true, bobSyncsMessage: false);
    s.bobHttp.delay = const Duration(milliseconds: 1500);
    final (plugin, took) = await runPush(s);
    expectContent(plugin, took);
    expect(took, lessThan(pushTotalBudget));
  });

  check('f) offline: partial notification with real room name', () async {
    final s = await setUpScenario(encrypted: true, bobSyncsMessage: false);
    s.bobHttp.offline = true;
    final (plugin, _) = await runPush(s);
    expect(plugin.shown, hasLength(1));
    final n = plugin.shown.single;
    expect(n.title, isNot(contains('New message')));
    expect(n.body, 'Encrypted message');
  });

  check('g) clearing push cancels notifications', () async {
    final s = await setUpScenario(encrypted: false, bobSyncsMessage: false);
    final plugin = FakeNotificationsPlugin();
    await pushHelper(
      PushNotification.fromJson({
        'counts': {'unread': 0},
        'devices': [],
      }),
      clients: [s.bob],
      l10n: await L10n.delegate.load(const Locale('en')),
      flutterLocalNotificationsPlugin: plugin,
    );
    expect(plugin.cancelledAll, isTrue);
  });

  check(
    'h) clearing push with flat unread=0 in background cancels client',
    () async {
      final s = await setUpScenario(encrypted: false, bobSyncsMessage: false);
      final plugin = FakeNotificationsPlugin()
        ..active = [
          ActiveNotification(
            id: 1,
            groupKey: s.bob.clientName,
            payload: '${s.bob.clientName}|${s.roomId}|${s.eventId}',
          ),
        ];
      await pushHelper(
        PushNotification.fromJson({'unread': '0', 'devices': []}),
        l10n: await L10n.delegate.load(const Locale('en')),
        flutterLocalNotificationsPlugin: plugin,
      );
      expect(plugin.cancelled, contains(1));
    },
  );
}
