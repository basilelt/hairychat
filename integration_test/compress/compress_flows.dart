// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cross_file/cross_file.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/pages/chat/send_file_dialog.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../stickers/harness.dart';
import '../utils/fluffy_chat_tester.dart';

const assetsDir = String.fromEnvironment('ASSETS_DIR');
const outDir = String.fromEnvironment('OUT_DIR');
const themeName = String.fromEnvironment('THEME', defaultValue: 'light');
const shotsOnly = bool.fromEnvironment('SHOTS_ONLY');

Future<void> compressFlow(WidgetTester widgetTester) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString('theme_mode', themeName);
  final tester = await widgetTester.startFluffyChatTest();
  await tester.runCompressFlow();
}

extension on FluffyChatTester {
  Future<void> openSendDialog(Room room, List<String> paths) async {
    final context = tester.element(find.byType(Scaffold).first);
    unawaited(
      showDialog(
        context: context,
        builder: (_) => SendFileDialog(
          room: room,
          files: paths.map(XFile.new).toList(),
          outerContext: context,
          threadLastEventId: null,
          threadRootEventId: null,
        ),
      ),
    );
    await waitForCondition(
      'send dialog',
      () => find.byType(SendFileDialog).evaluate().isNotEmpty,
    );
  }

  Future<Event> waitForSent(
    Room room,
    String prefix,
    String msgtype,
    DateTime since,
  ) async {
    final timeline = await room.getTimeline();
    Event? found;
    await waitForCondition('sent $prefix', () {
      found = timeline.events
          .where(
            (e) =>
                e.type == EventTypes.Message &&
                e.status.isSynced &&
                e.originServerTs.isAfter(since) &&
                e.content['msgtype'] == msgtype &&
                '${e.content['filename'] ?? e.content['body']}'.startsWith(
                  prefix,
                ),
          )
          .firstOrNull;
      return found != null;
    }, timeout: const Duration(minutes: 10));
    return found!;
  }

