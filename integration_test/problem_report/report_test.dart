// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/intro/intro_page.dart';
import 'package:fluffychat/pages/problem_report/problem_report_preview.dart';
import 'package:fluffychat/pages/problem_report/problem_report_session.dart';
import 'package:fluffychat/utils/problem_report/lag_recorder.dart';
import 'package:fluffychat/utils/problem_report/report_trace.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/environment_constants.dart';
import '../utils/fluffy_chat_tester.dart';

const shotsDir = String.fromEnvironment(
  'SHOTS_DIR',
  defaultValue: '/tmp/hairy-report-shots',
);
const theme = String.fromEnvironment('THEME', defaultValue: 'light');
const seedDir = String.fromEnvironment(
  'SEED_OUT',
  defaultValue: '/tmp/hairy-report-seed',
);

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
  Duration timeout = const Duration(seconds: 60),
}) async {
  final end = DateTime.now().add(timeout);
  while (!test()) {
    if (DateTime.now().isAfter(end)) throw Exception('Timed out: $what');
    await t.pump(const Duration(milliseconds: 100));
  }
}

var windowSize = '1280x720';

Future<void> setSize(WidgetTester t, int w, int h) async {
  windowSize = '${w}x$h';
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
    '$shotsDir/$name-$theme.png',
  ]);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Lag recording produces a report without private data', (
    widgetTester,
  ) async {
    final seed =
        jsonDecode(File('$seedDir/canaries.json').readAsStringSync())
            as Map<String, dynamic>;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('theme_mode', theme);

    await setSize(widgetTester, 412, 892);
    final tester = await widgetTester.startFluffyChatTest();
    final t = widgetTester;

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
        initialDeviceDisplayName: 'report test',
      );
    }
    await until(t, 'sync', () => client.prevBatch != null);
    await until(t, 'rooms', () => client.rooms.length >= 30);
    FluffyChatApp.router.go('/rooms');
    await until(
      t,
      'chat list',
      () => find.byType(ChatList).evaluate().isNotEmpty,
    );
    await pumpFor(t, const Duration(seconds: 2));

    final brightness = Theme.of(
      t.element(find.byType(Scaffold).first),
    ).brightness;
    expect(
      brightness,
      theme == 'dark' ? Brightness.dark : Brightness.light,
      reason: 'theme_mode=$theme must be applied',
    );

    expect(LagRecorder.instance.isRecording, isFalse);
    expect(ReportTrace.active, isFalse);

    FluffyChatApp.router.go('/rooms/settings/report');
    await until(
      t,
      'report page',
      () => find.text('Report a problem').evaluate().isNotEmpty,
    );
    await pumpFor(t, const Duration(seconds: 1));
    await t.tap(find.text('Lag'));
    await t.pump(const Duration(milliseconds: 400));
    await t.enterText(
      find.byType(TextField).first,
      'Scrolling Canary Room 03 is slow',
    );
    await t.pump(const Duration(milliseconds: 300));
    await shot(t, 'report-start');

    await t.tap(find.text('Start recording'));
    await until(t, 'recording', () => LagRecorder.instance.isRecording);
    await until(
      t,
      'chat list again',
      () => find.byType(ChatList).evaluate().isNotEmpty,
    );
    await pumpFor(t, const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('report-recording-pill')), findsOneWidget);
    expect(
      WidgetsBinding.instance.platformDispatcher.onReportTimings,
      isNotNull,
    );

    Logs().w(
      'Sync failed for ${client.userID} on ${client.homeserver} token ${client.accessToken}',
    );
    final lastBody = client.rooms
        .firstWhere((r) => r.lastEvent != null)
        .lastEvent!
        .body;
    Logs().i('Room ${seed['rooms'][0]} Canary Room 00 says $lastBody');
    Logs().d('Payload', {'body': seed['message'], 'msgtype': 'm.text'});

    final list = find.byType(Scrollable).first;
    for (var i = 0; i < 3; i++) {
      await t.fling(list, const Offset(0, -500), 2500);
      await pumpFor(t, const Duration(milliseconds: 400));
    }
    for (var i = 0; i < 3; i++) {
      await t.fling(list, const Offset(0, 500), 2500);
      await pumpFor(t, const Duration(milliseconds: 400));
    }
    await shot(t, 'recording-pill');

    await setSize(widgetTester, 1100, 900);
    await pumpFor(t, const Duration(milliseconds: 500));
    final space = find.text('Canary Space Hq');
    if (space.evaluate().isNotEmpty) {
      await t.tap(space.first);
      await pumpFor(t, const Duration(seconds: 2));
    }
    await t.tap(find.textContaining('Canary Room').first);
    await until(
      t,
      'chat open',
      () => find.byTooltip('Emojis').evaluate().isNotEmpty,
    );
    await pumpFor(t, const Duration(seconds: 1));
    ScaffoldMessenger.of(
      t.element(find.byType(Scaffold).first),
    ).clearSnackBars();
    await pumpFor(t, const Duration(milliseconds: 500));
    await t.tap(find.byTooltip('Emojis'));
    await pumpFor(t, const Duration(seconds: 1));
    expect(
      FluffyChatApp.router.routerDelegate.currentConfiguration.fullPath,
      contains(':roomid'),
    );

    await setSize(widgetTester, 412, 892);
    await pumpFor(t, const Duration(milliseconds: 500));
    await t.tap(find.text('Stop'));
    await until(
      t,
      'preview',
      () => find
          .byKey(const ValueKey('report-privacy-note'))
          .evaluate()
          .isNotEmpty,
    );
    await pumpFor(t, const Duration(seconds: 1));
    expect(LagRecorder.instance.isRecording, isFalse);
    expect(ReportTrace.active, isFalse);
    await shot(t, 'preview-top');
    await t.drag(find.byType(Scrollable).first, const Offset(0, -700));
    await pumpFor(t, const Duration(milliseconds: 500));
    await shot(t, 'preview-lag');

    final report = ProblemReportSession.instance.report!;
    final json = report.exportJson();
    final md = report.exportMarkdown();
    final url = problemReportIssueUrl(report);
    final urlDecoded = Uri.decodeFull(url.toString().replaceAll('+', ' '));
    final fields = url.queryParameters.values.join('\n');

    final canaries = <String>{
      client.userID!,
      client.userID!.localpart,
      client.homeserver!.toString(),
      client.accessToken!,
      client.deviceID!,
      seed['message'] as String,
      'Canary Room',
      'Canary Space',
      'Topic canary',
      for (final r in client.rooms) ...[r.id, r.getLocalizedDisplayname()],
    }..removeWhere((e) => e.length < 4);
    final haystacks = {
      'json': json,
      'markdown': md,
      'url': url.toString(),
      'url decoded': urlDecoded,
      'url fields': fields,
      'summary': report.summaryMarkdown(),
    };
    for (final e in haystacks.entries) {
      for (final c in canaries) {
        expect(
          e.value.toLowerCase().contains(c.toLowerCase()),
          isFalse,
          reason: '"$c" leaked into ${e.key}',
        );
      }
    }
    expect(RegExp(r'[@!#$][\w.=\-]+:[\w.\-]+').hasMatch(json), isFalse);
    expect(RegExp(r'\b\d{1,3}(\.\d{1,3}){3}\b').hasMatch(json), isFalse);
    expect(url.toString().length, lessThanOrEqualTo(7000));
    expect(url.host, 'github.com');

    final parsed = jsonDecode(json) as Map<String, dynamic>;
    final lag = parsed['lag'] as Map<String, dynamic>;
    final frames = lag['frames'] as Map<String, dynamic>;
    expect(frames['count'] as int, greaterThan(0));
    expect(report.redactor.placeholderCount, greaterThan(0));
    expect(json, contains('<user#'));
    expect((lag['operations'] as Map).keys, contains('chat_list.build'));
    expect((lag['operations'] as Map).keys, contains('room.open'));
    expect((lag['operations'] as Map).keys, contains('picker.open'));
    expect(json, contains('/rooms/:roomid'));
    expect(
      (lag['recording_overhead'] as Map)['percent_of_recording'] as num,
      lessThan(5),
    );
    // ignore: avoid_print
    print('REPORT_SAMPLE_JSON_START\n$json\nREPORT_SAMPLE_JSON_END');
    // ignore: avoid_print
    print('REPORT_SAMPLE_MD_START\n$md\nREPORT_SAMPLE_MD_END');
    // ignore: avoid_print
    print('REPORT_URL ${url.toString().length} chars\n$url');

    ProblemReportSession.instance.clear();
    await tester.tester.pump();
  });
}
