// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/sticker_picker_dialog.dart';
import 'package:fluffychat/pages/sticker_manager/sticker_manager.dart';
import 'package:fluffychat/pages/sticker_sources/sticker_sources.dart';
import 'package:fluffychat/utils/hairy_stickers/sticker_catalog.dart';
import 'package:fluffychat/utils/hairy_stickers/sticker_logic.dart';
import 'package:fluffychat/utils/hairy_stickers/sticker_service.dart';
import 'package:fluffychat/utils/klipy/klipy_client.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:fluffychat/widgets/theme_builder.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

Future<void> sourcesFlow(WidgetTester widgetTester) async {
  final tester = await widgetTester.startFluffyChatTest();
  await tester.runSourcesFlow();
}

Future<void> gifFlow(WidgetTester widgetTester) async {
  final tester = await widgetTester.startFluffyChatTest();
  await tester.runGifFlow();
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

    await waitForCondition(
      'source discovered',
      () => HairyStickerService.of(c).sourceFor(stickerRoomId) != null,
    );
    final wasEnabled = HairyStickerService.of(
      c,
    ).enabledRoomIds.contains(stickerRoomId);
    await tester.pump(const Duration(seconds: 4));
    expect(
      HairyStickerService.of(c).enabledRoomIds.contains(stickerRoomId),
      wasEnabled,
      reason: 'first run on a device must not change account data',
    );
    await HairyStickerService.of(c).setRoomEnabled(stickerRoomId, true);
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
      matching: find.text('Custom'),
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
    hairyFilePickerOverride = (_) async => [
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

  Future<void> runSourcesFlow() async {
    final stickerRoomId = File(roomIdFile).readAsStringSync().trim();
    await loginAndOpenGroup();
    final c = client;
    final service = HairyStickerService.of(c);
    bool listed(String type, String roomId) =>
        ((c.accountData[type]?.content['rooms'] as Map?)?.containsKey(roomId) ??
        false);

    await waitForCondition(
      'source discovered',
      () => service.sourceFor(stickerRoomId) != null,
    );
    final wasListed = listed('m.image_pack.rooms', stickerRoomId);
    await tester.pump(const Duration(seconds: 4));
    expect(
      listed('m.image_pack.rooms', stickerRoomId),
      wasListed,
      reason: 'first run on a device must not change account data',
    );
    await service.setRoomEnabled(stickerRoomId, true);
    await waitForCondition(
      'seed room enabled',
      () =>
          listed('m.image_pack.rooms', stickerRoomId) &&
          listed('im.ponies.emote_rooms', stickerRoomId),
    );

    final url = service.catalog.packs.first.items.first.url;
    final extraId = await c.createRoom(
      name: 'Extra Stickers ${DateTime.now().millisecondsSinceEpoch}',
    );
    await waitForCondition(
      'extra room joined',
      () => c.getRoomById(RoomId(extraId)) != null,
    );
    await c.setRoomStateWithKey(extraId, 'm.room.image_pack', 'extra', {
      'pack': {'display_name': 'Extra pack'},
      'images': {
        'extra_one': {'url': url.toString(), 'body': 'one'},
      },
    });
    await waitForCondition(
      'new room discovered and enabled without restart',
      () =>
          service.sourceFor(extraId) != null &&
          listed('m.image_pack.rooms', extraId) &&
          listed('im.ponies.emote_rooms', extraId) &&
          service.catalog.packs.any((p) => p.id == '$extraId|extra'),
    );
    debugPrint('[FLOW] new room with packs auto-enabled');

    FluffyChatApp.router.go('/rooms/settings/chat/sources');
    await waitForCondition(
      'sources screen',
      () => find.byType(StickerSources).evaluate().isNotEmpty,
    );
    await tester.pump(const Duration(seconds: 3));
    await shot('sources_light');

    await tap(find.byKey(ValueKey('source_room_$extraId')));
    await waitForCondition(
      'room disabled in both account data types',
      () =>
          !listed('m.image_pack.rooms', extraId) &&
          !listed('im.ponies.emote_rooms', extraId) &&
          !service.catalog.packs.any((p) => p.id == '$extraId|extra'),
    );
    await tester.pump(const Duration(seconds: 3));
    expect(
      listed('m.image_pack.rooms', extraId),
      false,
      reason: 'reconcile must not re-enable a room the user turned off',
    );
    debugPrint('[FLOW] room turned off and stays off');

    await tap(find.byKey(ValueKey('source_room_$extraId')));
    await waitForCondition(
      'room re-enabled',
      () =>
          listed('m.image_pack.rooms', extraId) &&
          service.catalog.packs.any((p) => p.id == '$extraId|extra'),
    );

    final before = canonicalEncode(
      c.accountData['m.image_pack.rooms']?.content,
    );
    await tap(find.byKey(ValueKey('source_pack_$extraId|extra')));
    await waitForCondition(
      'pack opted out locally',
      () => !service.catalog.packs.any((p) => p.id == '$extraId|extra'),
    );
    await tester.pump(const Duration(seconds: 3));
    expect(
      canonicalEncode(c.accountData['m.image_pack.rooms']?.content),
      before,
      reason: 'pack opt-out must not touch account data',
    );
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getStringList('hairy.packoff.${c.userID}'),
      contains('$extraId|extra'),
    );
    await shot('sources_pack_off_light');
    await tap(find.byKey(ValueKey('source_pack_$extraId|extra')));
    await waitForCondition(
      'pack back on',
      () => service.catalog.packs.any((p) => p.id == '$extraId|extra'),
    );
    debugPrint('[FLOW] local pack opt-out ok');

    final theme = ThemeController.of(
      tester.element(find.byType(Scaffold).first),
    );
    await theme.setThemeMode(ThemeMode.dark);
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    await shot('sources_dark');
    await theme.setThemeMode(ThemeMode.light);
    debugPrint('[FLOW] sources flow passed');
  }

  Future<void> runGifFlow() async {
    final groupId = await loginAndOpenGroup();
    final c = client;
    final fake = await FakeKlipy.start();
    KlipyClient.baseUrl = 'http://127.0.0.1:${fake.port}';
    await KlipySettings.setApiKey(null);

    await tap(find.byTooltip('Emojis'));
    await tap(
      find.descendant(of: find.byType(TabBar), matching: find.text('GIFs')),
    );
    await waitForCondition(
      'key prompt',
      () => find.byKey(const ValueKey('gif_set_key')).evaluate().isNotEmpty,
    );
    await shot('gif_no_key_light');
    await tap(find.byKey(const ValueKey('gif_set_key')));
    await tester.pump(const Duration(seconds: 1));
    await type(find.byType(EditableText).last, 'testkey');
    await tap(find.text('Ok'));
    final tile = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('gif_t'),
    );
    await waitForCondition('trending tiles', () => tile.evaluate().isNotEmpty);
    expect(fake.requests.any((r) => r.contains('/gifs/trending')), true);
    expect(
      fake.requests.every((r) => r.contains('customer_id=')),
      true,
      reason: 'every request carries the per-install customer id',
    );
    await tester.pump(const Duration(seconds: 2));
    await shot('gif_tab_light');
    debugPrint('[FLOW] trending shown');

    await type(find.byKey(const ValueKey('gif_search')), 'cat');
    final cat = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('gif_cat'),
    );
    await waitForCondition('search results', () => cat.evaluate().isNotEmpty);
    expect(
      fake.requests.any(
        (r) => r.contains('/gifs/search') && r.contains('q=cat'),
      ),
      true,
    );
    expect(fake.requests.every((r) => r.startsWith('/api/v1/testkey/')), true);
    await tester.pump(const Duration(seconds: 2));
    await shot('gif_search_light');

    final group = c.getRoomById(RoomId(groupId))!;
    await tap(cat);
    await waitForCondition('gif sent as m.image', () {
      final e = group.lastEvent;
      return e != null &&
          e.content['msgtype'] == 'm.image' &&
          (e.content['body'] as String?)?.startsWith('Cat') == true &&
          (e.content['info'] as Map?)?['mimetype'] == 'image/gif' &&
          (e.content['info'] as Map?)?['w'] != null &&
          (e.content['url'] as String?)?.startsWith('mxc://') == true;
    });
    await waitForCondition(
      'share reported',
      () => fake.shares.any((s) => s['q'] == 'cat'),
    );
    debugPrint('[FLOW] gif sent as standard m.image');

    await tap(find.byTooltip('Emojis'));
    await tap(
      find.descendant(of: find.byType(TabBar), matching: find.text('GIFs')),
    );
    final theme = ThemeController.of(
      tester.element(find.byType(Scaffold).first),
    );
    await theme.setThemeMode(ThemeMode.dark);
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    await shot('gif_tab_dark');
    await theme.setThemeMode(ThemeMode.light);
    await KlipySettings.setApiKey(null);
    await fake.close();
    debugPrint('[FLOW] gif flow passed');
  }
}

