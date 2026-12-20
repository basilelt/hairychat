// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/pages/chat/chat_view.dart';
import 'package:fluffychat/pages/chat/events/image_bubble.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/chat_list/chat_list_item.dart';
import 'package:fluffychat/pages/chat_list/navi_rail_item.dart';
import 'package:fluffychat/pages/chat_search/chat_search_page.dart';
import 'package:fluffychat/pages/intro/intro_page.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/theme_builder.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../data/environment_constants.dart';
import '../utils/fluffy_chat_tester.dart';
import 'cpu_profiler.dart';
import 'perf_utils.dart';

const phase = String.fromEnvironment('PERF_PHASE', defaultValue: 'scenarios');
const layout = String.fromEnvironment('PERF_LAYOUT', defaultValue: 'narrow');
const profileCpu = bool.fromEnvironment('PERF_PROFILE');
const traceWidgets = bool.fromEnvironment('PERF_TRACE_WIDGETS');
const idleSeconds = int.fromEnvironment('PERF_IDLE_SECONDS', defaultValue: 30);
const only = String.fromEnvironment('PERF_ONLY');

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'perf $phase',
    (widgetTester) async {
      final launch = Stopwatch()..start();
      if (layout == 'narrow' && defaultTargetPlatform == TargetPlatform.linux) {
        widgetTester.view.devicePixelRatio = 2;
        widgetTester.view.physicalSize = const Size(900, 1800);
        addTearDown(widgetTester.view.reset);
      }
      final tester = await widgetTester.startFluffyChatTest();
      // The magic client id -1 that enterText falls back to is only accepted in
      // debug builds, so in --profile runs typed text would be dropped silently:
      widgetTester.testTextInput.register();
      addTearDown(widgetTester.testTextInput.unregister);

      Future<void> settle([int maxFrames = 40]) async {
        for (var i = 0; i < maxFrames; i++) {
          await widgetTester.pump(const Duration(milliseconds: 50));
          if (!widgetTester.binding.hasScheduledFrame) break;
        }
      }

      Future<void> until(
        Finder finder, {
        Duration timeout = const Duration(seconds: 20),
      }) async {
        final end = DateTime.now().add(timeout);
        while (finder.evaluate().isEmpty) {
          if (DateTime.now().isAfter(end)) {
            throw Exception(
              'timeout waiting for ${finder.describeMatch(Plurality.one)}',
            );
          }
          await widgetTester.pump(const Duration(milliseconds: 16));
        }
      }

      Future<void> typeText(Finder finder, String text) async {
        widgetTester.binding.focusedEditable = null;
        await widgetTester.enterText(finder, text);
      }

      Future<void> expectText(Finder finder, String text) async {
        await widgetTester.pump();
        final actual = widgetTester
            .state<EditableTextState>(
              find.descendant(
                of: finder,
                matching: find.byType(EditableText),
                matchRoot: true,
              ),
            )
            .textEditingValue
            .text;
        if (actual != text) {
          throw StateError('typed "$text" but the field holds "$actual"');
        }
      }

      Future<void> tap(Finder finder, {int index = 0}) async {
        await until(finder);
        await widgetTester.tap(finder.at(index), warnIfMissed: false);
        await settle();
      }

      if (phase == 'login') {
        await tester.waitFor(IntroPage);
        final sw = Stopwatch()..start();
        final matrix = Matrix.of(widgetTester.element(find.byType(IntroPage)));
        final client = await matrix.getLoginClient();
        await client.checkHomeserver(Uri.parse('http://$homeserver'));
        await client.login(
          LoginType.mLoginPassword,
          identifier: AuthenticationUserIdentifier(user: user1Name),
          password: user1Pw,
        );
        await realDelay(widgetTester, const Duration(seconds: 2));
        FluffyChatApp.router.go('/rooms');
        await tester.waitFor(ChatListItem, timeout: const Duration(minutes: 3));
        await client.onSync.stream.firstWhere((_) => client.prevBatch != null);
        // ignore: avoid_print
        print(
          'PERF_RESULT {"name":"login_to_first_sync","wall_ms":${sw.elapsedMilliseconds}}',
        );
        results.add(
          PerfResult(
            'login_to_first_sync',
            sw.elapsedMilliseconds,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
          ),
        );
        publishResults(binding);
        await realDelay(widgetTester, const Duration(seconds: 15));
        return;
      }

      await until(
        find.byType(ChatListItem),
        timeout: const Duration(minutes: 3),
      );
      launch.stop();
      // ignore: avoid_print
      print(
        'PERF_RESULT {"name":"startup_to_chat_list","wall_ms":${launch.elapsedMilliseconds}}',
      );
      results.add(
        PerfResult(
          'startup_to_chat_list',
          launch.elapsedMilliseconds,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
        ),
      );
      if (profileCpu) {
        await profiler.connect();
        if (traceWidgets) {
          debugProfileBuildsEnabled = true;
          debugProfileLayoutsEnabled = true;
          debugProfilePaintsEnabled = true;
        }
      }
      await realDelay(widgetTester, const Duration(seconds: 10));

      BuildContext ctx() => widgetTester.element(find.byType(ChatList));
      Client client() => Matrix.of(ctx()).client;
      Room room(String name) =>
          client().rooms.firstWhere((r) => r.name == name);
      Future<void> go(String path) async {
        FluffyChatApp.router.go(path);
        await settle();
      }

      Future<void> home() async {
        await AppSettings.displayNavigationRail.setItem(false);
        final resize = defaultTargetPlatform == TargetPlatform.linux;
        if (resize) widgetTester.view.physicalSize = const Size(901, 1800);
        await settle();
        if (resize) widgetTester.view.physicalSize = const Size(900, 1800);
        await go('/rooms');
        final list = find.byType(ChatList);
        if (list.evaluate().isNotEmpty) {
          widgetTester.state<ChatListController>(list).clearActiveSpace();
          await settle();
        }
        await until(find.byType(ChatListItem));
      }

      Future<void> scenario(
        String name,
        Future<void> Function() body, {
        Future<void> Function()? setup,
      }) async {
        if (only.isNotEmpty && !only.split(',').contains(name)) return;
        try {
          await setup?.call();
          await measure(binding, name, body);
        } catch (e) {
          // ignore: avoid_print
          print('PERF_FAILED $name $e');
          results.add(PerfResult(name, -1, 0, 0, 0, 0, 0, 0, 0, 0));
        }
        try {
          await home();
        } catch (e) {
          // ignore: avoid_print
          print('PERF_FAILED home_after_$name $e');
        }
      }

      Future<void> flingList(
        Finder f, {
        int times = 3,
        double dy = -900,
      }) async {
        for (var i = 0; i < times; i++) {
          await widgetTester.fling(f, Offset(0, dy), 4000);
          await settle();
        }
      }

      Future<void> openChat(String roomName) async {
        final sw = Stopwatch()..start();
        FluffyChatApp.router.go('/rooms/${room(roomName).id}');
        await until(find.byType(ChatView));
        final view = sw.elapsedMilliseconds;
        await until(find.byType(Message));
        // ignore: avoid_print
        print(
          'PERF_PHASE open_chat view_ms=$view first_message_ms=${sw.elapsedMilliseconds}',
        );
        await settle();
      }

      await scenario('chat_list_fling', () async {
        final list = find.byType(CustomScrollView).first;
        await flingList(list, times: 4);
        await flingList(list, times: 4, dy: 900);
      });

      ChatListController chatList() =>
          widgetTester.state<ChatListController>(find.byType(ChatList));
      Finder searchField() => find.byWidgetPredicate(
        (w) => w is TextField && w.controller == chatList().searchController,
      );

      Future<void> search(String text) async {
        await typeText(searchField(), text);
        await expectText(searchField(), text);
        await settle();
      }

      void printSearchState(String step) {
        final c = chatList();
        // ignore: avoid_print
        print(
          'PERF_PHASE search step=$step rooms=${client().rooms.length} '
          'searchMode=${c.isSearchMode} text="${c.searchController.text}" '
          'items=${find.byType(ChatListItem).evaluate().length}',
        );
      }

      await scenario('chat_list_search', () async {
        await search('Group 01');
        printSearchState('typed');
        await search('');
        printSearchState('cleared');
      });

      await scenario(
        'chat_list_search_clear',
        setup: () async {
          await search('Group 01');
          printSearchState('typed');
        },
        () async {
          await search('');
          printSearchState('cleared');
        },
      );

      await scenario('chat_list_filter_chips', () async {
        for (var i = 1; i < 4; i++) {
          await tap(find.byType(FilterChip), index: i);
        }
        await tap(find.byType(FilterChip));
      });

      await scenario('chat_list_idle_live', () async {
        await idle(binding, Duration(seconds: idleSeconds));
      });

      await scenario('rail_open', () async {
        await tap(find.byIcon(Icons.menu));
        await until(find.byType(NaviRailItem));
      });

      await scenario('space_switch_x10', () async {
        await tap(find.byIcon(Icons.menu));
        const topLevelSpaces = [0, 2, 5, 6];
        for (var i = 0; i < 10; i++) {
          await tap(find.byTooltip('Space ${topLevelSpaces[i % 4]}'));
          await until(
            find.text('Search'),
            timeout: const Duration(seconds: 10),
          );
          await tap(find.byTooltip('Chats'));
        }
      });

      await scenario('space_view_scroll', () async {
        await tap(find.byIcon(Icons.menu));
        await tap(find.byTooltip('Space 0'));
        await flingList(find.byType(CustomScrollView).first, times: 3);
      });

      await scenario('rail_scroll', () async {
        await tap(find.byIcon(Icons.menu));
        await flingList(find.byType(ListView).first, times: 2, dy: -500);
      });

      await scenario('open_close_chat_x5', () async {
        for (var i = 0; i < 5; i++) {
          await tap(find.byType(ChatListItem), index: i + 2);
          await until(find.byType(ChatView));
          await tap(find.byTooltip('Back'));
        }
      });

      await scenario('open_hot_chat', () => openChat('Hot 0'));

      await scenario(
        'chat_timeline_scroll',
        () async {
          await flingList(find.byType(Scrollable).first, times: 8, dy: 800);
        },
        setup: () async {
          await openChat('Hot 1');
        },
      );

      await scenario(
        'chat_history_to_top',
        () async {
          await flingList(find.byType(Scrollable).first, times: 25, dy: 1500);
        },
        setup: () async {
          await openChat('Hot 2');
        },
      );

      await scenario(
        'composer_typing',
        () async {
          final input = find.byKey(const Key('chat_input_field'));
          var text = '';
          for (final ch in 'hello this is a typing test'.split('')) {
            text += ch;
            await typeText(input, text);
            await widgetTester.pump(const Duration(milliseconds: 60));
          }
          await expectText(input, text);
          await typeText(input, '');
          await settle();
        },
        setup: () async {
          await openChat('Hot 3');
        },
      );

      await scenario(
        'mention_autocomplete',
        () async {
          final input = find.byKey(const Key('chat_input_field'));
          await typeText(input, '@use');
          await expectText(input, '@use');
          await settle();
          await typeText(input, '@user00');
          await expectText(input, '@user00');
          await settle();
        },
        setup: () async {
          await openChat('Bridge-like 0 (500)');
        },
      );

      await scenario(
        'emoji_autocomplete',
        () async {
          final input = find.byKey(const Key('chat_input_field'));
          await typeText(input, ':smi');
          await expectText(input, ':smi');
          await settle();
          await typeText(input, ':pack0');
          await expectText(input, ':pack0');
          await settle();
        },
        setup: () async {
          await openChat('Hot 3');
        },
      );

      await scenario(
        'send_text',
        () async {
          final input = find.byKey(const Key('chat_input_field'));
          final text = 'perf message ${DateTime.now().microsecondsSinceEpoch}';
          await typeText(input, text);
          await expectText(input, text);
          await settle();
          await widgetTester.tap(
            find.byKey(const Key('send_button')).first,
            warnIfMissed: false,
          );
          await widgetTester.pump(const Duration(milliseconds: 200));
          if (find.byKey(const Key('send_button')).evaluate().isNotEmpty) {
            await widgetTester.testTextInput.receiveAction(
              TextInputAction.send,
            );
          }
          await until(find.textContaining(text, findRichText: true));
        },
        setup: () async {
          await openChat('Hot 4');
        },
      );

      await scenario(
        'message_long_press_menu',
        () async {
          await widgetTester.longPress(
            find.byType(Message).first,
            warnIfMissed: false,
          );
          await settle();
        },
        setup: () async {
          await openChat('Hot 5');
        },
      );

      await scenario(
        'image_viewer_open',
        () async {
          await tap(find.byType(ImageBubble));
          await settle(80);
        },
        setup: () async {
          await openChat('Hot 6');
          for (
            var i = 0;
            i < 15 && find.byType(ImageBubble).evaluate().isEmpty;
            i++
          ) {
            await flingList(find.byType(Scrollable).first, times: 1, dy: 800);
          }
        },
      );

      await scenario(
        'emoji_picker_open',
        () async {
          await tap(find.byTooltip('Emojis'));
        },
        setup: () async {
          await openChat('Hot 7');
        },
      );

      await scenario(
        'emoji_picker_scroll',
        () async {
          await flingList(find.byType(Scrollable).last, times: 3);
        },
        setup: () async {
          await openChat('Hot 7');
          await tap(find.byTooltip('Emojis'));
        },
      );

      await scenario(
        'sticker_tab_open',
        () async {
          await tap(find.text('Stickers'));
        },
        setup: () async {
          await openChat('Hot 7');
          await tap(find.byTooltip('Emojis'));
        },
      );

      await scenario(
        'sticker_picker_scroll',
        () async {
          await flingList(find.byType(Scrollable).last, times: 3);
        },
        setup: () async {
          await openChat('Hot 7');
          await tap(find.byTooltip('Emojis'));
          await tap(find.text('Stickers'));
        },
      );

      await scenario('room_details_500', () async {
        await go('/rooms/${room('Bridge-like 0 (500)').id}/details');
        await until(find.text('Chat details'));
      });

      await scenario('room_members_500', () async {
        await go('/rooms/${room('Bridge-like 0 (500)').id}/details/members');
        await flingList(find.byType(Scrollable).first, times: 4);
      });

      for (final sub in ['access', 'permissions', 'invite', 'emotes']) {
        await scenario('room_settings_$sub', () async {
          await go('/rooms/${room('Hot 0').id}/details/$sub');
        });
      }

      await scenario('room_encryption', () async {
        await go('/rooms/${room('Hot 0').id}/encryption');
      });

      await scenario('room_search', () async {
        await go('/rooms/${room('Hot 0').id}/search');
        final field = find.byWidgetPredicate(
          (w) =>
              w is TextField &&
              w.controller ==
                  widgetTester
                      .state<ChatSearchController>(find.byType(ChatSearchPage))
                      .searchController,
        );
        await typeText(field, 'meeting');
        await expectText(field, 'meeting');
        await settle(80);
      });

      await scenario('stickers_room_emotes_editor', () async {
        await go('/rooms/${room('Stickers').id}/details/emotes');
        await flingList(find.byType(Scrollable).first, times: 3);
      });

      for (final page in [
        'settings',
        'settings/notifications',
        'settings/style',
        'settings/devices',
        'settings/chat',
        'settings/chat/emotes',
        'settings/homeserver',
        'settings/security',
        'settings/security/ignorelist',
        'settings/security/password',
        'settings/security/3pid',
        'newprivatechat',
        'newgroup',
        'newspace',
        'archive',
      ]) {
        await scenario('page_${page.replaceAll('/', '_')}', () async {
          await go('/rooms/$page');
          await settle(80);
        });
      }

      await scenario('theme_dark_switch', () async {
        final theme = ThemeController.of(ctx());
        await theme.setThemeMode(ThemeMode.dark);
        await settle();
        await theme.setThemeMode(ThemeMode.light);
        await settle();
      });

      await scenario('app_resume', () async {
        binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await Future<void>.delayed(const Duration(seconds: 2));
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await settle();
        await until(find.byType(ChatListItem));
      });

      Future<void> idleBody() async {
        if (traceWidgets) {
          final owners = <String>[];
          void visit(Element e) {
            if (e is StatefulElement && e.state is TickerProvider) {
              owners.add(e.widget.runtimeType.toString());
            }
            e.visitChildren(visit);
          }

          widgetTester.binding.rootElement!.visitChildren(visit);
          // ignore: avoid_print
          print(
            'PERF_TICKERS transient=${SchedulerBinding.instance.transientCallbackCount} owners=${owners.toSet()}',
          );
        }
        await idle(binding, Duration(seconds: idleSeconds));
      }

      Future<void> settleIdle() =>
          realDelay(widgetTester, const Duration(seconds: 3));
      await scenario('idle_chat_list', idleBody);
      await scenario(
        'idle_chat',
        idleBody,
        setup: () async {
          await openChat('Hot 0');
          await settleIdle();
        },
      );
      await scenario(
        'idle_space_view',
        idleBody,
        setup: () async {
          await tap(find.byIcon(Icons.menu));
          await tap(find.byTooltip('Space 0'));
          await settleIdle();
        },
      );
      await scenario(
        'idle_settings',
        idleBody,
        setup: () async {
          await go('/rooms/settings');
          await settleIdle();
        },
      );
      await scenario(
        'idle_emoji_picker',
        idleBody,
        setup: () async {
          await openChat('Hot 7');
          await tap(find.byTooltip('Emojis'));
          await settleIdle();
        },
      );

      publishResults(binding);
      expect(ChatList, isNotNull);
    },
    timeout: const Timeout(Duration(minutes: 40)),
    semanticsEnabled: false,
  );
}
