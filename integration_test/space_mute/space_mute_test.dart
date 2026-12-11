// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/chat_list/space_view.dart';
import 'package:fluffychat/pages/intro/intro_page.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/environment_constants.dart';
import '../utils/fluffy_chat_tester.dart';

const shotsDir = String.fromEnvironment(
  'SHOTS_DIR',
  defaultValue: '/tmp/hairy-space-mute-shots',
);
const theme = String.fromEnvironment('THEME', defaultValue: 'light');
const seedDir = String.fromEnvironment(
  'SEED_OUT',
  defaultValue: '/tmp/hairy-space-mute-seed',
);

Future<void> pumpFor(WidgetTester t, Duration d) async {
  final end = DateTime.now().add(d);
  while (DateTime.now().isBefore(end)) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<void> until(
  WidgetTester t,
  String what,
  FutureOr<bool> Function() test, {
  Duration timeout = const Duration(seconds: 60),
}) async {
  final end = DateTime.now().add(timeout);
  while (!await test()) {
    if (DateTime.now().isAfter(end)) throw Exception('Timed out: $what');
    await t.pump(const Duration(milliseconds: 100));
  }
}

var windowSize = '1280x720';

Future<void> setSize(WidgetTester t, int w, int h) async {
  windowSize = '${w}x$h';
  final windows = await Process.run('xdotool', [
    'search',
    '--onlyvisible',
    '--class',
    '.',
  ]);
  for (final id in (windows.stdout as String).trim().split('\n')) {
    if (id.isEmpty) continue;
    await Process.run('xdotool', ['windowsize', id, '$w', '$h']);
  }
  await pumpFor(t, const Duration(seconds: 1));
}

Future<void> shot(WidgetTester t, String name) async {
  await pumpFor(t, const Duration(milliseconds: 700));
  await Directory(shotsDir).create(recursive: true);
  await Process.run('import', [
    '-window',
    'root',
    '-crop',
    '$windowSize+0+0',
    '$shotsDir/$name-$theme.png',
  ]);
}

final base = Uri.parse('http://$homeserver');

Future<Map<String, Object?>> serverJson(
  String method,
  String path,
  String token, [
  Object? body,
]) async {
  final http = HttpClient();
  try {
    final req = await http.openUrl(method, base.resolve(path));
    req.headers.set('authorization', 'Bearer $token');
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
    }
    final res = await req.close();
    final text = await res.transform(utf8.decoder).join();
    if (res.statusCode >= 300) throw Exception('$method $path: $text');
    return jsonDecode(text.isEmpty ? '{}' : text) as Map<String, Object?>;
  } finally {
    http.close();
  }
}

Future<String> loginToken(String user, String pw) async {
  final http = HttpClient();
  try {
    final req = await http.postUrl(base.resolve('/_matrix/client/v3/login'));
    req.headers.contentType = ContentType.json;
    req.write(
      jsonEncode({
        'type': 'm.login.password',
        'identifier': {'type': 'm.id.user', 'user': user},
        'password': pw,
      }),
    );
    final res = await req.close();
    final body = jsonDecode(await res.transform(utf8.decoder).join());
    return (body as Map)['access_token'] as String;
  } finally {
    http.close();
  }
}

enum ServerLevel { all, mentions, mute }

ServerLevel serverLevel(Map<String, Object?> rules, String roomId) {
  final global = rules['global'] as Map;
  bool silent(Map rule) {
    final actions = (rule['actions'] as List).where((a) => a != 'dont_notify');
    return actions.isEmpty;
  }

  for (final rule in (global['override'] as List).cast<Map>()) {
    if (rule['rule_id'] == roomId && silent(rule)) return ServerLevel.mute;
  }
  for (final rule in (global['room'] as List).cast<Map>()) {
    if (rule['rule_id'] == roomId && silent(rule)) return ServerLevel.mentions;
  }
  return ServerLevel.all;
}

