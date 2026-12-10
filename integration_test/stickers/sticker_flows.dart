// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/sticker_picker_dialog.dart';
import 'package:fluffychat/pages/sticker_manager/sticker_manager.dart';
import 'package:fluffychat/utils/hairy_stickers/sticker_catalog.dart';
import 'package:fluffychat/utils/hairy_stickers/sticker_service.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:fluffychat/widgets/theme_builder.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../data/environment_constants.dart';
import '../utils/fluffy_chat_tester.dart';
import 'harness.dart';

const roomIdFile = String.fromEnvironment(
  'SEED_ROOM_FILE',
  defaultValue: '/tmp/hairy-seed/room_id',
);

Future<void> stickerFlow(WidgetTester widgetTester) async {
  final tester = await widgetTester.startFluffyChatTest();
  await tester.runStickerFlow();
}

extension on FluffyChatTester {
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

  Finder get pickerSearch => find.descendant(
    of: find.byType(StickerPickerDialog),
    matching: find.byType(TextField),
  );

  Finder get stickersTab =>
      find.descendant(of: find.byType(TabBar), matching: find.text('Stickers'));

  Finder get pickerTiles => find.byWidgetPredicate((w) {
    final k = w.key;
    return k is ValueKey<String> && k.value.startsWith('sticker_mxc://');
  });

