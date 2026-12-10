// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/pages/chat/events/transcript_section.dart';
import 'package:fluffychat/utils/transcription/transcription_provider.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/theme_builder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../data/environment_constants.dart';
import '../utils/fluffy_chat_tester.dart';

const seedDir = String.fromEnvironment(
  'SEED_DIR',
  defaultValue: '/tmp/hairy-transcription-seed',
);
const shotsDir = String.fromEnvironment(
  'SHOTS_DIR',
  defaultValue: '/tmp/hairy-transcription-shots',
);

void _log(String m) => debugPrint('[TRANSCRIBE] $m');

const _numbers = {
  'ten': '10',
  'dix': '10',
  'two': '2',
  'five': '5',
  'six': '6',
  'eight': '8',
  'eighteen': '18',
  'dixhuit': '18',
};

List<String> _words(String s) {
  final cleaned = s
      .toLowerCase()
      .replaceAll(RegExp(r"[’']"), ' ')
      .replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ')
      .replaceAll('-', ' ');
  return cleaned
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .map((w) => _numbers[w] ?? w)
      .toList();
}

double wer(String reference, String hypothesis) {
  final r = _words(reference);
  final h = _words(hypothesis);
  final d = List.generate(r.length + 1, (_) => List.filled(h.length + 1, 0));
  for (var i = 0; i <= r.length; i++) {
    d[i][0] = i;
  }
  for (var j = 0; j <= h.length; j++) {
    d[0][j] = j;
  }
  for (var i = 1; i <= r.length; i++) {
    for (var j = 1; j <= h.length; j++) {
      final cost = r[i - 1] == h[j - 1] ? 0 : 1;
      d[i][j] = [
        d[i - 1][j] + 1,
        d[i][j - 1] + 1,
        d[i - 1][j - 1] + cost,
      ].reduce((a, b) => a < b ? a : b);
    }
  }
  return d[r.length][h.length] / r.length;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Local transcription of voice messages', (tester) async {
    await tester.startFluffyChatTest();
    await _flow(tester);
  }, timeout: const Timeout(Duration(minutes: 25)));
}

