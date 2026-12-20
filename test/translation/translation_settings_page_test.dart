import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/translation/translation_manager.dart';
import 'package:fluffychat/translation/translation_settings_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hairy_translate/hairy_translate.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'translation_test_utils.dart';

Map<String, Object?> _package(String from, String to, int size) => ModelPackage(
  direction: ModelDirection(from, to),
  version: '1',
  files: [
    ModelFile(
      role: 'model',
      name: 'model.$from$to.bin',
      url: 'https://example.invalid/$from$to',
      sha256: '',
      size: size,
    ),
  ],
).toJson();

void main() {
  late TranslationManager manager;
  late Directory tmp;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    (manager, _, tmp) = await fakeManager();
    await manager.setGlobalTarget(null);
    final store = await manager.store;
    store.catalogFile.writeAsStringSync(
      jsonEncode({
        'packages': [
          _package('fr', 'en', 20000000),
          _package('de', 'en', 30000000),
          _package('en', 'de', 30000000),
          _package('es', 'en', 25000000),
          _package('en', 'es', 25000000),
        ],
      }),
    );
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(600, 1600));
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('en'),
          home: TranslationSettingsPage(manager: manager),
        ),
      );
      for (var i = 0; i < 200; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        await tester.pump();
        if (find.byType(TextField).evaluate().isNotEmpty) break;
      }
    });
  }

  Finder row(String code) => find.byKey(ValueKey('translation-language-$code'));

  testWidgets('one row per language, ready or with the size to fetch', (
    tester,
  ) async {
    await pumpPage(tester);
    expect(
      find.descendant(of: row('fr'), matching: find.text('Ready')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: row('de'),
        matching: find.text('30.0 MB to download'),
      ),
      findsOneWidget,
    );
    expect(row('en'), findsNothing);
    expect(find.text('From Deutsch'), findsNothing);
  });

  testWidgets('a non-English target counts the shared pivot model once', (
    tester,
  ) async {
    await manager.setGlobalTarget('de');
    await pumpPage(tester);
    expect(
      find.descendant(
        of: row('fr'),
        matching: find.text('30.0 MB to download'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: row('en'),
        matching: find.text('30.0 MB to download'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: row('es'),
        matching: find.text('55.0 MB to download'),
      ),
      findsOneWidget,
    );
    expect(row('de'), findsNothing);
  });

  testWidgets('search filters by name and code', (tester) async {
    await pumpPage(tester);
    await tester.enterText(find.byType(TextField), 'deu');
    await tester.pump();
    expect(row('de'), findsOneWidget);
    expect(row('fr'), findsNothing);
    await tester.enterText(find.byType(TextField), 'es');
    await tester.pump();
    expect(row('es'), findsOneWidget);
    expect(row('de'), findsNothing);
  });
}