  Future<void> runStickerFlow() async {
    final stickerRoomId = File(roomIdFile).readAsStringSync().trim();
    final groupId = await loginAndOpenGroup();
    final c = client;

    await waitForCondition('auto subscription', () {
      final rooms =
          c.accountData['m.image_pack.rooms']?.content['rooms'] as Map?;
      final legacy =
          c.accountData['im.ponies.emote_rooms']?.content['rooms'] as Map?;
      return (rooms?[stickerRoomId] as Map?)?.length == 4 &&
          (legacy?[stickerRoomId] as Map?)?.length == 4;
    });
    debugPrint('[FLOW] auto subscription ok');

    final open = find.byType(ChatPageWithRoom);
    debugPrint(
      '[FLOW] route=${FluffyChatApp.router.routeInformationProvider.value.uri} '
      'group=$groupId open=${open.evaluate().map((e) => (e.widget as ChatPageWithRoom).room.id).toList()}',
    );
    final sw = Stopwatch()..start();
    await tap(find.byTooltip('Emojis'));
    await shot('debug_after_emoji');
    await tap(
      find.descendant(of: find.byType(TabBar), matching: find.text('Stickers')),
    );
    await tester.pump(const Duration(seconds: 2));
    debugPrint(
      '[FLOW] dialogs=${find.byType(StickerPickerDialog).evaluate().length} '
      'catalog=${HairyStickerService.of(c).catalog.packs.length} '
      'mxc=${find.byType(MxcImage).evaluate().length}',
    );
    await shot('debug_after_tabs');
    await waitForCondition(
      'first tile',
      () => find
          .descendant(
            of: find.byType(StickerPickerDialog),
            matching: find.byType(MxcImage),
          )
          .evaluate()
          .isNotEmpty,
    );
    sw.stop();
    debugPrint(
      '[PERF] picker open to first tile: ${sw.elapsedMilliseconds} ms',
    );
    await tester.pump(const Duration(seconds: 4));
    await shot('picker_light');

    final token = await apiToken();
    for (final type in ['m.room.image_pack', 'im.ponies.room_emotes']) {
      await putState(token, stickerRoomId, type, 'newpack', {
        'pack': {'display_name': 'Fresh pack'},
        'images': {
          'fresh_one': {'url': 'mxc://localhost/fresh'},
        },
      });
    }
    await waitForCondition(
      'new pack in picker',
      () => find
          .byKey(ValueKey('sticker_tab_$stickerRoomId|newpack'))
          .evaluate()
          .isNotEmpty,
    );
    debugPrint('[FLOW] new pack appeared without restart');
    await waitForCondition('new pack auto-subscribed', () {
      final rooms =
          c.accountData['m.image_pack.rooms']?.content['rooms'] as Map?;
      return (rooms?[stickerRoomId] as Map?)?.containsKey('newpack') ?? false;
    });
    for (final type in ['m.room.image_pack', 'im.ponies.room_emotes']) {
      await putState(token, stickerRoomId, type, 'newpack', {});
    }

    await type(pickerSearch, 'CATS 005');
    await tester.pump(const Duration(seconds: 2));
    expect(pickerTiles.evaluate().isNotEmpty, true);
    await shot('picker_search_light');
    final group = c.getRoomById(RoomId(groupId))!;
    final before = group.lastEvent?.eventId;
    await tap(pickerTiles);
    await tester.pump(const Duration(seconds: 3));
    await shot('debug_after_send');
    await waitForCondition(
      'sticker sent',
      () =>
          group.lastEvent?.type == EventTypes.Sticker &&
          group.lastEvent?.eventId != before,
    );
    debugPrint('[FLOW] sticker sent');
    await tap(find.byTooltip('Emojis'));
    await tap(stickersTab);
    await tester.pump(const Duration(seconds: 2));
    expect(find.byKey(const ValueKey('sticker_tab_recent')), findsOneWidget);
    await shot('picker_recent_light');

    final target = HairyStickerService.of(c).catalog.packs
        .firstWhere((p) => p.stateKey == 'cats')
        .items
        .firstWhere((i) => i.shortcode.startsWith('cats_0'))
        .shortcode;
    final renamed = 'renamed_${DateTime.now().millisecondsSinceEpoch}';
    await type(pickerSearch, target);
    await tester.pump(const Duration(seconds: 1));
    await tester.longPress(pickerTiles.first);
    await tester.pump(const Duration(seconds: 1));
    await shot('preview_light');
    await tap(find.text('Rename shortcode'));
    await tester.pump(const Duration(seconds: 1));
    await type(find.byType(EditableText).last, renamed);
    await tap(find.text('Ok'));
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
      return (images?.containsKey(renamed) ?? false) &&
          (legacy?.containsKey(renamed) ?? false) &&
          !(images?.containsKey(target) ?? true);
    });
    debugPrint('[FLOW] renamed in both event types');

    final theme = ThemeController.of(
      tester.element(find.byType(Scaffold).first),
    );
    await theme.setThemeMode(ThemeMode.dark);
    await tester.pump(const Duration(seconds: 1));
    await type(pickerSearch, '');
    await tester.pump(const Duration(seconds: 2));
    await shot('picker_dark');

    FluffyChatApp.router.go('/rooms/$stickerRoomId/details/emotes');
    await waitForCondition(
      'manager',
      () => find.byType(StickerManager).evaluate().isNotEmpty,
    );
    await tester.pump(const Duration(seconds: 4));
    await shot('manager_dark');
    await theme.setThemeMode(ThemeMode.light);
    await tester.pump(const Duration(seconds: 5));
    await shot('manager_light');

    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
    );
    hairyFilePickerOverride = (_, _) async => [
      (bytes: Uint8List.fromList(png), name: 'added_from_file.png'),
    ];
    final countBefore =
        (packContent(stickerRoom, 'cats')!['images'] as Map).length;
    await tap(find.byKey(const ValueKey('sticker_add_files')));
    await waitForCondition('file added', () {
      final images =
          stickerRoom.getState('m.room.image_pack', 'cats')?.content['images']
              as Map?;
      return images?.keys.any((k) => k.startsWith('added_from_file')) ?? false;
    });
    await tester.pump(const Duration(seconds: 2));
    await shot('manager_after_add');
    final cats = packContent(stickerRoom, 'cats')!;
    expect((cats['images'] as Map).length, countBefore + 1);
    debugPrint('[FLOW] file added, all steps passed');
  }
}