Future<void> main() async {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Muting a space applies, restores and auto-mutes rooms', (
    widgetTester,
  ) async {
    final seed =
        jsonDecode(File('$seedDir/space_mute.json').readAsStringSync())
            as Map<String, dynamic>;
    final rooms = (seed['rooms'] as Map).cast<String, String>();
    final inSpace = [rooms['general']!, rooms['random']!, rooms['deep']!];
    final outside = rooms['outside']!;
    final late = rooms['late']!;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('theme_mode', theme);

    await setSize(widgetTester, 1100, 800);
    await widgetTester.startFluffyChatTest();
    final t = widgetTester;

    await until(
      t,
      'app start',
      () =>
          find.byType(IntroPage).evaluate().isNotEmpty ||
          find.byType(ChatList).evaluate().isNotEmpty,
    );
    final client = Matrix.of(t.element(find.byType(Scaffold).first)).client;
    if (!client.isLogged()) {
      await client.checkHomeserver(base);
      await client.login(
        LoginType.mLoginPassword,
        identifier: AuthenticationUserIdentifier(user: user1Name),
        password: user1Pw,
        initialDeviceDisplayName: 'space mute test',
      );
    }
    await until(t, 'sync', () => client.prevBatch != null);
    await until(t, 'rooms', () => client.rooms.length >= 6);
    final aliceToken = client.accessToken!;
    final bobToken = await loginToken(user2Name, user2Pw);

    FluffyChatApp.router.go('/rooms');
    await until(
      t,
      'chat list',
      () => find.byType(ChatList).evaluate().isNotEmpty,
    );
    await until(
      t,
      'space in rail',
      () => find.byTooltip('Alpha Space').evaluate().isNotEmpty,
    );
    expect(
      Theme.of(t.element(find.byType(Scaffold).first)).brightness,
      theme == 'dark' ? Brightness.dark : Brightness.light,
    );

    Future<Map<String, Object?>> rules() =>
        serverJson('GET', '/_matrix/client/v3/pushrules/', aliceToken);

    final before = await rules();
    expect(serverLevel(before, rooms['deep']!), ServerLevel.mentions);
    for (final id in [rooms['general']!, rooms['random']!, outside]) {
      expect(serverLevel(before, id), ServerLevel.all);
    }

    Finder alphaIndicator() => find.descendant(
      of: find.byTooltip('Alpha Space'),
      matching: find.byKey(const ValueKey('space_muted_indicator')),
    );

    expect(alphaIndicator(), findsNothing);
    final notified = <Event>[];
    final seen = <Event>[];
    final sub = client.onNotification.stream.listen(notified.add);
    final sub2 = client.onTimelineEvent.stream.listen(seen.add);
    addTearDown(() {
      sub.cancel();
      sub2.cancel();
    });

    Future<String> bobSays(String room, String text) async {
      final res = await serverJson(
        'PUT',
        '/_matrix/client/v3/rooms/${Uri.encodeComponent(room)}/send/m.room.message/${DateTime.now().microsecondsSinceEpoch}',
        bobToken,
        {'msgtype': 'm.text', 'body': text},
      );
      return res['event_id'] as String;
    }

    await shot(t, 'rail-before');

    await t.longPress(find.byTooltip('Alpha Space'));
    await until(
      t,
      'menu',
      () => find.text('Mute').evaluate().isNotEmpty,
      timeout: const Duration(seconds: 10),
    );
    expect(find.textContaining('Currently: Custom'), findsOneWidget);
    await shot(t, 'menu');
    await t.tap(find.text('Mute'));
    await pumpFor(t, const Duration(milliseconds: 300));

    await until(t, 'all rooms muted on the server', () async {
      final r = await rules();
      return inSpace.every((id) => serverLevel(r, id) == ServerLevel.mute);
    });
    final muted = await rules();
    expect(serverLevel(muted, outside), ServerLevel.all);
    expect(serverLevel(muted, late), ServerLevel.all);
    final roomKind = ((muted['global'] as Map)['room'] as List).cast<Map>();
    expect(
      roomKind.where((r) => inSpace.contains(r['rule_id'])),
      isEmpty,
      reason: 'the mentions-only room rule must be replaced by the mute rule',
    );
    await until(
      t,
      'progress dialog closed',
      () => find.byType(AlertDialog).evaluate().isEmpty,
    );
    await until(
      t,
      'muted indicator',
      () => alphaIndicator().evaluate().isNotEmpty,
      timeout: const Duration(seconds: 20),
    );
    await shot(t, 'indicator');

    await until(
      t,
      'client sees muted rules',
      () =>
          client.getRoomById(RoomId(rooms['general']!))!.pushRuleState ==
          PushRuleState.dontNotify,
    );
    final mutedMsg = await bobSays(rooms['general']!, 'muted ping');
    await bobSays(rooms['deep']!, 'muted ping in nested subspace room');
    final controlMsg = await bobSays(outside, 'control ping');
    await until(
      t,
      'control notification',
      () => notified.any((e) => e.eventId == controlMsg),
      timeout: const Duration(seconds: 30),
    );
    await until(
      t,
      'muted message synced',
      () => seen.any((e) => e.eventId == mutedMsg),
    );
    final mutedEvent = seen.firstWhere((e) => e.eventId == mutedMsg);
    expect(client.pushruleEvaluator.match(mutedEvent).notify, isFalse);
    expect(
      notified.where((e) => e.roomId != outside),
      isEmpty,
      reason: 'muted rooms must not emit notifications',
    );

    await client.joinRoom(late, via: ['localhost']);
    await until(t, 'late room auto-muted', () async {
      final r = await rules();
      return serverLevel(r, late) == ServerLevel.mute;
    }, timeout: const Duration(seconds: 30));

    await t.tap(find.byTooltip('Alpha Space'));
    await pumpFor(t, const Duration(seconds: 2));
    await t.tap(find.byType(PopupMenuButton<SpaceActions>));
    await until(
      t,
      'space notifications entry',
      () => find.text('Space notifications').evaluate().isNotEmpty,
      timeout: const Duration(seconds: 10),
    );
    await t.tap(find.text('Space notifications'));
    await until(
      t,
      'dialog',
      () => find.textContaining('Currently: Mute').evaluate().isNotEmpty,
      timeout: const Duration(seconds: 20),
    );
    await shot(t, 'dialog');
    await t.tap(find.text('All messages'));
    await pumpFor(t, const Duration(milliseconds: 300));

    await until(t, 'restored on the server', () async {
      final r = await rules();
      return serverLevel(r, rooms['deep']!) == ServerLevel.mentions &&
          serverLevel(r, rooms['general']!) == ServerLevel.all &&
          serverLevel(r, rooms['random']!) == ServerLevel.all &&
          serverLevel(r, late) == ServerLevel.all;
    });
    final restored = await rules();
    expect(serverLevel(restored, outside), ServerLevel.all);
    final overrides = ((restored['global'] as Map)['override'] as List)
        .cast<Map>();
    expect(
      overrides.where((r) => [...inSpace, late].contains(r['rule_id'])),
      isEmpty,
    );
    await until(
      t,
      'indicator gone',
      () => alphaIndicator().evaluate().isEmpty,
      timeout: const Duration(seconds: 20),
    );
    await shot(t, 'restored');
  });
}
