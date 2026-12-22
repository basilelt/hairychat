// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';

import 'package:fluffychat/utils/voice/voice_earpiece.dart';
import 'package:fluffychat/utils/voice/voice_player_controller.dart';
import 'package:fluffychat/utils/voice/voice_prefs.dart';
import 'package:fluffychat/utils/voice/voice_queue.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

VoiceQueueItem v(String id, {bool own = false}) =>
    VoiceQueueItem(id, VoiceQueueKind.voice, isOwn: own);
VoiceQueueItem t(String id) => VoiceQueueItem(id, VoiceQueueKind.other);
VoiceQueueItem i(String id) => VoiceQueueItem(id, VoiceQueueKind.ignored);

void main() {
  group('nextVoiceId', () {
    test('plays the following unplayed voice message', () {
      final queue = [v('a'), v('b'), v('c')];
      expect(nextVoiceId(queue, 'a', isPlayed: (_) => false), 'b');
      expect(nextVoiceId(queue, 'b', isPlayed: (_) => false), 'c');
    });

    test('stops at the end of the chat', () {
      expect(nextVoiceId([v('a')], 'a', isPlayed: (_) => false), isNull);
    });

    test('stops at a non-audio message', () {
      final queue = [v('a'), t('x'), v('b')];
      expect(nextVoiceId(queue, 'a', isPlayed: (_) => false), isNull);
    });

    test('skips ignored events such as reactions and state', () {
      final queue = [v('a'), i('r'), v('b')];
      expect(nextVoiceId(queue, 'a', isPlayed: (_) => false), 'b');
    });

    test('stops at an already played or own voice message', () {
      final queue = [v('a'), v('b'), v('c', own: true)];
      expect(nextVoiceId(queue, 'a', isPlayed: (id) => id == 'b'), isNull);
      expect(nextVoiceId(queue, 'b', isPlayed: (_) => false), isNull);
    });

    test('manual skip ignores played state', () {
      final queue = [v('a'), v('b', own: true)];
      expect(
        nextVoiceId(queue, 'a', isPlayed: (_) => true, requireUnplayed: false),
        'b',
      );
    });

    test('unknown current id yields nothing', () {
      expect(nextVoiceId([v('a')], 'zzz', isPlayed: (_) => false), isNull);
    });
  });

  group('VoicePrefs', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('speed cycles 1 -> 1.5 -> 2 -> 1', () {
      expect(VoicePrefs.nextSpeed(1.0), 1.5);
      expect(VoicePrefs.nextSpeed(1.5), 2.0);
      expect(VoicePrefs.nextSpeed(2.0), 1.0);
      expect(VoicePrefs.nextSpeed(0.7), 1.0);
    });

    test('speed is remembered across instances', () async {
      final store = await SharedPreferences.getInstance();
      expect(VoicePrefs(store).speed, 1.0);
      await VoicePrefs(store).setSpeed(2.0);
      expect(VoicePrefs(store).speed, 2.0);
    });

    test('ignores an unsupported stored speed', () async {
      SharedPreferences.setMockInitialValues({'voice_playback_speed': 3.0});
      final store = await SharedPreferences.getInstance();
      expect(VoicePrefs(store).speed, 1.0);
    });

    test('resume position is stored per account and message', () async {
      final store = await SharedPreferences.getInstance();
      final prefs = VoicePrefs(store);
      await prefs.setResumePosition('@a:x', 'e1', const Duration(seconds: 7));
      await prefs.setResumePosition('@b:x', 'e1', const Duration(seconds: 2));
      final again = VoicePrefs(store);
      expect(again.resumePosition('@a:x', 'e1'), const Duration(seconds: 7));
      expect(again.resumePosition('@b:x', 'e1'), const Duration(seconds: 2));
      expect(again.resumePosition('@a:x', 'e2'), Duration.zero);
    });

    test('clearing or tiny positions drop the resume entry', () async {
      final prefs = VoicePrefs(await SharedPreferences.getInstance());
      await prefs.setResumePosition('@a:x', 'e1', const Duration(seconds: 7));
      await prefs.setResumePosition('@a:x', 'e1', null);
      expect(prefs.resumePosition('@a:x', 'e1'), Duration.zero);
      await prefs.setResumePosition(
        '@a:x',
        'e1',
        const Duration(milliseconds: 100),
      );
      expect(prefs.resumePosition('@a:x', 'e1'), Duration.zero);
    });

    test('resume entries are capped', () async {
      final prefs = VoicePrefs(await SharedPreferences.getInstance());
      for (var n = 0; n < VoicePrefs.maxResume + 20; n++) {
        await prefs.setResumePosition(
          '@a:x',
          'e$n',
          const Duration(seconds: 3),
        );
      }
      expect(prefs.resumePosition('@a:x', 'e0'), Duration.zero);
      expect(
        prefs.resumePosition('@a:x', 'e${VoicePrefs.maxResume + 19}'),
        const Duration(seconds: 3),
      );
    });

    test('played state is local, per account and persisted', () async {
      final store = await SharedPreferences.getInstance();
      final prefs = VoicePrefs(store);
      expect(prefs.isPlayed('@a:x', 'e1'), isFalse);
      await prefs.markPlayed('@a:x', 'e1');
      expect(prefs.isPlayed('@a:x', 'e1'), isTrue);
      expect(prefs.isPlayed('@b:x', 'e1'), isFalse);
      expect(VoicePrefs(store).isPlayed('@a:x', 'e1'), isTrue);
    });

    test('played set is capped, oldest dropped', () async {
      final prefs = VoicePrefs(await SharedPreferences.getInstance());
      for (var n = 0; n < VoicePrefs.maxPlayed + 5; n++) {
        await prefs.markPlayed('@a:x', 'e$n');
      }
      expect(prefs.isPlayed('@a:x', 'e0'), isFalse);
      expect(prefs.isPlayed('@a:x', 'e${VoicePrefs.maxPlayed + 4}'), isTrue);
    });
  });

  group('VoiceEarpieceController', () {
    late StreamController<bool> sensor;
    late List<String> log;
    var external = false;
    late VoiceEarpieceController ctrl;

    setUp(() {
      sensor = StreamController<bool>();
      log = [];
      external = false;
      ctrl = VoiceEarpieceController(
        proximity: () => sensor.stream,
        route: (e) async => log.add('route:$e'),
        screenOff: (o) async => log.add('screen:$o'),
        outputIsExternal: () async => external,
      );
    });

    test('near switches to earpiece and turns the screen off', () async {
      ctrl.start();
      sensor.add(true);
      await pumpEventQueue();
      expect(log, ['route:true', 'screen:true']);
      sensor.add(false);
      await pumpEventQueue();
      expect(log.skip(2), ['route:false', 'screen:false']);
    });

    test('headphones keep audio where it is', () async {
      external = true;
      ctrl.start();
      sensor.add(true);
      await pumpEventQueue();
      expect(log, isEmpty);
      expect(ctrl.isNear, isFalse);
    });

    test('stop restores speaker output when held to the ear', () async {
      ctrl.start();
      sensor.add(true);
      await pumpEventQueue();
      await ctrl.stop();
      expect(log.skip(2), ['screen:false', 'route:false']);
      expect(ctrl.active, isFalse);
    });

    test('repeated identical readings are ignored', () async {
      ctrl.start();
      sensor.add(false);
      sensor.add(true);
      sensor.add(true);
      await pumpEventQueue();
      expect(log, ['route:true', 'screen:true']);
    });
  });

  group('audioExtensionFromHeader', () {
    List<int> h(String ascii, {int at = 0}) =>
        List.filled(at, 0) + ascii.codeUnits + List.filled(8, 0);

    test('detects the real container, whatever the mimetype says', () {
      expect(audioExtensionFromHeader(h('OggS')), 'ogg');
      expect(audioExtensionFromHeader(h('ftypM4A ', at: 4)), 'm4a');
      expect(audioExtensionFromHeader(h('caff')), 'caf');
      expect(audioExtensionFromHeader(h('RIFF0000WAVE')), 'wav');
      expect(audioExtensionFromHeader(h('ID3')), 'mp3');
      expect(audioExtensionFromHeader([0xFF, 0xF1, 0, 0]), 'aac');
      expect(audioExtensionFromHeader([0xFF, 0xFB, 0, 0]), 'mp3');
      expect(audioExtensionFromHeader([0x1A, 0x45, 0xDF, 0xA3]), 'webm');
    });

    test('returns null for unknown or short headers', () {
      expect(audioExtensionFromHeader([]), isNull);
      expect(audioExtensionFromHeader(h('nope')), isNull);
    });
  });

  test('pcm16Wav writes a 16 kHz mono PCM WAV', () {
    final wav = pcm16Wav(Float32List.fromList([0, 1, -1, 2]));
    final b = ByteData.sublistView(wav);
    expect(wav.length, 44 + 8);
    expect(audioExtensionFromHeader(wav), 'wav');
    expect(b.getUint32(24, Endian.little), 16000);
    expect(b.getUint32(40, Endian.little), 8);
    expect(
      [for (var i = 0; i < 4; i++) b.getInt16(44 + i * 2, Endian.little)],
      [0, 32767, -32767, 32767],
    );
  });
}
