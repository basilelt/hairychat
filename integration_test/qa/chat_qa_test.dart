// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cross_file/cross_file.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/reply_display.dart';
import 'package:fluffychat/pages/chat/send_file_dialog.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/intro/intro_page.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/play_pause_icon.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/environment_constants.dart';
import '../utils/fluffy_chat_tester.dart';

const shotsDir = String.fromEnvironment(
  'SHOTS_DIR',
  defaultValue: '/tmp/hairy-qa-chat-shots',
);
const theme = String.fromEnvironment('THEME', defaultValue: 'light');
const seedDir = String.fromEnvironment(
  'SEED_OUT',
  defaultValue: '/tmp/hairy-qa-chat-seed',
);
const onlyWidth = int.fromEnvironment('ONLY_WIDTH');
const onlySweep = bool.fromEnvironment('ONLY_SWEEP');

final errors = <String>[];
final failedSteps = <String>[];
var windowSize = '1280x720';
var width = 0;

Future<void> pumpFor(WidgetTester t, Duration d) async {
  final end = DateTime.now().add(d);
  while (DateTime.now().isBefore(end)) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<void> until(
  WidgetTester t,
  String what,
  bool Function() test, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final end = DateTime.now().add(timeout);
  while (!test()) {
    if (DateTime.now().isAfter(end)) throw Exception('Timed out: $what');
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> setSize(WidgetTester t, int w, int h) async {
  windowSize = '${w}x$h';
  width = w;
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

Future<void> shot(WidgetTester t, String name) async {
  await pumpFor(t, const Duration(milliseconds: 700));
  await Directory(shotsDir).create(recursive: true);
  await Process.run('import', [
    '-window',
    'root',
    '-crop',
    '$windowSize+0+0',
    '$shotsDir/$name-$theme-$width.png',
  ]);
}

void installCollector() {
  FlutterError.onError = (details) {
    errors.add(details.exceptionAsString().split('\n').first);
    final full = details.toString();
    debugPrint(
      '[QA-ERROR] ${full.substring(0, full.length > 2500 ? 2500 : full.length)}',
    );
  };
}

Future<void> typeInto(WidgetTester t, String text) async {
  final input = find.byType(EditableText).last;
  await t.tap(input);
  t.binding.focusedEditable = null;
  await t.enterText(input, text);
}

Future<void> step(String name, Future<void> Function() body) async {
  installCollector();
  final before = errors.length;
  try {
    await body();
  } catch (e) {
    failedSteps.add('[$width $theme] $name: $e');
  }
  if (errors.length > before) {
    failedSteps.add(
      '[$width $theme] $name: ${errors.length - before} framework error(s)',
    );
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Chat QA walk', (widgetTester) async {
    final t = widgetTester;
    final rooms =
        jsonDecode(File('$seedDir/rooms.json').readAsStringSync())
            as Map<String, dynamic>;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('theme_mode', theme);

    await setSize(t, 412, 892);
    await t.startFluffyChatTest();
    installCollector();

    await until(
      t,
      'app start',
      () =>
          find.byType(IntroPage).evaluate().isNotEmpty ||
          find.byType(ChatList).evaluate().isNotEmpty,
    );
    final client = Matrix.of(t.element(find.byType(Scaffold).first)).client;
    if (!client.isLogged()) {
      await client.checkHomeserver(Uri.parse('http://$homeserver'));
      await client.login(
        LoginType.mLoginPassword,
        identifier: AuthenticationUserIdentifier(user: user1Name),
        password: user1Pw,
        initialDeviceDisplayName: 'qa chat',
      );
    }
    await until(t, 'sync', () => client.prevBatch != null);
    await until(t, 'rooms', () => client.rooms.length >= 6);
    await pumpFor(t, const Duration(seconds: 2));

    Future<void> goRoom(String id) async {
      FluffyChatApp.router.go('/rooms');
      await pumpFor(t, const Duration(milliseconds: 600));
      FluffyChatApp.router.go('/rooms/$id');
      await until(
        t,
        'chat open',
        () => find.byType(ChatPageWithRoom).evaluate().isNotEmpty,
      );
      await pumpFor(t, const Duration(seconds: 2));
    }

    Future<void> bottom() async {
      final fab = find.byIcon(Icons.arrow_downward_outlined);
      if (fab.evaluate().isEmpty) return;
      await t.tap(fab.first);
      await pumpFor(t, const Duration(seconds: 1));
    }

    Future<void> dismiss() async {
      final ctx = t.element(find.byType(Scaffold).first);
      Navigator.of(ctx, rootNavigator: true).popUntil((r) => r.isFirst);
      await pumpFor(t, const Duration(milliseconds: 500));
    }

    Future<void> openSendDialog(
      Room room,
      String path, {
      Event? inReplyTo,
    }) async {
      final ctx = t.element(find.byType(Scaffold).first);
      unawaited(
        showDialog(
          context: ctx,
          builder: (_) => SendFileDialog(
            room: room,
            files: [XFile(path)],
            outerContext: ctx,
            threadLastEventId: null,
            threadRootEventId: null,
            inReplyTo: inReplyTo,
          ),
        ),
      );
      await until(
        t,
        'send dialog',
        () => find.byType(SendFileDialog).evaluate().isNotEmpty,
      );
      await pumpFor(t, const Duration(seconds: 2));
    }

    final widths = [
      if (!onlySweep && (onlyWidth == 0 || onlyWidth == 412)) 412,
      if (!onlySweep && (onlyWidth == 0 || onlyWidth == 1100)) 1100,
    ];
    for (final w in widths) {
      await setSize(t, w, w == 412 ? 892 : 900);
      FluffyChatApp.router.go('/rooms');
      await pumpFor(t, const Duration(seconds: 1));
      final main = rooms['main'] as String;

      await step('list', () async {
        await shot(t, '01-list');
        for (final f in ['Unread', 'Groups', 'Messages']) {
          final c = find.text(f);
          if (c.evaluate().isNotEmpty) {
            await t.tap(c.first);
            await pumpFor(t, const Duration(milliseconds: 500));
            await shot(t, '02-filter-$f');
          }
        }
        final all = find.text('All');
        if (all.evaluate().isNotEmpty) await t.tap(all.first);
        await pumpFor(t, const Duration(milliseconds: 500));
      });

      await step('search', () async {
        await t.tap(find.byTooltip('Search').first);
        await pumpFor(t, const Duration(milliseconds: 600));
        await t.enterText(find.byType(TextField).first, 'Encrypted');
        await pumpFor(t, const Duration(seconds: 1));
        await shot(t, '03-search');
        await t.enterText(find.byType(TextField).first, '');
        await t.tap(find.byIcon(Icons.close_outlined).first);
        await pumpFor(t, const Duration(milliseconds: 500));
        FluffyChatApp.router.go('/rooms');
        await pumpFor(t, const Duration(milliseconds: 500));
      });

      await step('room-open', () async {
        await goRoom(main);
        final r = client.getRoomById(RoomId(main))!;
        debugPrint(
          '[QA] pinned=${r.pinnedEventIds} '
          'state=${r.getState(EventTypes.RoomPinnedEvents)}',
        );
        await shot(t, '10-room');
      });

      await step('timeline-scroll', () async {
        final list = find.byType(Scrollable).first;
        for (var i = 0; i < 4; i++) {
          await t.fling(list, const Offset(0, 500), 2000);
          await pumpFor(t, const Duration(milliseconds: 400));
        }
        await shot(t, '11-scrolled-up');
        for (var i = 0; i < 6; i++) {
          await t.fling(list, const Offset(0, -500), 3000);
          await pumpFor(t, const Duration(milliseconds: 300));
        }
        await shot(t, '12-scrolled-down');
      });

      await step('composer-text', () async {
        final input = find.byType(EditableText).last;
        await t.tap(input);
        await t.enterText(input, 'Hello **markdown** from QA');
        await pumpFor(t, const Duration(milliseconds: 500));
        await shot(t, '20-composer-typed');
        await t.enterText(input, List.filled(12, 'long draft line').join('\n'));
        await pumpFor(t, const Duration(milliseconds: 500));
        await shot(t, '20b-composer-multiline');
        await t.enterText(input, 'Hello **markdown** from QA');
        await pumpFor(t, const Duration(milliseconds: 300));
        await t.tap(find.byKey(const Key('send_button')));
        await pumpFor(t, const Duration(seconds: 2));
        await shot(t, '21-sent');
      });

      await step('mention', () async {
        await typeInto(t, 'hi @bo');
        await pumpFor(t, const Duration(seconds: 1));
        await shot(t, '22-mention');
        await typeInto(t, ':smi');
        await pumpFor(t, const Duration(seconds: 1));
        await shot(t, '23-emoji-suggest');
        await typeInto(t, '');
        await pumpFor(t, const Duration(milliseconds: 300));
      });

      await step('emoji-picker', () async {
        await t.tap(find.byTooltip('Emojis'));
        await pumpFor(t, const Duration(seconds: 1));
        await shot(t, '30-emoji');
        for (final tab in ['Stickers', 'Custom', 'GIFs']) {
          final f = find.descendant(
            of: find.byType(TabBar),
            matching: find.text(tab),
          );
          if (f.evaluate().isNotEmpty) {
            await t.tap(f);
            await pumpFor(t, const Duration(seconds: 1));
            await shot(t, '31-picker-$tab');
          }
        }
        await t.tap(find.byTooltip('Emojis'));
        await pumpFor(t, const Duration(milliseconds: 500));
      });

      await step('add-menu', () async {
        await t.tap(find.byIcon(Icons.add_circle_outline));
        await pumpFor(t, const Duration(milliseconds: 800));
        await shot(t, '40-add-menu');
        await dismiss();
      });

      await step('select-mode', () async {
        await bottom();
        await t.longPress(find.textContaining('Hey @alice').first);
        await pumpFor(t, const Duration(seconds: 1));
        await shot(t, '50-select-other');
        await t.tap(find.byIcon(Icons.more_vert).last);
        await pumpFor(t, const Duration(milliseconds: 800));
        await shot(t, '51-select-more-menu');
        await t.tap(find.text('Translate'));
        await pumpFor(t, const Duration(seconds: 2));
        await shot(t, '51b-translate');
        await dismiss();
        await goRoom(main);
      });

      await step('reply', () async {
        await bottom();
        await t.longPress(find.textContaining('Hey @alice').first);
        await pumpFor(t, const Duration(milliseconds: 800));
        await t.tap(find.text('Reply').first);
        await pumpFor(t, const Duration(milliseconds: 700));
        await shot(t, '52-replying');
      });

      await step('edit-while-replying', () async {
        await bottom();
        await t.longPress(
          find.textContaining('from QA', findRichText: true).last,
        );
        await pumpFor(t, const Duration(milliseconds: 800));
        await t.tap(find.byTooltip('Edit').first);
        await pumpFor(t, const Duration(milliseconds: 800));
        await shot(t, '54-editing');
        expect(
          find.descendant(
            of: find.byType(ReplyDisplay),
            matching: find.byIcon(Icons.edit),
          ),
          findsOneWidget,
          reason: 'edit banner replaces the reply banner',
        );
        await typeInto(t, 'Edited by QA');
        await pumpFor(t, const Duration(milliseconds: 300));
        await t.tap(find.byKey(const Key('send_button')));
        await pumpFor(t, const Duration(seconds: 2));
        await shot(t, '55-edited');
      });

      await step('react-delete', () async {
        await bottom();
        await t.longPress(find.text('Edited by QA').first);
        await pumpFor(t, const Duration(milliseconds: 800));
        await t.tap(find.text('😂').first);
        await pumpFor(t, const Duration(seconds: 2));
        await shot(t, '56-reacted');
        await bottom();
        await t.longPress(find.text('Edited by QA').first);
        await pumpFor(t, const Duration(milliseconds: 800));
        await t.tap(find.byTooltip('Redact message').first);
        await pumpFor(t, const Duration(seconds: 1));
        await shot(t, '57-delete-dialog');
        await dismiss();
        await goRoom(main);
      });

      await step('voice-bubble', () async {
        await t.tap(find.byType(PlayPauseIcon).first);
        await pumpFor(t, const Duration(seconds: 1));
        await shot(t, '60-voice-playing');
        await t.tap(find.text('Transcribe').first);
        await pumpFor(t, const Duration(seconds: 2));
        await shot(t, '61-transcribe');
        await dismiss();
      });

      await step('send-dialogs', () async {
        final room = client.getRoomById(RoomId(main))!;
        const media = '$seedDir/media';
        await AppSettings.fitDiscordLimit.setItem(true);
        await AppSettings.fitTargetMb.setItem(8.0);
        for (final f in ['photo.png', 'clip.mp4', 'notes.txt']) {
          await openSendDialog(room, '$media/$f');
          await shot(t, '65-send-$f');
          await dismiss();
        }
        await AppSettings.fitDiscordLimit.setItem(false);
        final timeline = await room.getTimeline();
        final replyTarget = timeline.events.firstWhere(
          (e) =>
              e.type == EventTypes.Message &&
              e.messageType == MessageTypes.Text &&
              e.relationshipType == null,
        );
        await openSendDialog(room, '$media/photo.png', inReplyTo: replyTarget);
        await shot(t, '66-send-photo-nofit');
        await t.tap(find.byKey(const ValueKey('send_file_send_button')));
        await until(t, 'image sent as a reply', () {
          final sent = room.lastEvent;
          return sent != null &&
              sent.status.isSent &&
              sent.messageType == MessageTypes.Image &&
              sent.inReplyToEventId(includingFallback: false) ==
                  replyTarget.eventId;
        });
        await pumpFor(t, const Duration(seconds: 1));
        await shot(t, '67-image-sent');
      });

      await step('room-details', () async {
        FluffyChatApp.router.go('/rooms/$main/details');
        await pumpFor(t, const Duration(seconds: 2));
        await shot(t, '70-details');
        await t.drag(find.byType(Scrollable).last, const Offset(0, -600));
        await pumpFor(t, const Duration(milliseconds: 500));
        await shot(t, '71-details-scrolled');
      });

      await step('encrypted', () async {
        await goRoom(rooms['enc'] as String);
        await shot(t, '80-encrypted');
        final input = find.byType(EditableText).last;
        await t.enterText(input, 'secret from QA');
        await pumpFor(t, const Duration(milliseconds: 300));
        await t.tap(find.byKey(const Key('send_button')));
        await pumpFor(t, const Duration(seconds: 3));
        await shot(t, '81-encrypted-sent');
      });

      await step('dm', () async {
        await goRoom(rooms['dm'] as String);
        await shot(t, '90-dm');
      });

      await step('invite', () async {
        await goRoom(rooms['inv'] as String);
        await shot(t, '91-invite');
      });

      await step('report-problem', () async {
        FluffyChatApp.router.go('/rooms/settings/report');
        await pumpFor(t, const Duration(seconds: 2));
        await shot(t, '95-report');
      });
    }

    for (final w in [320, 360, 480, 520, 600]) {
      final main = rooms['main'] as String;
      await step('sweep', () async {
        await setSize(t, w, 800);
        await goRoom(main);
        await shot(t, '96-sweep-idle');
        await typeInto(t, 'typed text');
        await pumpFor(t, const Duration(milliseconds: 600));
        await shot(t, '96-sweep-typed');
        await typeInto(t, '');
        await t.tap(find.byTooltip('Emojis'));
        await pumpFor(t, const Duration(seconds: 1));
        await shot(t, '96-sweep-picker');
        await t.tap(find.byTooltip('Emojis'));
        await pumpFor(t, const Duration(milliseconds: 500));
        await t.longPress(find.text('Edited by QA').first);
        await pumpFor(t, const Duration(milliseconds: 800));
        await shot(t, '96-sweep-select');
        await t.tap(find.text('Reply').first);
        await pumpFor(t, const Duration(milliseconds: 800));
        await shot(t, '96-sweep-reply');
        await typeInto(t, 'a reply with some text');
        await pumpFor(t, const Duration(milliseconds: 600));
        await shot(t, '96-sweep-reply-typed');
      });
    }

    debugPrint(
      '[QA] errors=${errors.length} failedSteps=${failedSteps.length}',
    );
    for (final s in failedSteps) {
      debugPrint('[QA-FAIL] $s');
    }
    await Directory(shotsDir).create(recursive: true);
    File('$shotsDir/summary-$theme.txt').writeAsStringSync(
      'errors=${errors.length}\n${failedSteps.join('\n')}\n${errors.join('\n')}\n',
    );
    if (failedSteps.isNotEmpty || errors.isNotEmpty) exit(1);
  });
}