  Future<Map<String, dynamic>> ffprobe(String path) async {
    final r = await Process.run('ffprobe', [
      '-v',
      'error',
      '-count_frames',
      '-show_entries',
      'stream=codec_name,codec_type,width,height,nb_read_frames',
      '-show_entries',
      'format=duration,format_name',
      '-of',
      'json',
      path,
    ]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    return jsonDecode(r.stdout as String) as Map<String, dynamic>;
  }

  Future<Event> sendAndCollect(
    Room room, {
    required String asset,
    required String prefix,
    required String msgtype,
    required int targetMb,
    bool settingOn = true,
    bool tickCheckbox = false,
  }) async {
    await AppSettings.fitDiscordLimit.setItem(settingOn);
    await AppSettings.fitTargetMb.setItem(targetMb.toDouble());
    await openSendDialog(room, ['$assetsDir/$asset']);
    await waitForCondition(
      'fit row',
      () =>
          find.byKey(const ValueKey('send_fit_checkbox')).evaluate().isNotEmpty,
    );
    if (tickCheckbox) {
      await tap(find.byKey(const ValueKey('send_fit_checkbox')));
    }
    await shot('send_dialog_${prefix}_$themeName');
    final started = DateTime.now().subtract(const Duration(seconds: 2));
    await tap(find.byKey(const ValueKey('send_file_send_button')));
    final event = await waitForSent(room, prefix, msgtype, started);
    final seconds = DateTime.now().difference(started).inSeconds;
    final file = await event.downloadAndDecryptAttachment();
    final saved =
        '$outDir/${prefix}_${targetMb}mb_${event.content['filename']}';
    await File(saved).writeAsBytes(file.bytes);
    final original = await File('$assetsDir/$asset').length();
    final info = event.content['info'] as Map<String, dynamic>;
    debugPrint(
      'RESULT $asset ${original ~/ 1000} kB -> ${file.bytes.length ~/ 1000} kB '
      'target ${targetMb * 1000} kB in ${seconds}s mime=${info['mimetype']} '
      'size=${info['size']} w=${info['w']} h=${info['h']} dur=${info['duration']}',
    );
    expect(info['size'], file.bytes.length);
    expect(info['mimetype'], file.mimeType);
    return event;
  }

  Future<void> runCompressFlow() async {
    final roomId = await loginAndOpenGroup();
    final room = client.getRoomById(RoomId(roomId))!;
    await Directory(outDir).create(recursive: true);

    await AppSettings.fitDiscordLimit.setItem(false);
    FluffyChatApp.router.go('/rooms/settings/chat');
    final toggle = find.byKey(const ValueKey('settings_fit_discord_limit'));
    await waitForCondition('settings page', () => toggle.evaluate().isNotEmpty);
    await tester.ensureVisible(toggle);
    await tester.pump(const Duration(milliseconds: 500));
    await shot('settings_off_$themeName');
    await tap(toggle);
    expect(AppSettings.fitDiscordLimit.value, isTrue);
    final target = find.byKey(const ValueKey('settings_fit_target_size'));
    await waitForCondition('target tile', () => target.evaluate().isNotEmpty);
    await tester.ensureVisible(target);
    await tester.pump(const Duration(milliseconds: 500));
    await shot('settings_on_$themeName');
    await tap(target);
    await shot('settings_target_dialog_$themeName');
    await tester.enterText(find.byType(TextField).last, '10');
    await tester.pump(const Duration(milliseconds: 300));
    await tap(find.text('Ok'));
    expect(AppSettings.fitTargetMb.value, 10.0);

    final path = '/rooms/$roomId';
    await waitForCondition('back to chat', () {
      final current =
          FluffyChatApp.router.routeInformationProvider.value.uri.path;
      if (current != path) FluffyChatApp.router.go(path);
      return current == path && find.byTooltip('Emojis').evaluate().isNotEmpty;
    });
    await tester.pump(const Duration(seconds: 1));

    if (shotsOnly) {
      await AppSettings.fitTargetMb.setItem(10);
      await openSendDialog(room, ['$assetsDir/big_1080p_60s.mp4']);
      await waitForCondition(
        'fit row',
        () => find
            .byKey(const ValueKey('send_fit_checkbox'))
            .evaluate()
            .isNotEmpty,
      );
      await shot('send_dialog_video_$themeName');
      return;
    }

    final video = await sendAndCollect(
      room,
      asset: 'big_1080p_60s.mp4',
      prefix: 'big_1080p_60s',
      msgtype: MessageTypes.Video,
      targetMb: 10,
    );
    final vInfo = video.content['info'] as Map<String, dynamic>;
    final vProbe = await ffprobe(
      '$outDir/big_1080p_60s_10mb_${video.content['filename']}',
    );
    final vStreams = (vProbe['streams'] as List).cast<Map<String, dynamic>>();
    final v = vStreams.firstWhere((s) => s['codec_type'] == 'video');
    expect(v['codec_name'], 'h264');
    expect(vStreams.any((s) => s['codec_name'] == 'aac'), isTrue);
    expect(v['width'], vInfo['w']);
    expect(v['height'], vInfo['h']);
    expect(
      double.parse(vProbe['format']['duration'] as String) * 1000,
      closeTo((vInfo['duration'] as num).toDouble(), 300),
    );
    expect(vInfo['size'] as int, lessThanOrEqualTo(10 * 1000 * 1000));
    expect(vInfo['mimetype'], 'video/mp4');

    final png = await sendAndCollect(
      room,
      asset: 'big_15mb.png',
      prefix: 'big_15mb',
      msgtype: MessageTypes.Image,
      targetMb: 10,
    );
    final pInfo = png.content['info'] as Map<String, dynamic>;
    expect(pInfo['size'] as int, lessThanOrEqualTo(10 * 1000 * 1000));
    final pProbe = await ffprobe(
      '$outDir/big_15mb_10mb_${png.content['filename']}',
    );
    expect((pProbe['streams'] as List).first['width'], pInfo['w']);

    final gif = await sendAndCollect(
      room,
      asset: 'anim_gif.gif',
      prefix: 'anim_gif',
      msgtype: MessageTypes.Image,
      targetMb: 10,
      settingOn: false,
      tickCheckbox: true,
    );
    final gInfo = gif.content['info'] as Map<String, dynamic>;
    expect(gInfo['size'] as int, lessThanOrEqualTo(10 * 1000 * 1000));
    expect(gInfo['mimetype'], 'image/gif');
    final gProbe = await ffprobe(
      '$outDir/anim_gif_10mb_${gif.content['filename']}',
    );
    expect(
      int.parse((gProbe['streams'] as List).first['nb_read_frames'] as String),
      greaterThan(1),
    );

    final video20 = await sendAndCollect(
      room,
      asset: 'big_1080p_60s.mp4',
      prefix: 'big_1080p_60s',
      msgtype: MessageTypes.Video,
      targetMb: 20,
    );
    expect(
      (video20.content['info'] as Map)['size'] as int,
      lessThanOrEqualTo(20 * 1000 * 1000),
    );
  }
}
