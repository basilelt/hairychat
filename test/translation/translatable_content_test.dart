import 'dart:io';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/translation/translatable_content.dart';
import 'package:fluffychat/translation/translation_manager.dart';
import 'package:fluffychat/translation/translation_prefs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'translation_test_utils.dart';

void main() {
  late Client client;
  late Room room;
  late TranslationManager manager;
  late FakeEngine engine;
  late Directory tmp;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    client = Client(
      'translation',
      database: await MatrixSdkDatabase.init(
        'test',
        database: await databaseFactoryFfi.openDatabase(':memory:'),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
    room = Room(id: RoomId('!room:fakeServer.notExisting'), client: client);
    (manager, engine, tmp) = await fakeManager();
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Widget app(Event event) => MaterialApp(
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: const Locale('en'),
    home: Scaffold(
      body: TranslatableContent(
        event: event,
        original: event.body,
        textColor: Colors.black,
        fontSize: 14,
        manager: manager,
        builder: Text.new,
      ),
    ),
  );

  Future<void> pumpApp(WidgetTester tester, Event event) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(app(event));
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        await tester.pump();
      }
    });
  }

  testWidgets('shows the original until translation is requested', (
    tester,
  ) async {
    final event = textEvent(room, 'Bonjour tout le monde, merci beaucoup');
    await pumpApp(tester, event);
    expect(find.text('Bonjour tout le monde, merci beaucoup'), findsOneWidget);
    expect(find.textContaining('translated on device'), findsNothing);
    expect(engine.translations, isEmpty);
  });

  testWidgets('auto-translate translates incoming messages and can toggle', (
    tester,
  ) async {
    await manager.setRoomPrefs(room.id, const RoomTranslationPrefs(auto: true));
    final event = textEvent(room, 'Bonjour tout le monde, merci beaucoup');
    await pumpApp(tester, event);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Hello tout le monde, thanks beaucoup'), findsOneWidget);
    expect(
      find.text('translated on device · Français → English'),
      findsOneWidget,
    );

    await tester.tap(find.text('Show original'));
    await tester.pumpAndSettle();
    expect(find.text('Bonjour tout le monde, merci beaucoup'), findsOneWidget);
    expect(find.text('Show translation'), findsOneWidget);

    await tester.tap(find.text('Show translation'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Hello tout le monde, thanks beaucoup'), findsOneWidget);
    expect(engine.translations, hasLength(1));
  });

  testWidgets(
    'never auto-translates my own messages or messages already in the target language',
    (tester) async {
      await manager.setRoomPrefs(
        room.id,
        const RoomTranslationPrefs(auto: true),
      );
      final own = textEvent(
        room,
        'Bonjour tout le monde, merci',
        sender: client.userID ?? '@me:x',
      );
      await tester.pumpWidget(app(own));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
      expect(engine.translations, isEmpty);

      final english = textEvent(room, 'Hello everyone, thank you', id: r'$en');
      await tester.pumpWidget(app(english));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
      expect(engine.translations, isEmpty);
      expect(find.text('Hello everyone, thank you'), findsOneWidget);
    },
  );
}
