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
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/environment_constants.dart';
import '../utils/fluffy_chat_tester.dart';

const shotsDir = String.fromEnvironment(
  'SHOTS_DIR',
  defaultValue: '/tmp/hairy-qa-settings-shots',
);
const theme = String.fromEnvironment('THEME', defaultValue: 'light');
const width = int.fromEnvironment('WIDTH', defaultValue: 412);
const height = int.fromEnvironment('HEIGHT', defaultValue: 892);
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

Future<void> setSize(WidgetTester t, int w, int h) async {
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

final problems = <String>[];
final warnings = <String>[];
var shotIndex = 0;

void collectErrors(WidgetTester t, String step) {
  Object? e;
  while ((e = t.takeException()) != null) {
    problems.add('[$step] $e');
  }
}

Future<void> shot(WidgetTester t, String name) async {
  await pumpFor(t, const Duration(milliseconds: 700));
  collectErrors(t, name);
  await Directory(shotsDir).create(recursive: true);
  final index = (++shotIndex).toString().padLeft(2, '0');
  await Process.run('import', [
    '-window',
    'root',
    '-crop',
    '${width}x$height+0+0',
    '$shotsDir/$index-$name-$theme-$width.png',
  ]);
}

Future<void> scrollEnd(WidgetTester t, String name) async {
  final lists = find.byType(Scrollable).hitTestable();
  if (lists.evaluate().isEmpty) return;
  var best = lists.first;
  var bestWidth = 0.0;
  for (final e in lists.evaluate()) {
    final w = t.getSize(find.byElementPredicate((x) => x == e)).width;
    if (w > bestWidth) {
      bestWidth = w;
      best = find.byElementPredicate((x) => x == e);
    }
  }
  final pos = t.state<ScrollableState>(best).position;
  if (pos.maxScrollExtent <= 0) return;
  for (var i = 0; i < 6 && pos.pixels < pos.maxScrollExtent; i++) {
    pos.jumpTo(pos.maxScrollExtent);
    await pumpFor(t, const Duration(milliseconds: 300));
  }
  await shot(t, '$name-end');
}

Future<void> dismissSnack(WidgetTester t) async {
  final c = find.descendant(
    of: find.byType(SnackBar),
    matching: find.byIcon(Icons.close),
  );
  if (c.evaluate().isNotEmpty) {
    await t.tap(c.first, warnIfMissed: false);
    await pumpFor(t, const Duration(milliseconds: 600));
  }
}

Future<void> go(WidgetTester t, String path, String name) async {
  FluffyChatApp.router.go(path);
  await pumpFor(t, const Duration(seconds: 1));
  await dismissSnack(t);
  await shot(t, name);
  await scrollEnd(t, name);
}

Future<bool> tapText(WidgetTester t, String text, {bool last = false}) async {
  final f = find.text(text, skipOffstage: true);
  if (f.evaluate().isEmpty) {
    warnings.add('[tapText] missing "$text"');
    return false;
  }
  final target = last ? f.last : f.first;
  try {
    await t.ensureVisible(target);
  } catch (_) {}
  await t.tap(target, warnIfMissed: false);
  await pumpFor(t, const Duration(milliseconds: 500));
  return true;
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

const settingsPages = [
  'settings',
  'settings/notifications',
  'settings/style',
  'settings/devices',
  'settings/chat',
  'settings/chat/emotes',
  'settings/translation',
  'settings/transcription',
  'settings/homeserver',
  'settings/security',
  'settings/security/password',
  'settings/security/ignorelist',
  'settings/security/3pid',
  'settings/report',
  'settings/addaccount',
];

Future<void> main() async {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Settings, spaces, notifications and account walk', (
    widgetTester,
  ) async {
    final t = widgetTester;
    final seed =
        jsonDecode(File('$seedDir/space_mute.json').readAsStringSync())
            as Map<String, dynamic>;
    final rooms = (seed['rooms'] as Map).cast<String, String>();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('theme_mode', theme);

    await setSize(t, width, height);
    await t.startFluffyChatTest();
    await until(
      t,
      'app start',
      () =>
          find.byType(IntroPage).evaluate().isNotEmpty ||
          find.byType(ChatList).evaluate().isNotEmpty,
    );
    final client = Matrix.of(t.element(find.byType(Scaffold).first)).client;

    if (!client.isLogged()) {
      await pumpFor(t, const Duration(seconds: 3));
      await shot(t, 'intro');
      await go(t, '/home/sign_in', 'signin');
      await go(t, '/home/sign_up', 'signup');
      await client.checkHomeserver(base);
      await client.login(
        LoginType.mLoginPassword,
        identifier: AuthenticationUserIdentifier(user: user1Name),
        password: user1Pw,
        initialDeviceDisplayName: 'settings qa',
      );
    }
    await until(t, 'sync', () => client.prevBatch != null);
    await until(t, 'rooms', () => client.rooms.length >= 6);
    final aliceToken = client.accessToken!;
    final bobToken = await loginToken(user2Name, user2Pw);

    await go(t, '/rooms', 'chatlist');
    expect(
      Theme.of(t.element(find.byType(Scaffold).first)).brightness,
      theme == 'dark' ? Brightness.dark : Brightness.light,
    );

    await tapText(t, 'Alpha Space');
    await pumpFor(t, const Duration(seconds: 1));
    await shot(t, 'space-view');
    await tapText(t, 'Late Chat');
    await pumpFor(t, const Duration(seconds: 2));
    await shot(t, 'space-late-chat-preview');
    FluffyChatApp.router.go('/rooms');
    await pumpFor(t, const Duration(seconds: 1));
    await t.tap(find.byTooltip('Alpha Space'), warnIfMissed: false);
    await pumpFor(t, const Duration(seconds: 1));
    final menu = find.byType(PopupMenuButton<SpaceActions>);
    if (menu.evaluate().isNotEmpty) {
      await t.tap(menu.last, warnIfMissed: false);
      await pumpFor(t, const Duration(milliseconds: 500));
      await shot(t, 'space-menu');
      await tapText(t, 'Space notifications');
      await pumpFor(t, const Duration(seconds: 2));
      await shot(t, 'space-notif-dialog');
      await tapText(t, 'Mute');
      await pumpFor(t, const Duration(seconds: 3));
      await shot(t, 'space-muted');
      await until(
        t,
        'general muted in client',
        () =>
            client.getRoomById(RoomId(rooms['general']!))!.pushRuleState ==
            PushRuleState.dontNotify,
      );
      Future<void> bobSays(String room, String text) => serverJson(
        'PUT',
        '/_matrix/client/v3/rooms/${Uri.encodeComponent(room)}/send/m.room.message/${DateTime.now().microsecondsSinceEpoch}',
        bobToken,
        {'msgtype': 'm.text', 'body': text},
      );
      await bobSays(rooms['general']!, 'MUTEDPROBE in muted space');
      await bobSays(rooms['outside']!, 'LOUDPROBE outside space');
      await pumpFor(t, const Duration(seconds: 8));
      await Process.run('dunstctl', ['close-all']);
      final hist = await Process.run('dunstctl', ['history']);
      File(
        '$shotsDir/dunst-$theme-$width.json',
      ).writeAsStringSync('${hist.stdout}${hist.stderr}');
      await t.tap(
        find.byType(PopupMenuButton<SpaceActions>).last,
        warnIfMissed: false,
      );
      await pumpFor(t, const Duration(milliseconds: 500));
      await tapText(t, 'Space notifications');
      await pumpFor(t, const Duration(seconds: 2));
      await shot(t, 'space-notif-dialog-muted');
      await tapText(t, 'All messages');
      await pumpFor(t, const Duration(seconds: 3));
      await shot(t, 'space-unmuted');
    } else {
      problems.add('[space] no popup menu');
    }

    for (final page in settingsPages) {
      await go(t, '/rooms/$page', page.replaceAll('/', '_'));
    }

    await go(t, '/rooms/settings', 'settings-top');
    await tapText(t, 'About');
    await pumpFor(t, const Duration(seconds: 1));
    await shot(t, 'about-dialog');
    final close = find.text('Close');
    if (close.evaluate().isNotEmpty) {
      await t.tap(close.last, warnIfMissed: false);
    } else {
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
    }
    await pumpFor(t, const Duration(milliseconds: 500));
    await go(t, '/rooms/settings', 'settings-again');
    await dismissSnack(t);
    final logout = find.text('Logout');
    if (logout.evaluate().isNotEmpty) {
      await t.ensureVisible(logout.first);
      await t.tap(logout.first, warnIfMissed: false);
      await pumpFor(t, const Duration(seconds: 1));
      await shot(t, 'logout-dialog');
      await tapText(t, 'Cancel');
    } else {
      problems.add('[settings] no Log out entry');
    }

    await go(t, '/rooms/settings/notifications', 'notif-again');
    final gw = find.text('Push gateway not set');
    if (gw.evaluate().isNotEmpty) {
      await t.ensureVisible(gw.first);
      await t.tap(gw.first, warnIfMissed: false);
      await pumpFor(t, const Duration(seconds: 1));
      await shot(t, 'push-gateway-dialog');
      await tapText(t, 'Cancel');
    }

    await go(t, '/rooms/settings/style', 'style-again');
    await tapText(t, theme == 'dark' ? 'Light' : 'Dark');
    await pumpFor(t, const Duration(seconds: 1));
    await shot(t, 'style-toggled');
    final stored = (await SharedPreferences.getInstance()).getString(
      'theme_mode',
    );
    if (stored == theme) problems.add('[style] theme_mode did not persist');
    await tapText(t, theme == 'dark' ? 'Dark' : 'Light');
    await pumpFor(t, const Duration(seconds: 1));

    await go(t, '/rooms/settings/chat', 'chat-again');
    final before = (await SharedPreferences.getInstance()).getKeys();
    final beforeVals = {
      for (final k in before) k: (await SharedPreferences.getInstance()).get(k),
    };
    await tapText(t, 'Send on enter');
    await pumpFor(t, const Duration(milliseconds: 500));
    final after = await SharedPreferences.getInstance();
    final changed = after.getKeys().where((k) => after.get(k) != beforeVals[k]);
    if (changed.isEmpty) problems.add('[chat] Send on enter did not persist');
    await tapText(t, 'Send on enter');

    for (final dd in ['Always', 'Never']) {
      await tapText(t, dd);
      await pumpFor(t, const Duration(milliseconds: 500));
      await shot(t, 'dropdown-$dd');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await pumpFor(t, const Duration(milliseconds: 300));
    }

    await go(t, '/rooms/settings', 'settings-profile');
    final settingsList = find.byType(Scrollable).hitTestable();
    if (settingsList.evaluate().isNotEmpty) {
      t.state<ScrollableState>(settingsList.first).position.jumpTo(0);
      await pumpFor(t, const Duration(milliseconds: 500));
    }
    await tapText(t, 'alice');
    await pumpFor(t, const Duration(seconds: 1));
    await shot(t, 'profile-edit-dialog');
    await tapText(t, 'Cancel');
    await go(t, '/rooms/newprivatechat', 'new-chat');
    await go(t, '/rooms/newgroup', 'new-group');
    await go(t, '/rooms/newspace', 'new-space');
    await go(t, '/rooms/archive', 'archive');
    await go(t, '/backup', 'backup');
    await go(t, '/logs', 'logs');
    await go(t, '/configs', 'configs');

    for (final entry in {
      'general': [
        '',
        '/details',
        '/details/members',
        '/details/permissions',
        '/details/emotes',
        '/details/access',
        '/encryption',
      ],
    }.entries) {
      final id = rooms[entry.key]!;
      for (final sub in entry.value) {
        await go(
          t,
          '/rooms/$id$sub',
          'room-${entry.key}${sub.replaceAll('/', '_')}',
        );
      }
    }

    await go(t, '/rooms/${rooms['general']}/details', 'room-details-2');
    final general = client.getRoomById(RoomId(rooms['general']!))!;
    Future<void> pickLevel(
      String opener,
      String option,
      PushRuleState want,
    ) async {
      await tapText(t, opener);
      await pumpFor(t, const Duration(seconds: 1));
      await shot(t, 'room-notif-picker-${want.name}');
      await tapText(t, option, last: true);
      await until(
        t,
        'room state ${want.name}',
        () => general.pushRuleState == want,
      );
      await pumpFor(t, const Duration(seconds: 1));
      await shot(t, 'room-details-${want.name}');
    }

    await pickLevel(
      'Mute',
      'Mentions & keywords only',
      PushRuleState.mentionsOnly,
    );
    await pickLevel(
      'Mentions & keywords only',
      'Mute',
      PushRuleState.dontNotify,
    );
    await pickLevel('Unmute chat', 'All messages', PushRuleState.notify);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await pumpFor(t, const Duration(milliseconds: 500));
    await go(t, '/rooms/${rooms['general']}/details/members', 'members-2');
    await tapText(t, 'bob');
    await pumpFor(t, const Duration(seconds: 2));
    await shot(t, 'member-menu');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await pumpFor(t, const Duration(milliseconds: 500));
    await go(t, '/rooms/${rooms['general']}', 'room-general-chat');
    final avatarTap = find.text('b');
    if (avatarTap.evaluate().isNotEmpty) {
      await t.tap(avatarTap.first, warnIfMissed: false);
      await pumpFor(t, const Duration(seconds: 2));
      await shot(t, 'user-profile-dialog');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await pumpFor(t, const Duration(milliseconds: 500));
    }
    await go(t, '/rooms/${rooms['general']}/details', 'room-details-3');
    final bobTile = find.text('@bob:localhost');
    if (bobTile.evaluate().isNotEmpty) {
      await t.tap(bobTile.first, warnIfMissed: false);
      await pumpFor(t, const Duration(seconds: 2));
      await shot(t, 'user-profile-sheet');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await pumpFor(t, const Duration(milliseconds: 500));
    }

    await serverJson('POST', '/_matrix/client/v3/createRoom', bobToken, {
      'name': 'Invite Me',
      'preset': 'private_chat',
      'invite': [client.userID],
    });
    await until(
      t,
      'invite',
      () => client.rooms.any((r) => r.membership == Membership.invite),
    );
    await go(t, '/rooms', 'chatlist-invite');
    await dismissSnack(t);
    await tapText(t, 'Invite Me');
    await pumpFor(t, const Duration(seconds: 2));
    await shot(t, 'invite-open');

    final out = File('$shotsDir/problems-$theme-$width.txt');
    out.writeAsStringSync([...problems, ...warnings].join('\n'));
    expect(problems, isEmpty);
    // keep unused for later steps
    // ignore: unused_local_variable
    final _ = aliceToken;
  });
}
