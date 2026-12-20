// SPDX-FileCopyrightText: 2026-Present HairyChat contributors
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/pages/chat/chat_view.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/intro/intro_page.dart';
import 'package:fluffychat/translation/translation_settings_page.dart';
import 'package:fluffychat/widgets/chat_settings_popup_menu.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/theme_builder.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../data/environment_constants.dart';
import '../flows/auth_flows.dart';
import '../utils/fluffy_chat_tester.dart';

const shotsDir = String.fromEnvironment('SHOTS', defaultValue: '');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('On-device translation', (widgetTester) async {
    final tester = await widgetTester.startFluffyChatTest();
    await tester._translation();
  }, timeout: const Timeout(Duration(minutes: 20)));
}

Finder _rich(String text) => find.textContaining(text, findRichText: true);

extension on FluffyChatTester {
  Future<void> shot(String name) async {
    await tester.pump(const Duration(milliseconds: 600));
    if (shotsDir.isEmpty) return;
    await tester.runAsync(() async {
      final view = tester.binding.renderViews.first;
      // ignore: invalid_use_of_protected_member
      final layer = view.layer! as OffsetLayer;
      final image = await layer.toImage(Offset.zero & view.size, pixelRatio: 1);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$shotsDir/$name.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(data!.buffer.asUint8List());
    });
  }

  Future<void> openMenuAndTap(String label) async {
    await tapOn(find.byTooltip('Show menu').last);
    await tapOn(label);
  }

  Future<void> signIn() async {
    await waitFor(
      find.byWidgetPredicate((w) => w is ChatList || w is IntroPage),
    );
    if (find.byType(IntroPage).evaluate().isEmpty) return;
    final matrix = Matrix.of(tester.element(find.byType(IntroPage)));
    final client = await matrix.getLoginClient();
    await tester.runAsync(() async {
      await client.checkHomeserver(Uri.parse('http://$homeserver'));
      await client.login(
        LoginType.mLoginPassword,
        identifier: AuthenticationUserIdentifier(user: user1Name),
        password: user1Pw,
      );
      await Future<void>.delayed(const Duration(seconds: 2));
    });
    FluffyChatApp.router.go('/rooms');
    await waitFor(ChatList, timeout: const Duration(minutes: 1));
    await tester.pump(const Duration(seconds: 3));
    if (await isVisible('Set Up Crypto Identity')) {
      await initCryptoIdentity();
    }
    await skipNoNotificationsDialog();
  }

