// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/intro/intro_page.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/environment_constants.dart';
import '../utils/fluffy_chat_tester.dart';

const shotsDir = String.fromEnvironment(
  'SHOTS_DIR',
  defaultValue: '/tmp/hairy-autoplay-shots',
);
const theme = String.fromEnvironment('THEME', defaultValue: 'light');

extension AutoplayHarness on FluffyChatTester {
  Client get client =>
      Matrix.of(tester.element(find.byType(Scaffold).first)).client;

  Future<void> pumpFor(Duration d) async {
    final end = DateTime.now().add(d);
    while (DateTime.now().isBefore(end)) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> waitForCondition(
    String what,
    bool Function() test, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final end = DateTime.now().add(timeout);
    while (!test()) {
      if (DateTime.now().isAfter(end)) throw Exception('Timed out: $what');
      await tester.pump(const Duration(milliseconds: 250));
    }
  }

  Future<void> setPrefs(Map<String, String> values) async {
    final prefs = await SharedPreferences.getInstance();
    for (final e in values.entries) {
      await prefs.setString(e.key, e.value);
    }
  }

  Future<void> shot(String name) async {
    await tester.pump(const Duration(milliseconds: 800));
    await Directory(shotsDir).create(recursive: true);
    await Process.run('import', [
      '-window',
      'root',
      '$shotsDir/$name-$theme.png',
    ]);
  }

  Future<void> login() async {
    await waitForCondition(
      'app start',
      () =>
          find.byType(IntroPage).evaluate().isNotEmpty ||
          find.byType(ChatList).evaluate().isNotEmpty,
    );
    final c = client;
    if (!c.isLogged()) {
      await c.checkHomeserver(Uri.parse('http://$homeserver'));
      await c.login(
        LoginType.mLoginPassword,
        identifier: AuthenticationUserIdentifier(user: user1Name),
        password: user1Pw,
        initialDeviceDisplayName: 'autoplay test',
      );
    }
    await waitForCondition('first sync', () => c.prevBatch != null);
  }

  Room roomNamed(String name) => client.rooms.firstWhere(
    (r) => r.getLocalizedDisplayname() == name,
    orElse: () => throw Exception('no room $name'),
  );

  Future<void> openRoom(String name) async {
    await waitForCondition(
      'room $name',
      () => client.rooms.any((r) => r.getLocalizedDisplayname() == name),
    );
    final path = '/rooms/${roomNamed(name).id}';
    FluffyChatApp.router.go('/rooms');
    await tester.pump(const Duration(seconds: 1));
    FluffyChatApp.router.go(path);
    await waitForCondition('chat open', () {
      return find.byTooltip('Emojis').evaluate().isNotEmpty;
    });
    await tester.pump(const Duration(seconds: 2));
  }
}
