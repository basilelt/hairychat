// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:fluffychat/pages/sticker_manager/sticker_manager.dart';
import 'package:fluffychat/utils/hairy_stickers/sticker_catalog.dart';
import 'package:fluffychat/utils/hairy_stickers/sticker_service.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:matrix/matrix.dart';

import '../utils/fluffy_chat_tester.dart';
import 'harness.dart';
import 'sticker_flows.dart' show roomIdFile;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Pack and image reorder', (widgetTester) async {
    final tester = await widgetTester.startFluffyChatTest();
    final roomId = File(roomIdFile).readAsStringSync().trim();
    await tester.loginAndOpenGroup();
    final c = tester.client;
    final room = c.getRoomById(RoomId(roomId))!;
    await tester.waitForCondition(
      'source discovered',
      () => HairyStickerService.of(c).sourceFor(roomId) != null,
    );
    await HairyStickerService.of(c).setRoomEnabled(roomId, true);

    FluffyChatApp.router.go('/rooms/$roomId/details/emotes');
    await tester.waitForCondition(
      'manager',
      () => find.byType(StickerManager).evaluate().isNotEmpty,
    );
    await widgetTester.pump(const Duration(seconds: 3));
    final state = widgetTester.state<StickerManagerController>(
      find.byType(StickerManager),
    );
    final before = state.packKeys;
    await state.reorderPacks(0, before.length - 1);
    final expected = [...before.skip(1), before.first];
    await tester.waitForCondition(
      'pack order on server',
      () =>
          (room.getState(packOrderEventType, '')?.content['order'] as List?)
              ?.cast<String>()
              .join(',') ==
          expected.join(','),
    );
    await tester.waitForCondition(
      'catalog follows order',
      () =>
          HairyStickerService.of(c).catalog.packs
              .where((p) => p.roomId == roomId)
              .map((p) => p.stateKey)
              .join(',') ==
          expected.join(','),
    );
    debugPrint('[FLOW] pack order persisted and applied: $expected');

    final key = state.currentKey!;
    final codes = state.currentCodes.toList();
    await state.reorderCode(codes.last, codes.first);
    await tester.waitForCondition('image order on server', () {
      final images = packContent(room, key)?['images'] as Map?;
      final order =
          (packContent(room, key)?['pack']
                  as Map?)?['io.github.basilelt.hairychat.order']
              as List?;
      return images != null && order != null && order.first == codes.last;
    });
    debugPrint('[FLOW] image order persisted');
  });
}
