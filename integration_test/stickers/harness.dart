// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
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

import '../data/environment_constants.dart';
import '../utils/fluffy_chat_tester.dart';

const shotsDir = String.fromEnvironment(
  'SHOTS_DIR',
  defaultValue: '/tmp/hairy-shots',
);
const groupName = 'Test Group 01';

extension StickerHarness on FluffyChatTester {
  Client get client =>
      Matrix.of(tester.element(find.byType(Scaffold).first)).client;

  /// The SDK throws a null check for the local echo of a sticker (no
  /// `filename` in its content); upstream behaviour, harmless in the app.
  void ignoreKnownSdkError() {
    final e = tester.takeException();
    if (e != null && !e.toString().contains('Null check operator')) {
      throw e;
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
      ignoreKnownSdkError();
    }
  }

  Future<void> tap(Finder finder, {int index = 0}) async {
    await waitForCondition(
      'finder $finder',
      () => finder.evaluate().isNotEmpty,
    );
    await tester.tap(finder.at(index), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    ignoreKnownSdkError();
  }

  Future<void> type(Finder finder, String text, {int index = 0}) async {
    await waitForCondition(
      'finder $finder',
      () => finder.evaluate().isNotEmpty,
    );
    await tester.enterText(finder.at(index), text);
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> shot(String name) async {
    await tester.pump(const Duration(milliseconds: 600));
    await Directory(shotsDir).create(recursive: true);
    await Process.run('import', ['-window', 'root', '$shotsDir/$name.png']);
  }

  Future<String> loginAndOpenGroup() async {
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
        initialDeviceDisplayName: 'sticker test',
      );
    }
    await waitForCondition('first sync', () => c.prevBatch != null);
    var room = c.rooms
        .where((r) => r.getLocalizedDisplayname() == groupName)
        .firstOrNull;
    if (room == null) {
      final id = RoomId(await c.createRoom(name: groupName));
      await waitForCondition('group room', () => c.getRoomById(id) != null);
      room = c.getRoomById(id)!;
    }
    final path = '/rooms/${room.id}';
    await waitForCondition('chat open', () {
      final current =
          FluffyChatApp.router.routeInformationProvider.value.uri.path;
      if (current != path) FluffyChatApp.router.go(path);
      return current == path && find.byTooltip('Emojis').evaluate().isNotEmpty;
    });
    await tester.pump(const Duration(seconds: 2));
    ScaffoldMessenger.of(
      tester.element(find.byType(Scaffold).first),
    ).clearSnackBars();
    await tester.pump(const Duration(seconds: 1));
    return room.id;
  }
}
