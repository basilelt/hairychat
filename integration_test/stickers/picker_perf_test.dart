// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:fluffychat/pages/chat/sticker_picker_dialog.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart' show TabBar;

import '../data/environment_constants.dart';
import '../utils/fluffy_chat_tester.dart';
import 'harness.dart';

const roomIdFile = String.fromEnvironment(
  'SEED_ROOM_FILE',
  defaultValue: '/tmp/hairy-seed/room_id',
);

String stats(String name, List<FrameTiming> t) {
  if (t.isEmpty) return '[PERF] $name: no frames';
  double ms(Duration d) => d.inMicroseconds / 1000;
  final build = t.map((f) => ms(f.buildDuration)).toList()..sort();
  final raster = t.map((f) => ms(f.rasterDuration)).toList()..sort();
  final total = t.map((f) => ms(f.totalSpan)).toList()..sort();
  double p(List<double> l, double q) => l[((l.length - 1) * q).round()];
  final avg = total.reduce((a, b) => a + b) / total.length;
  final slow = total.where((x) => x > 16.7).length;
  return '[PERF] $name: frames=${t.length} build p50=${p(build, .5).toStringAsFixed(1)} '
      'p90=${p(build, .9).toStringAsFixed(1)} max=${build.last.toStringAsFixed(1)} | '
      'raster p50=${p(raster, .5).toStringAsFixed(1)} p90=${p(raster, .9).toStringAsFixed(1)} '
      'max=${raster.last.toStringAsFixed(1)} | total avg=${avg.toStringAsFixed(1)} '
      'p90=${p(total, .9).toStringAsFixed(1)} max=${total.last.toStringAsFixed(1)} | '
      'frames>16.7ms=$slow';
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Sticker picker performance', (widgetTester) async {
    final stickerRoomId = File(roomIdFile).readAsStringSync().trim();
    final login = await http.post(
      Uri.parse('http://$homeserver/_matrix/client/v3/login'),
      body: jsonEncode({
        'type': 'm.login.password',
        'identifier': {'type': 'm.id.user', 'user': user1Name},
        'password': user1Pw,
      }),
    );
    final token = (jsonDecode(login.body) as Map)['access_token'];
    final rooms = {
      'rooms': {
        stickerRoomId: {
          for (final k in ['cats', 'dogs', 'memes', 'emoji']) k: {},
        },
      },
    };
    await http.put(
      Uri.parse(
        'http://$homeserver/_matrix/client/v3/user/%40alice%3Alocalhost/account_data/im.ponies.emote_rooms',
      ),
      headers: {'Authorization': 'Bearer $token'},
      body: jsonEncode(rooms),
    );

    final tester = await widgetTester.startFluffyChatTest();
    await tester.loginAndOpenGroup();
    await widgetTester.pump(const Duration(seconds: 5));

    for (var run = 1; run <= 3; run++) {
      final frames = <FrameTiming>[];
      void cb(List<FrameTiming> t) => frames.addAll(t);
      SchedulerBinding.instance.addTimingsCallback(cb);
      final sw = Stopwatch()..start();
      await widgetTester.tap(find.byTooltip('Emojis'));
      await widgetTester.pump(const Duration(seconds: 1));
      sw
        ..reset()
        ..start();
      await widgetTester.tap(
        find.descendant(
          of: find.byType(TabBar),
          matching: find.text('Stickers'),
        ),
      );
      final dialog = find.byType(StickerPickerDialog);
      while (find
              .descendant(of: dialog, matching: find.byType(MxcImage))
              .evaluate()
              .isEmpty &&
          sw.elapsedMilliseconds < 60000) {
        await widgetTester.pump(const Duration(milliseconds: 16));
      }
      final firstTile = sw.elapsedMilliseconds;
      while (find
                  .descendant(of: dialog, matching: find.byType(Image))
                  .evaluate()
                  .length <
              12 &&
          sw.elapsedMilliseconds < 30000) {
        await widgetTester.pump(const Duration(milliseconds: 16));
      }
      final visible = sw.elapsedMilliseconds;
      await widgetTester.pump(const Duration(seconds: 1));
      SchedulerBinding.instance.removeTimingsCallback(cb);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      debugPrint(
        '[PERF] run $run open: first MxcImage ${firstTile}ms, 12 images decoded ${visible}ms',
      );
      debugPrint(stats('run $run open frames', frames));

      final scrollFrames = <FrameTiming>[];
      void cb2(List<FrameTiming> t) => scrollFrames.addAll(t);
      SchedulerBinding.instance.addTimingsCallback(cb2);
      final scrollable = find
          .descendant(of: dialog, matching: find.byType(Scrollable))
          .first;
      for (var i = 0; i < 6; i++) {
        await widgetTester.fling(scrollable, const Offset(0, -600), 2500);
        await widgetTester.pump(const Duration(milliseconds: 600));
      }
      for (var i = 0; i < 4; i++) {
        await widgetTester.fling(scrollable, const Offset(0, 600), 2500);
        await widgetTester.pump(const Duration(milliseconds: 600));
      }
      SchedulerBinding.instance.removeTimingsCallback(cb2);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      debugPrint(stats('run $run scroll frames', scrollFrames));

      await widgetTester.tap(find.byTooltip('Emojis'));
      await widgetTester.pump(const Duration(seconds: 1));
    }
  });
}