class FakeKlipy {
  final HttpServer server;
  final requests = <String>[];
  final shares = <Map<String, Object?>>[];
  FakeKlipy._(this.server);

  int get port => server.port;

  static Future<FakeKlipy> start() async {
    final f = FakeKlipy._(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    f.server.listen(f._handle);
    return f;
  }

  Future<void> close() => server.close(force: true);

  Uint8List _gif(int seed) {
    final image = img.Image(width: 240, height: 160);
    img.fill(
      image,
      color: img.ColorRgb8(
        (seed * 53) % 256,
        (seed * 97 + 80) % 256,
        (seed * 29 + 40) % 256,
      ),
    );
    img.drawString(
      image,
      'GIF $seed',
      font: img.arial24,
      x: 70,
      y: 60,
      color: img.ColorRgb8(255, 255, 255),
    );
    return Uint8List.fromList(img.encodeGif(image));
  }

  Map<String, Object?> _item(String slug, int i) {
    Map<String, Object?> f(String name, int size) => {
      'url': 'http://127.0.0.1:$port/files/$i-$name.gif',
      'width': 240,
      'height': 160,
      'size': size,
    };
    return {
      'slug': slug,
      'title': '${slug[0].toUpperCase()}${slug.substring(1)} $i',
      'file': {
        'hd': {'gif': f('hd', 100000)},
        'md': {'gif': f('md', 50000)},
        'sm': {'gif': f('sm', 20000)},
        'xs': {'gif': f('xs', 5000)},
      },
    };
  }

  Future<void> _handle(HttpRequest req) async {
    final path = req.uri.path;
    if (path.startsWith('/files/')) {
      final i = int.tryParse(path.split('/').last.split('-').first) ?? 0;
      req.response
        ..headers.contentType = ContentType('image', 'gif')
        ..add(_gif(i));
      await req.response.close();
      return;
    }
    requests.add(req.uri.toString());
    if (req.method == 'POST' && path.contains('/gifs/share/')) {
      final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map;
      shares.add(body.cast<String, Object?>());
      req.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'result': true}));
      await req.response.close();
      return;
    }
    final page = int.tryParse(req.uri.queryParameters['page'] ?? '') ?? 1;
    final q = req.uri.queryParameters['q'];
    final prefix = path.contains('/gifs/search') ? (q ?? 'x') : 'trending';
    final items = [
      for (var i = 0; i < 24; i++)
        _item(
          path.contains('/gifs/search') ? 'cat$page$i' : 't$page$i',
          (page - 1) * 24 + i,
        ),
    ];
    req.response
      ..headers.contentType = ContentType.json
      ..write(
        jsonEncode({
          'result': true,
          'data': {
            'data': items,
            'current_page': page,
            'per_page': 24,
            'has_next': page < 3,
            'prefix': prefix,
          },
        }),
      );
    await req.response.close();
  }
}
