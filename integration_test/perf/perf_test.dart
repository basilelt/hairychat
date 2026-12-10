import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/pages/chat/chat_view.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/chat_list/chat_list_item.dart';
import 'package:fluffychat/pages/chat_list/navi_rail_item.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../flows/auth_flows.dart';
import '../utils/fluffy_chat_tester.dart';
import 'perf_utils.dart';

const phase = String.fromEnvironment('PERF_PHASE', defaultValue: 'scenarios');
const label = String.fromEnvironment('PERF_LABEL', defaultValue: 'run');
const layout = String.fromEnvironment('PERF_LAYOUT', defaultValue: 'narrow');
const idleSeconds = int.fromEnvironment('PERF_IDLE_SECONDS', defaultValue: 120);

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('perf $phase', (widgetTester) async {
    final launch = Stopwatch()..start();
    if (layout == 'narrow') {
      widgetTester.view.devicePixelRatio = 2;
      widgetTester.view.physicalSize = const Size(900, 1800);
      addTearDown(widgetTester.view.reset);
    }
    final tester = await widgetTester.startFluffyChatTest();
    if (phase == 'login') {
      await tester.ensureLoggedIn();
      await tester.waitFor(ChatListItem, timeout: const Duration(minutes: 3));
      await realDelay(widgetTester, const Duration(seconds: 20));
      return;
    }

    await tester.waitFor(ChatListItem, timeout: const Duration(minutes: 3));
    launch.stop();
    final width = MediaQuery.sizeOf(widgetTester.element(find.byType(ChatList))).width;
    // ignore: avoid_print
    print('PERF_LAYOUT width=$width');
    // ignore: avoid_print
    print('PERF_RESULT {"name":"startup_to_chat_list","wall_ms":${launch.elapsedMilliseconds}}');
    await realDelay(widgetTester, const Duration(seconds: 15));

    final list = find.byType(CustomScrollView).first;
    await measure(binding, 'chat_list_fling', () async {
      for (var i = 0; i < 4; i++) {
        await widgetTester.fling(list, const Offset(0, -900), 4000);
        await widgetTester.pumpAndSettle();
      }
      for (var i = 0; i < 4; i++) {
        await widgetTester.fling(list, const Offset(0, 900), 4000);
        await widgetTester.pumpAndSettle();
      }
    });

    await measure(binding, 'chat_list_idle_20s', () async {
      await idle(const Duration(seconds: 20));
    });

    await AppSettings.displayNavigationRail.setItem(true);
    await measure(binding, 'rail_toggle_open', () async {
      await widgetTester.pumpAndSettle();
      await tester.waitFor(NaviRailItem);
    });

    await measure(binding, 'space_switch_x10', () async {
      for (var i = 0; i < 10; i++) {
        final name = 'Space ${i % 4}';
        await tester.tapOn(find.byTooltip(name));
        await widgetTester.pumpAndSettle();
        await tester.tapOn(find.byTooltip('Chats'));
        await widgetTester.pumpAndSettle();
      }
    });

    await measure(binding, 'rail_scroll', () async {
      final rail = find.byType(ListView).first;
      await widgetTester.fling(rail, const Offset(0, -500), 3000);
      await widgetTester.pumpAndSettle();
      await widgetTester.fling(rail, const Offset(0, 500), 3000);
      await widgetTester.pumpAndSettle();
    });

    await measure(binding, 'open_close_chat_x5', () async {
      for (var i = 0; i < 5; i++) {
        await tester.tapOn(find.byType(ChatListItem).at(i + 2));
        await widgetTester.pumpAndSettle();
        await tester.goBack();
      }
    });

    await tester.tapOn(find.textContaining('Hot 0').first);
    await tester.waitFor(ChatView);
    await realDelay(widgetTester, const Duration(seconds: 5));

    await measure(binding, 'chat_timeline_scroll', () async {
      final tl = find.byType(Scrollable).first;
      for (var i = 0; i < 6; i++) {
        await widgetTester.fling(tl, const Offset(0, 800), 3000);
        await widgetTester.pumpAndSettle();
      }
    });

    await measure(binding, 'composer_typing', () async {
      final input = find.byKey(const Key('chat_input_field'));
      var text = '';
      for (final ch in 'hello this is a typing test'.split('')) {
        text += ch;
        await widgetTester.enterText(input, text);
        await widgetTester.pump(const Duration(milliseconds: 60));
      }
      await widgetTester.enterText(input, '');
      await widgetTester.pumpAndSettle();
    });

    await measure(binding, 'emoji_picker_open', () async {
      await tester.tapOn(find.byTooltip('Emojis'));
      await widgetTester.pumpAndSettle();
    });
    await measure(binding, 'emoji_picker_scroll', () async {
      await widgetTester.fling(
        find.byType(Scrollable).last,
        const Offset(0, -600),
        3000,
      );
      await widgetTester.pumpAndSettle();
    });
    await measure(binding, 'sticker_tab_open', () async {
      await tester.tapOn('Stickers');
      await widgetTester.pumpAndSettle();
    });
    await measure(binding, 'sticker_picker_scroll', () async {
      await widgetTester.fling(
        find.byType(Scrollable).last,
        const Offset(0, -600),
        3000,
      );
      await widgetTester.pumpAndSettle();
    });
    await tester.tapOn(find.byTooltip('Emojis'));

    await measure(binding, 'chat_idle_${idleSeconds}s', () async {
      await idle(Duration(seconds: idleSeconds));
    });
    await tester.goBack();
    await measure(binding, 'chat_list_idle_${idleSeconds}s', () async {
      await idle(Duration(seconds: idleSeconds));
    });

    await measure(binding, 'settings_emotes_open', () async {
      await tester.tapOn(const Key('accounts_and_settings_buttons'));
      await tester.tapOn('Settings');
      await tester.tapOn('Customize emotes');
      await widgetTester.pumpAndSettle();
    });
    publishResults(binding);
    expect(ChatList, isNotNull);
  }, timeout: const Timeout(Duration(minutes: 30)));
}
