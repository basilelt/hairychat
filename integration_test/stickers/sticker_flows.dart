// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fluffychat/pages/chat/sticker_picker_dialog.dart';
import 'package:fluffychat/pages/sticker_manager/sticker_manager.dart';
import 'package:fluffychat/utils/hairy_stickers/sticker_catalog.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:fluffychat/widgets/theme_builder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../data/environment_constants.dart';
import '../flows/auth_flows.dart';
import '../flows/chat_flows.dart';
import '../utils/fluffy_chat_tester.dart';

const shotsDir = String.fromEnvironment(
  'SHOTS_DIR',
  defaultValue: '/tmp/hairy-shots',
);
const roomIdFile = String.fromEnvironment(
  'SEED_ROOM_FILE',
  defaultValue: '/tmp/hairy-seed/room_id',
);

Future<void> stickerFlow(WidgetTester widgetTester) async {
  final tester = await widgetTester.startFluffyChatTest();
  await tester.runStickerFlow();
}

Future<void> screenshot(WidgetTester t, String name) async {
  await t.pumpAndSettle(const Duration(milliseconds: 300));
  await Directory(shotsDir).create(recursive: true);
  await Process.run('import', ['-window', 'root', '$shotsDir/$name.png']);
}

extension on FluffyChatTester {
  Client get client =>
      Matrix.of(tester.element(find.byType(Matrix).first)).client;

  Future<String> apiToken() async {
    final r = await http.post(
      Uri.parse('http://$homeserver/_matrix/client/v3/login'),
      body: jsonEncode({
        'type': 'm.login.password',
        'identifier': {'type': 'm.id.user', 'user': user1Name},
        'password': user1Pw,
      }),
    );
    return (jsonDecode(r.body) as Map)['access_token'] as String;
  }

  Future<void> putState(
    String token,
    String roomId,
    String type,
    String key,
    Map<String, Object?> content,
  ) async {
    final r = await http.put(
      Uri.parse(
        'http://$homeserver/_matrix/client/v3/rooms/${Uri.encodeComponent(roomId)}/state/$type/$key',
      ),
      headers: {'Authorization': 'Bearer $token'},
      body: jsonEncode(content),
    );
    expect(r.statusCode, 200, reason: r.body);
  }

  Future<void> waitForCondition(
    String what,
    bool Function() test, {
    Duration timeout = const Duration(seconds: 40),
  }) async {
    final end = DateTime.now().add(timeout);
    while (!test()) {
      if (DateTime.now().isAfter(end)) throw Exception('Timed out: $what');
      await tester.pump(const Duration(milliseconds: 250));
    }
  }

