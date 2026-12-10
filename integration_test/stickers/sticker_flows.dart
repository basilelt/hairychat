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
    await tap(
      find.descendant(of: find.byType(TabBar), matching: find.text('Stickers')),
    );
    await tester.pump(const Duration(seconds: 2));
    debugPrint(
      '[FLOW] dialogs=${find.byType(StickerPickerDialog).evaluate().length} '
      'catalog=${HairyStickerService.of(c).catalog.packs.length} '
      'mxc=${find.byType(MxcImage).evaluate().length}',
    );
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

    final searchCode =
        ((c
                        .getRoomById(RoomId(stickerRoomId))!
                        .getState('m.room.image_pack', 'cats')!
                        .content['images']
                    as Map)
                .keys
                .cast<String>()
                .where((k) => k.startsWith('cats_'))
                .toList()
              ..sort())
            .last;
    await type(pickerSearch, searchCode.toUpperCase().replaceAll('_', ' '));
    await tester.pump(const Duration(seconds: 2));
    expect(pickerTiles.evaluate().isNotEmpty, true);
    await shot('picker_search_light');
    final group = c.getRoomById(RoomId(groupId))!;
    final before = group.lastEvent?.eventId;
    await tap(pickerTiles);
    await tester.pump(const Duration(seconds: 3));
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
    await type(pickerSearch, '');
    await tester.pump(const Duration(seconds: 2));
    await tap(find.byKey(const ValueKey('sticker_tab_recent')));
    final emojiTab = find.descendant(
      of: find.byType(TabBar),
      matching: find.text('Custom emoji'),
    );
    await tap(emojiTab);
    await tester.pump(const Duration(seconds: 2));
    await tap(pickerTiles);
    final input = tester
        .widget<EditableText>(find.byType(EditableText).first)
        .controller
        .text;
    final inputText = find
        .byType(EditableText)
        .evaluate()
        .map((e) => (e.widget as EditableText).controller.text)
        .join('|');
    expect(inputText, contains(':'), reason: 'custom emoji typed: $input');
    debugPrint('[FLOW] custom emoji inserted: $inputText');

    final code =
        stickerRoom.getState('m.room.image_pack', 'emoji')!.content['images']!
            as Map;
    final emojiCode = code.keys.first as String;
    await c.getRoomById(RoomId(groupId))!.sendTextEvent(':$emojiCode:');
    await waitForCondition('emoticon rendered', () {
      final last = c.getRoomById(RoomId(groupId))!.lastEvent;
      return (last?.content['formatted_body'] as String?)?.contains(
            'data-mx-emoticon',
          ) ??
          false;
    });
    debugPrint('[FLOW] :shortcode: rendered as emoticon');

    await theme.setThemeMode(ThemeMode.dark);
    await tester.pump(const Duration(seconds: 2));
    await shot('picker_dark');

    FluffyChatApp.router.go('/rooms/$stickerRoomId/details/emotes');
    await waitForCondition(
      'manager',
      () => find.byType(StickerManager).evaluate().isNotEmpty,
    );
    await tester.pump(const Duration(seconds: 4));
    await shot('manager_dark');
    final catCodes =
        ((packContent(stickerRoom, 'cats')!['images'] as Map).keys
            .cast<String>()
            .where((k) => k.startsWith('cats_'))
            .toList()
          ..sort());
    final inlineName = 'aaa_${DateTime.now().millisecondsSinceEpoch}';
    await tap(find.text(catCodes[0]));
    await tester.pump(const Duration(milliseconds: 500));
    await type(find.byType(EditableText).last, inlineName);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await waitForCondition('inline rename', () {
      final m = stickerRoom.getState('m.room.image_pack', 'cats')?.content;
      return (m?['images'] as Map?)?.containsKey(inlineName) ?? false;
    });
    await waitForCondition(
      'inline rename shown',
      () => find.byKey(ValueKey('tile_$inlineName')).evaluate().isNotEmpty,
    );
    debugPrint('[FLOW] manager inline rename ok');

    for (var round = 0; round < 2; round++) {
      final victims = round == 0
          ? [catCodes[1], catCodes[2]]
          : [catCodes[3], inlineName];
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump(const Duration(milliseconds: 500));
      if (!tester
          .state<StickerManagerController>(find.byType(StickerManager))
          .selectMode) {
        await tap(find.byKey(const ValueKey('sticker_select_mode')));
      }
      for (final v in victims) {
        await tap(find.byKey(ValueKey('tile_$v')));
      }
      await tap(find.byKey(const ValueKey('sticker_delete_selected')));
      await tester.pump(const Duration(seconds: 1));
      await tap(find.text('Delete').last);
      await waitForCondition('multi delete $round', () {
        final m =
            stickerRoom.getState('m.room.image_pack', 'cats')?.content['images']
                as Map?;
        final l =
            stickerRoom
                    .getState('im.ponies.room_emotes', 'cats')
                    ?.content['images']
                as Map?;
        return victims.every(
          (v) => !(m?.containsKey(v) ?? true) && !(l?.containsKey(v) ?? true),
        );
      });
      await waitForCondition(
        'grid updated $round',
        () => victims.every(
          (v) => find.byKey(ValueKey('tile_$v')).evaluate().isEmpty,
        ),
      );
    }
    debugPrint('[FLOW] multi-select delete ok twice, grid in sync');
    await tap(find.byKey(const ValueKey('sticker_select_mode')));
    await shot('manager_dark');

    await theme.setThemeMode(ThemeMode.light);
    await tester.pump(const Duration(seconds: 3));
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