  Future<void> _translation() async {
    await signIn();
    await tapOn(Key('accounts_and_settings_buttons'));
    await tapOn('Settings');
    await tapOn('Translation');
    await waitFor('Available languages', timeout: const Duration(minutes: 1));
    await shot('01-settings-before');

    final scrollable = find
        .descendant(
          of: find.byType(TranslationSettingsPage),
          matching: find.byType(Scrollable),
        )
        .first;
    for (final (code, lang) in [
      ('fr', 'Français'),
      ('es', 'Español'),
      ('de', 'Deutsch'),
    ]) {
      final row = find.byKey(ValueKey('translation-language-$code'));
      await tester.scrollUntilVisible(row, 300, scrollable: scrollable);
      await tapOn(row, pumpAndSettle: false);
      await waitFor('$lang → English', timeout: const Duration(minutes: 5));
    }
    await tester.scrollUntilVisible(
      find.text('Installed languages'),
      -300,
      scrollable: scrollable,
    );
    await tester.pump(const Duration(milliseconds: 500));
    await waitUntilGone('No language models installed yet.');
    await shot('02-settings-installed');
    await goBack();

    await tapOn('Polyglot');
    await waitFor(
      _rich('Salut tout le monde'),
      timeout: const Duration(seconds: 20),
    );
    await shot('03-chat-original');

    await longPressOn(_rich('Guten Morgen zusammen'));
    await openMenuAndTap('Translate');
    await waitFor(
      _rich('We meet tomorrow'),
      timeout: const Duration(seconds: 30),
    );
    await waitFor(_rich('translated on device · Deutsch → English'));
    await shot('04-manual-translate-de');

    await tapOn('Show original');
    await waitFor(_rich('Guten Morgen zusammen'));
    await waitFor('Show translation');
    await tapOn('Show translation');
    await waitFor(_rich('translated on device · Deutsch → English'));

    final formatted = find
        .descendant(of: find.byType(ChatView), matching: _rich('demain matin'))
        .first;
    final box = tester.getRect(formatted);
    final link = tester.getCenter(
      find
          .descendant(
            of: find.byType(ChatView),
            matching: find.text('ce guide', findRichText: true),
          )
          .first,
    );
    final points = {
      'center': box.center,
      'top-left': box.topLeft + const Offset(8, 8),
      'on-link': link,
    };
    var opened = false;
    for (final entry in points.entries) {
      await tester.longPressAt(entry.value);
      await tester.pumpAndSettle();
      final menu = find.byTooltip('Show menu').evaluate().isNotEmpty;
      // ignore: avoid_print
      print('LONGPRESS ${entry.key} ${entry.value} opens menu: $menu');
      await shot('05a-longpress-${entry.key}');
      if (menu) {
        opened = true;
        break;
      }
    }
    expect(opened, isTrue);
    await openMenuAndTap('Translate');
    await waitFor(
      _rich('thank you very much'),
      timeout: const Duration(seconds: 30),
    );
    await shot('05-formatted-translated');

    await tapOn(ChatSettingsPopupMenu);
    await tapOn('Translation');
    await tapOn('Auto-translate incoming messages');
    await shot('06-room-dialog');
    await tapOn('Close');
    await waitFor(
      _rich('translated on device · Français → English'),
      timeout: const Duration(seconds: 30),
    );
    await waitFor(
      _rich('translated on device · Español → English'),
      timeout: const Duration(seconds: 30),
    );
    await shot('07-auto-translate-light');

    final context = tester.element(find.byType(Scaffold).first);
    await ThemeController.of(context).setThemeMode(ThemeMode.dark);
    await tester.pumpAndSettle();
    await shot('08-auto-translate-dark');
    await ThemeController.of(context).setThemeMode(ThemeMode.light);
    await tester.pumpAndSettle();

    await tapOn(ChatSettingsPopupMenu);
    await tapOn('Translation');
    await tapOn(find.byType(DropdownButtonFormField<String?>));
    await tapOn('Español');
    await tapOn('Close');
    await longPressOn(_rich('Guten Morgen zusammen'));
    await openMenuAndTap('Translate');
    await waitFor('Download translation models');
    await tapOn('Download', pumpAndSettle: false);
    await waitFor(
      _rich('translated on device · Deutsch → Español'),
      timeout: const Duration(seconds: 60),
    );
    await shot('09-pivot-spanish');

    final matrix = Matrix.of(tester.element(find.byType(Scaffold).first));
    final client = matrix.client;
    late Room encrypted;
    await tester.runAsync(() async {
      final id = await client.createRoom(
        name: 'Chiffré',
        preset: CreateRoomPreset.privateChat,
        initialState: [
          StateEvent(
            type: EventTypes.Encryption,
            content: {
              'algorithm': Client.supportedGroupEncryptionAlgorithms.first,
            },
          ),
        ],
      );
      await client.waitForRoomInSync(RoomId(id), join: true);
      encrypted = client.getRoomById(RoomId(id))!;
      await encrypted.sendTextEvent(
        'Bonjour tout le monde, merci beaucoup pour votre aide',
      );
      await Future<void>.delayed(const Duration(seconds: 2));
    });
    expect(encrypted.encrypted, isTrue);
    FluffyChatApp.router.go('/rooms/${encrypted.id}');
    final message = find.descendant(
      of: find.byType(ChatView),
      matching: _rich('Bonjour tout le monde'),
    );
    await waitFor(message, timeout: const Duration(seconds: 30));
    await longPressOn(message.first);
    await openMenuAndTap('Translate');
    await waitFor(
      _rich('Hello everyone'),
      timeout: const Duration(seconds: 30),
    );
    await shot('10-encrypted-room');
  }
}
