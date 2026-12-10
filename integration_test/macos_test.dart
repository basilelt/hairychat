import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/pages/sign_in/view_model/model/public_homeserver_data.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:fluffychat/widgets/theme_builder.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import 'data/environment_constants.dart';
import 'flows/auth_flows.dart';
import 'flows/chat_flows.dart';
import 'utils/fluffy_chat_tester.dart';

Future<void> _shot(WidgetTester tester, String name) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 400));
  }
  final renderView = tester.binding.renderViews.first;
  final layer = renderView.debugLayer! as OffsetLayer;
  final image = await tester.runAsync(
    () => layer.toImage(Offset.zero & tester.view.physicalSize),
  );
  final bytes = await tester.runAsync(
    () => image!.toByteData(format: ui.ImageByteFormat.png),
  );
  final dir = Directory('${(await getTemporaryDirectory()).path}/screenshots')
    ..createSync(recursive: true);
  File('${dir.path}/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  debugPrint('[SCREENSHOT] ${dir.path}/$name.png');
}

Future<void> _setTheme(WidgetTester tester, ThemeMode mode) async {
  await Provider.of<ThemeController>(
    tester.element(find.byType(MaterialApp).first),
    listen: false,
  ).setThemeMode(mode);
  await tester.pumpAndSettle();
}

void _mockSecureStorage(WidgetTester tester) {
  final store = <String, String>{};
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
    (call) async {
      final args = call.arguments as Map? ?? {};
      final key = args['key'] as String?;
      switch (call.method) {
        case 'write':
          store[key!] = args['value'] as String;
          return null;
        case 'read':
          return store[key];
        case 'delete':
          store.remove(key);
          return null;
        case 'containsKey':
          return store.containsKey(key);
        case 'readAll':
          return Map<String, String>.of(store);
        case 'deleteAll':
          store.clear();
          return null;
      }
      return null;
    },
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('macOS desktop screens', (widgetTester) async {
    widgetTester.view.physicalSize = const Size(2400, 1500);
    widgetTester.view.devicePixelRatio = 2;
    addTearDown(widgetTester.view.reset);

    _mockSecureStorage(widgetTester);
    final tester = await widgetTester.startFluffyChatTest();
    await tester.waitFor('Sign in');
    await _shot(widgetTester, '01_intro_light');

    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await widgetTester.pump(const Duration(milliseconds: 500));
      }
    }

    await tester.tapOn('Sign in', pumpAndSettle: false);
    await settle();
    await tester.enterText(
      TextField,
      'http://$homeserver',
      index: 0,
      pumpAndSettle: false,
    );
    await settle();
    await widgetTester.pump(const Duration(seconds: 3));
    await _shot(widgetTester, '01b_homeserver_entered');
    await tester.tapOn(
      RadioListTile<PublicHomeserverData>,
      index: 0,
      pumpAndSettle: false,
    );
    await settle();
    await tester.tapOn('Continue', pumpAndSettle: false);
    await settle();
    await tester.waitFor('Log in to http://$homeserver');
    await tester.enterText(
      TextField,
      user1Name,
      index: 0,
      pumpAndSettle: false,
    );
    await tester.enterText(TextField, user1Pw, index: 1, pumpAndSettle: false);
    await tester.tapOn('Login', pumpAndSettle: false);
    await settle();
    await tester.waitFor('Set Up Crypto Identity');
    await settle();
    await tester.enterText(
      TextField,
      'WaterBeachSun12!%',
      index: 0,
      pumpAndSettle: false,
    );
    await tester.enterText(
      TextField,
      'WaterBeachSun12!%',
      index: 1,
      pumpAndSettle: false,
    );
    await tester.tapOn('Continue', pumpAndSettle: false);
    await settle();
    await tester.tapOn('Continue', pumpAndSettle: false);
    await settle();
    await tester.skipNoNotificationsDialog();
    await tester.ensureGroupChatCreated();
    await _setTheme(widgetTester, ThemeMode.light);
    await _shot(widgetTester, '02_chat_list_light');

    await tester.tapOn(Key('accounts_and_settings_buttons'));
    await tester.tapOn('Settings');
    await tester.tapOn('Notifications');
    await _shot(widgetTester, '03_notification_settings_light');

    await _setTheme(widgetTester, ThemeMode.dark);
    await _shot(widgetTester, '04_notification_settings_dark');
    FluffyChatApp.router.go('/rooms/settings');
    await widgetTester.pumpAndSettle();
    await _shot(widgetTester, '05_settings_dark');

    await tester.tapOn(ChatFlows.groupChatName);
    await _shot(widgetTester, '06_chat_dark');
    await _setTheme(widgetTester, ThemeMode.light);
    await _shot(widgetTester, '07_chat_light');

    await _setTheme(widgetTester, ThemeMode.system);
    await tester.logout();
  });
}