Future<void> _flow(WidgetTester tester) async {
  final roomId = RoomId(File('$seedDir/room_id').readAsStringSync().trim());

  Future<void> until(
    String what,
    bool Function() test, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final end = DateTime.now().add(timeout);
    while (!test()) {
      if (DateTime.now().isAfter(end)) throw Exception('Timed out: $what');
      await tester.pump(const Duration(milliseconds: 250));
      final e = tester.takeException();
      if (e != null) throw e;
    }
  }

  Future<void> shot(String name) async {
    await tester.pump(const Duration(milliseconds: 800));
    await Directory(shotsDir).create(recursive: true);
    await Process.run('import', ['-window', 'root', '$shotsDir/$name.png']);
  }

  await until('app start', () => find.byType(Scaffold).evaluate().isNotEmpty);
  final client = Matrix.of(tester.element(find.byType(Scaffold).first)).client;
  if (!client.isLogged()) {
    await client.checkHomeserver(Uri.parse('http://$homeserver'));
    await client.login(
      LoginType.mLoginPassword,
      identifier: AuthenticationUserIdentifier(user: user1Name),
      password: user1Pw,
      initialDeviceDisplayName: 'transcription test',
    );
  }
  await until('first sync', () => client.prevBatch != null);
  await until('room synced', () => client.getRoomById(roomId) != null);
  final room = client.getRoomById(roomId)!;
  if (room.membership != Membership.join) await room.join();
  await until('room joined', () => room.membership == Membership.join);

  FluffyChatApp.router.go('/rooms/$roomId');
  await until(
    'voice messages visible',
    () => find.byKey(const Key('transcribe_button')).evaluate().length >= 3,
  );
  final timeline = await room.getTimeline();
  Event byBody(String name) =>
      timeline.events.firstWhere((e) => e.body == '$name.ogg');

  final theme = ThemeController.of(tester.element(find.byType(Scaffold).first));
  await theme.setThemeMode(ThemeMode.light);
  await AppSettings.transcriptionLanguage.setItem('auto');
  await AppSettings.transcriptionModel.setItem(
    const String.fromEnvironment('MODEL', defaultValue: 'fast'),
  );
  await shot('1_bubbles_light');

  Future<void> tapTranscribe(Event e) async {
    final section = find.byKey(const Key('transcribe_button'));
    final owner = find.ancestor(
      of: section,
      matching: find.byWidgetPredicate(
        (w) =>
            w.runtimeType.toString() == 'TranscriptSection' &&
            (w as dynamic).event.eventId == e.eventId,
      ),
    );
    final button = find.descendant(
      of: find.byWidgetPredicate(
        (w) =>
            w.runtimeType.toString() == 'TranscriptSection' &&
            (w as dynamic).event.eventId == e.eventId,
      ),
      matching: find.byKey(const Key('transcribe_button')),
    );
    expect(owner, findsWidgets);
    await tester.ensureVisible(button.first);
    tester.widget<InkWell>(button.first).onTap!();
    await tester.pump(const Duration(milliseconds: 300));
  }

  String transcriptOf(Event e) =>
      TranscriptionProvider.current!
          .transcriptFor(TranscriptionProvider.keyFor(e))
          ?.text ??
      '\u0000';

  _log('1. first transcription triggers the model download');
  final first = byBody('en_short');
  final sw = Stopwatch()..start();
  await tapTranscribe(first);
  await tester.pump(const Duration(seconds: 3));
  await until(
    'download dialog',
    () => find
        .byKey(const Key('ok_cancel_alert_dialog_ok_button'))
        .evaluate()
        .isNotEmpty,
  );
  await shot('2_download_dialog_light');
  await tester.tap(find.byKey(const Key('ok_cancel_alert_dialog_ok_button')));
  await until(
    'download progress shown',
    () => find.byKey(const Key('transcribe_cancel')).evaluate().isNotEmpty,
    timeout: const Duration(seconds: 20),
  );
  await shot('3_downloading_light');
  await until(
    'first transcript',
    () => transcriptOf(first) != '\u0000',
    timeout: const Duration(minutes: 8),
  );
  _log('model download + first transcript took ${sw.elapsed}');
  _log('en_short => ${transcriptOf(first)}');

  _log('2. queue the rest');
  final names = ['fr_short', 'en_med', 'fr_med', 'mixed', 'noise', 'silence'];
  for (final n in names) {
    unawaited(
      startTranscription(
        tester.element(find.byType(Scaffold).first),
        byBody(n),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
  }
  await shot('4_queue_light');
  await until(
    'all transcripts',
    () => names.every((n) => transcriptOf(byBody(n)) != '\u0000'),
    timeout: const Duration(minutes: 10),
  );
  for (final n in ['en_short', ...names]) {
    final expectedFile = File('$seedDir/$n.txt');
    final text = transcriptOf(byBody(n));
    final lang = TranscriptionProvider.current!
        .transcriptFor(TranscriptionProvider.keyFor(byBody(n)))!
        .language;
    if (expectedFile.existsSync()) {
      final w = wer(expectedFile.readAsStringSync(), text);
      _log('$n [$lang] WER=${(w * 100).toStringAsFixed(1)}% => $text');
    } else {
      _log('$n [$lang] => "$text"');
    }
  }

  await tester.pump(const Duration(seconds: 1));
  await shot('5_transcripts_light');
  await theme.setThemeMode(ThemeMode.dark);
  await shot('6_transcripts_dark');

  _log('3. collapse / expand');
  final toggle = find.byKey(const Key('transcript_toggle')).first;
  await tester.tap(toggle);
  await tester.pump(const Duration(milliseconds: 300));
  await shot('7_collapsed_dark');
  await tester.tap(toggle);
  await tester.pump(const Duration(milliseconds: 300));

  _log('4. transcripts survive leaving and re-opening the chat');
  FluffyChatApp.router.go('/rooms');
  await tester.pump(const Duration(seconds: 1));
  FluffyChatApp.router.go('/rooms/$roomId');
  await until(
    'transcripts after reopen',
    () => find.byKey(const Key('transcript_text')).evaluate().length >= 3,
  );
  await theme.setThemeMode(ThemeMode.light);

  _log('5. settings page');
  FluffyChatApp.router.go('/rooms/settings/transcription');
  await until(
    'settings page',
    () => find.byKey(const Key('model_fast')).evaluate().isNotEmpty,
  );
  await shot('8_settings_light');
  await theme.setThemeMode(ThemeMode.dark);
  await shot('9_settings_dark');
  await theme.setThemeMode(ThemeMode.light);

  _log('6. transcribe again and cancel');
  FluffyChatApp.router.go('/rooms/$roomId');
  await until(
    'chat again',
    () => find.byKey(const Key('transcript_text')).evaluate().isNotEmpty,
  );
  final service = TranscriptionProvider.current!;
  final target = byBody('en_med');
  await service.delete(TranscriptionProvider.keyFor(target));
  await tester.pump(const Duration(milliseconds: 500));
  unawaited(
    startTranscription(tester.element(find.byType(Scaffold).first), target),
  );
  await until(
    'running again',
    () => service.stateFor(TranscriptionProvider.keyFor(target)) != null,
  );
  service.cancel(TranscriptionProvider.keyFor(target));
  await tester.pump(const Duration(seconds: 2));
  expect(service.stateFor(TranscriptionProvider.keyFor(target)), isNull);
  expect(transcriptOf(target), '\u0000');
  _log('cancel ok');

  expect(OkCancelResult.values, isNotEmpty);
}