  Future<void> runStickerFlow() async {
    final stickerRoomId = File(roomIdFile).readAsStringSync().trim();
    await ensureLoggedIn();
    await ensureGroupChatCreated();

    final c = client;
    await waitForCondition('auto subscription', () {
      final rooms =
          c.accountData['m.image_pack.rooms']?.content['rooms'] as Map?;
      final legacy =
          c.accountData['im.ponies.emote_rooms']?.content['rooms'] as Map?;
      return (rooms?[stickerRoomId] as Map?)?.length == 4 &&
          (legacy?[stickerRoomId] as Map?)?.length == 4;
    });

    await tapOn(ChatFlows.groupChatName);
    final sw = Stopwatch()..start();
    await tapOn(find.byTooltip('Emojis'));
    await tapOn('Stickers');
    await waitFor(
      find.descendant(
        of: find.byType(StickerPickerDialog),
        matching: find.byType(MxcImage),
      ),
    );
    sw.stop();
    debugPrint(
      '[PERF] picker open to first tile: ${sw.elapsedMilliseconds} ms',
    );
    await tester.pump(const Duration(seconds: 3));
    await screenshot(tester, 'picker_light');

    final token = await apiToken();
    await putState(token, stickerRoomId, 'm.room.image_pack', 'newpack', {
      'pack': {'display_name': 'Fresh pack'},
      'images': {
        'fresh_one': {'url': 'mxc://localhost/fresh'},
      },
    });
    await putState(token, stickerRoomId, 'im.ponies.room_emotes', 'newpack', {
      'pack': {'display_name': 'Fresh pack'},
      'images': {
        'fresh_one': {'url': 'mxc://localhost/fresh'},
      },
    });
    await waitForCondition('new pack in picker', () {
      return find
          .byKey(ValueKey('sticker_tab_$stickerRoomId|newpack'))
          .evaluate()
          .isNotEmpty;
    });
    await waitForCondition('new pack auto-subscribed', () {
      final rooms =
          c.accountData['m.image_pack.rooms']?.content['rooms'] as Map?;
      return (rooms?[stickerRoomId] as Map?)?.containsKey('newpack') ?? false;
    });
    await putState(token, stickerRoomId, 'm.room.image_pack', 'newpack', {});
    await putState(
      token,
      stickerRoomId,
      'im.ponies.room_emotes',
      'newpack',
      {},
    );

    await enterText(find.byType(TextField).last, 'cats_005');
    await tester.pump(const Duration(seconds: 2));
    expect(find.byType(InkWell).evaluate().isNotEmpty, true);
    await screenshot(tester, 'picker_search_light');
    final room = c.getRoomById(RoomId(await _groupRoomId()))!;
    final before = room.lastEvent?.eventId;
    await tapOn(
      find.descendant(
        of: find.byType(StickerPickerDialog),
        matching: find.byType(InkWell),
      ),
      index: 0,
    );
    await waitForCondition(
      'sticker sent',
      () =>
          room.lastEvent?.type == EventTypes.Sticker &&
          room.lastEvent?.eventId != before,
    );

    await enterText(find.byType(TextField).last, 'cats_003');
    await tester.pump(const Duration(seconds: 1));
    await longPressOn(
      find.descendant(
        of: find.byType(StickerPickerDialog),
        matching: find.byType(InkWell),
      ),
      index: 0,
    );
    await screenshot(tester, 'preview_light');
    await tapOn('Rename shortcode');
    await enterText(find.byType(TextField).last, 'cats_renamed');
    await tapOn('OK');
    final stickerRoom = c.getRoomById(RoomId(stickerRoomId))!;
    await waitForCondition('renamed on server', () {
      final images =
          stickerRoom.getState('m.room.image_pack', 'cats')?.content['images']
              as Map?;
      final legacy =
          stickerRoom
                  .getState('im.ponies.room_emotes', 'cats')
                  ?.content['images']
              as Map?;
      return (images?.containsKey('cats_renamed') ?? false) &&
          (legacy?.containsKey('cats_renamed') ?? false) &&
          !(images?.containsKey('cats_003') ?? true);
    });

    final theme = ThemeController.of(tester.element(find.byType(Matrix).first));
    await theme.setThemeMode(ThemeMode.dark);
    await tester.pumpAndSettle();
    await enterText(find.byType(TextField).last, '');
    await screenshot(tester, 'picker_dark');

    FluffyChatApp.router.go('/rooms/$stickerRoomId/details/emotes');
    await waitFor(StickerManager);
    await tester.pump(const Duration(seconds: 3));
    await screenshot(tester, 'manager_dark');
    await theme.setThemeMode(ThemeMode.light);
    await tester.pumpAndSettle();
    await screenshot(tester, 'manager_light');

    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
    );
    hairyFilePickerOverride = (_, _) async => [
      (bytes: Uint8List.fromList(png), name: 'added_from_file.png'),
    ];
    await tapOn(const ValueKey('sticker_add_files'));
    await waitForCondition('file added', () {
      final images =
          stickerRoom.getState('m.room.image_pack', 'cats')?.content['images']
              as Map?;
      return images?.containsKey('added_from_file') ?? false;
    });
    await screenshot(tester, 'manager_after_add');

    final cats = packContent(stickerRoom, 'cats')!;
    expect((cats['images'] as Map).length, 150 + 1);
  }

  Future<String> _groupRoomId() async {
    final r = client.rooms.firstWhere(
      (r) => r.getLocalizedDisplayname() == ChatFlows.groupChatName,
    );
    return r.id;
  }
}
