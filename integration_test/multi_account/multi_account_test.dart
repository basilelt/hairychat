// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/intro/intro_page.dart';
import 'package:fluffychat/utils/account_window.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../data/environment_constants.dart';
import '../utils/fluffy_chat_tester.dart';

/// The app bundle the account window runs in: this test binary runs the test
/// again instead of the app.
const appBundle = String.fromEnvironment('APP_BUNDLE');

Future<void> until(
  WidgetTester t,
  String what,
  FutureOr<bool> Function() test, {
  Duration timeout = const Duration(seconds: 60),
}) async {
  final end = DateTime.now().add(timeout);
  while (!await test()) {
    if (DateTime.now().isAfter(end)) throw Exception('Timed out: $what');
    await t.pump(const Duration(milliseconds: 200));
  }
}

Future<void> login(Client client, String user, String password) async {
  await client.checkHomeserver(Uri.http(homeserver));
  await client.login(
    LoginType.mLoginPassword,
    identifier: AuthenticationUserIdentifier(user: user),
    password: password,
    initialDeviceDisplayName: 'multi account test',
  );
}

Future<void> main() async {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('An account moves to its own window and comes back', (t) async {
    expect(appBundle, isNotEmpty, reason: 'Pass --dart-define=APP_BUNDLE');
    await t.startFluffyChatTest();
    await until(
      t,
      'app start',
      () =>
          find.byType(IntroPage).evaluate().isNotEmpty ||
          find.byType(ChatList).evaluate().isNotEmpty,
    );
    final matrix = Matrix.of(t.element(find.byType(Scaffold).first));
    final clients = matrix.widget.clients;

    await login(matrix.client, user1Name, user1Pw);
    await until(t, 'first sync', () => matrix.client.prevBatch != null);
    final second = await matrix.getLoginClient();
    await login(second, user2Name, user2Pw);
    await until(t, 'second account added', () => clients.length == 2);
    await until(t, 'second sync', () => second.prevBatch != null);
    final name = second.clientName;
    final userId = second.userID!;
    FluffyChatApp.router.go('/rooms');

    Process? window;
    final windowLog = StringBuffer();
    AccountWindow.launcher = (args) async {
      // Line buffered, or the log is lost when the window is killed:
      window = await Process.start('stdbuf', ['-oL', appBundle, ...args]);
      window!.stdout.transform(utf8.decoder).listen(windowLog.write);
      window!.stderr.transform(utf8.decoder).listen(windowLog.write);
    };

    expect(matrix.canOpenAccountWindows, isTrue);
    await matrix.openInNewWindow(second);
    expect(clients.map((c) => c.userID), isNot(contains(userId)));
    expect(matrix.accountsInOtherWindows, {name: userId});

    // Taking the lock here could beat the window to it: read who holds it.
    final lockFile = await AccountWindow.lockFile(name);
    await until(t, 'window owns the account', () async {
      final stat = await Process.run('stat', ['-c', '%i', lockFile.path]);
      final inode = (stat.stdout as String).trim();
      final locks = await File('/proc/locks').readAsLines();
      return locks.any(
        (l) => l.contains(' ${window?.pid} ') && l.contains(':$inode '),
      );
    });
    await until(
      t,
      'window syncs the account',
      () =>
          windowLog.toString().contains('Successfully connected as $user2Name'),
    );
    expect(clients.length, 1);

    window!.kill();
    await window!.exitCode;
    await until(
      t,
      'account back in the main window',
      () => clients.any((c) => c.userID == userId && c.isLogged()),
      timeout: const Duration(seconds: 90),
    );
    final back = clients.firstWhere((c) => c.userID == userId);
    await until(t, 'account syncs again', () => back.prevBatch != null);
    expect(matrix.accountsInOtherWindows, isEmpty);
    expect(await AccountWindow.tryLock(name), isTrue);
    expect(windowLog.toString(), isNot(contains('open elsewhere')));
  });
}
