// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:fluffychat/pages/chat/events/audio_player.dart';
import 'package:fluffychat/utils/voice/voice_player_controller.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/play_pause_icon.dart';
import 'package:fluffychat/widgets/theme_builder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/src/player/native/player/real.dart' as mpv;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../data/environment_constants.dart';
import '../utils/fluffy_chat_tester.dart';

const roomIdFile = String.fromEnvironment(
  'SEED_ROOM_FILE',
  defaultValue: '/tmp/hairy-voice-seed/room_id',
);
const shotsDir = String.fromEnvironment(
  'SHOTS_DIR',
  defaultValue: '/tmp/hairy-voice-shots',
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Voice playback like WhatsApp', (widgetTester) async {
    mpv.NativePlayer.test = true;
    await widgetTester.startFluffyChatTest();
    await _flow(widgetTester);
  });
}

void _log(String m) => debugPrint('[VOICE] $m');

Future<void> _flow(WidgetTester tester) async {
  final voice = VoicePlayerController.instance;
  final roomId = RoomId(File(roomIdFile).readAsStringSync().trim());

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
      initialDeviceDisplayName: 'voice test',
    );
  }
  await until('first sync', () => client.prevBatch != null);
  await until('room synced', () => client.getRoomById(roomId) != null);
  final room = client.getRoomById(roomId)!;
  if (room.membership != Membership.join) await room.join();
  await until('room joined', () => room.membership == Membership.join);

  Future<void> openRoom() async {
    final path = '/rooms/$roomId';
    FluffyChatApp.router.go(path);
    await until(
      'chat open',
      () => find.byType(AudioPlayerWidget).evaluate().length >= 4,
    );
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> leaveRoom() async {
    FluffyChatApp.router.go('/rooms');
    await tester.pump(const Duration(seconds: 1));
  }

  await openRoom();

  final timeline = await room.getTimeline();
  Event byBody(String body) =>
      timeline.events.firstWhere((e) => e.body == body);
  final v1 = byBody('voice1.ogg');
  final v2 = byBody('voice2.ogg');
  final v3 = byBody('voice3.ogg');
  final v4 = byBody('voice4.ogg');

  Finder bubble(Event e) => find.byWidgetPredicate(
    (w) => w is AudioPlayerWidget && w.event.eventId == e.eventId,
  );
  Finder playButton(Event e) =>
      find.descendant(of: bubble(e), matching: find.byType(PlayPauseIcon));
  Finder waveform(Event e) => find.descendant(
    of: bubble(e),
    matching: find.byKey(const ValueKey('voice-waveform')),
  );
  Finder speedButton(Event e) => find.descendant(
    of: bubble(e),
    matching: find.byKey(const ValueKey('voice-speed-button')),
  );
  Future<void> tapFinder(Finder f) async {
    await tester.tap(f.first, warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 300));
  }

  final theme = ThemeController.of(tester.element(find.byType(Scaffold).first));
  await theme.setThemeMode(ThemeMode.light);

  _log(
    'unplayed dots: ${find.byKey(const ValueKey('voice-unplayed-dot')).evaluate().length}',
  );
  expect(find.byKey(const ValueKey('voice-unplayed-dot')), findsNWidgets(4));
  await shot('bubbles_unplayed_light');
  await theme.setThemeMode(ThemeMode.dark);
  await tester.pump(const Duration(seconds: 2));
  _log(
    'brightness=${Theme.of(tester.element(find.byType(Scaffold).first)).brightness} mode=${theme.themeMode}',
  );
  await shot('bubbles_unplayed_dark');
  await theme.setThemeMode(ThemeMode.light);

  _log('1. auto-advance 1 -> 2 -> 3, stop at the text message');
  expect(voice.speed.value, 1.0);
  await tapFinder(playButton(v1));
  await until('v1 current', () => voice.currentEventId == v1.eventId);
  await until('v1 playing', () => voice.playing.value);
  await tapFinder(speedButton(v1));
  expect(voice.speed.value, 1.5);
  await shot('speed_1_5_light');
  await tapFinder(speedButton(v1));
  expect(voice.speed.value, 2.0);
  await shot('speed_2_light');
  await until('advance to v2', () => voice.currentEventId == v2.eventId);
  await until('advance to v3', () => voice.currentEventId == v3.eventId);
  await until('stop at text', () => voice.track.value == null);
  expect(voice.isPlayed(v1) && voice.isPlayed(v2) && voice.isPlayed(v3), true);
  expect(voice.isPlayed(v4), false);
  expect(find.byKey(const ValueKey('voice-unplayed-dot')), findsOneWidget);
  expect(voice.speed.value, 2.0);

  _log('2. speed cycle wraps and is remembered');
  await voice.cycleSpeed();
  expect(voice.speed.value, 1.0);

  _log('3. scrub, pause, leave the chat, mini-player');
  await tapFinder(playButton(v4));
  await until(
    'v4 playing',
    () => voice.currentEventId == v4.eventId && voice.playing.value,
  );
  final box = tester.getRect(waveform(v4).first);
  await tester.tapAt(Offset(box.left + box.width * 0.5, box.center.dy));
  await tester.pump(const Duration(milliseconds: 300));
  final scrubbed = voice.position.value;
  _log('after scrub position=$scrubbed');
  expect(scrubbed.inMilliseconds, greaterThan(2400));
  await voice.pause();
  await until('paused', () => !voice.playing.value);
  final pausedAt = voice.position.value;

  await leaveRoom();
  _log(
    'route=${FluffyChatApp.router.routeInformationProvider.value.uri} bubbles=${find.byType(AudioPlayerWidget).evaluate().length} mounted=${voice.isBubbleMounted(v4.eventId)} track=${voice.currentEventId}',
  );
  await until(
    'mini-player shown',
    () => find.byKey(const ValueKey('voice-mini-player')).evaluate().isNotEmpty,
    timeout: const Duration(seconds: 5),
  );
  expect(find.byKey(const ValueKey('voice-mini-player')), findsOneWidget);
  expect(voice.currentEventId, v4.eventId);
  await shot('miniplayer_paused_light');
  await tapFinder(find.byKey(const ValueKey('voice-mini-play')));
  await until('mini resumes', () => voice.playing.value);
  _log('resumed pos=${voice.position.value} pausedAt=$pausedAt');
  await shot('miniplayer_playing_light');
  await theme.setThemeMode(ThemeMode.dark);
  await shot('miniplayer_playing_dark');
  await theme.setThemeMode(ThemeMode.light);
  await tapFinder(find.byKey(const ValueKey('voice-mini-play')));
  await until('mini pauses', () => !voice.playing.value);
  _log('paused again pos=${voice.position.value}');
  expect(
    voice.position.value.inMilliseconds,
    greaterThanOrEqualTo(pausedAt.inMilliseconds),
  );

  _log('4. tapping the mini-player jumps to the message');
  await tapFinder(find.byKey(const ValueKey('voice-mini-player')));
  await until('back in chat', () => bubble(v4).evaluate().isNotEmpty);
  expect(
    FluffyChatApp.router.routeInformationProvider.value.uri.path,
    '/rooms/$roomId',
  );
  expect(find.byKey(const ValueKey('voice-mini-player')), findsNothing);

  _log('5. close remembers the position, replay resumes there');
  await leaveRoom();
  await until(
    'mini-player shown',
    () => find.byKey(const ValueKey('voice-mini-player')).evaluate().isNotEmpty,
    timeout: const Duration(seconds: 5),
  );
  final beforeClose = voice.position.value;
  await tapFinder(find.byKey(const ValueKey('voice-mini-close')));
  await until('closed', () => voice.track.value == null);
  expect(find.byKey(const ValueKey('voice-mini-player')), findsNothing);
  expect(voice.savedPosition(v4).inMilliseconds, greaterThan(1500));
  await openRoom();
  await tapFinder(playButton(v4));
  await until(
    'v4 again',
    () => voice.currentEventId == v4.eventId && voice.playing.value,
  );
  expect(
    voice.position.value.inMilliseconds,
    greaterThanOrEqualTo(beforeClose.inMilliseconds - 500),
  );
  await voice.pause();
  await voice.close();
  _log('done');
}
