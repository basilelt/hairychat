// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:fluffychat/pages/chat/events/image_bubble.dart';
import 'package:fluffychat/utils/media_autoplay.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:matrix/matrix.dart';
import 'package:video_player/video_player.dart';

import '../utils/fluffy_chat_tester.dart';
import 'harness.dart';

const room = 'Test Group 01';
final hasVideo = PlatformInfos.supportsVideoPlayer;
int vids(int n) => hasVideo ? n : 0;

Finder get fullImages => find.byWidgetPredicate(
  (w) => w is MxcImage && w.key == const ValueKey('full'),
);
Finder get videos => find.byType(VideoPlayer);
Finder get gifBadges => find.text('GIF');

Future<bool> advancing(WidgetTester t, Finder f) async {
  final controllers = f
      .evaluate()
      .map((e) => (e.widget as VideoPlayer).controller)
      .toList();
  final starts = controllers.map((c) => c.value.position).toList();
  await t.pump(const Duration(milliseconds: 1500));
  await Future<void>.delayed(const Duration(milliseconds: 500));
  await t.pump(const Duration(milliseconds: 500));
  return [
    for (var i = 0; i < controllers.length; i++)
      controllers[i].value.position != starts[i],
  ].every((advanced) => advanced);
}

Future<void> settleVideos(FluffyChatTester t, int n) => t.waitForCondition(
  'videos == $n',
  () => videos.evaluate().length == n,
  timeout: const Duration(seconds: 60),
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Media autoplay', (widgetTester) async {
    await widgetTester.binding.setSurfaceSize(const Size(1280, 1600));
    final tester = await widgetTester.startFluffyChatTest();
    await tester.setPrefs({'theme_mode': theme});
    await tester.login();
    final auto = MediaAutoplay.instance;
    await tester.pumpFor(const Duration(seconds: 3));

    Future<void> mode(String gifs, String videos) async {
      await tester.setPrefs({
        'chat.fluffy.autoplay_gifs': gifs,
        'chat.fluffy.autoplay_videos': videos,
      });
      await tester.openRoom(room);
      await tester.waitForCondition(
        'bubbles',
        () => find.byType(ImageBubble).evaluate().length >= 3,
      );
      await tester.pumpFor(const Duration(seconds: 6));
    }

    auto.unmetered.value = true;
    await mode('always', 'always');
    expect(fullImages, findsNWidgets(2), reason: 'gif + webp play');
    await settleVideos(tester, vids(2));
    expect(videos, findsNWidgets(vids(2)), reason: 'bridged + regular play');
    if (hasVideo) expect(await advancing(widgetTester, videos), isTrue);
    expect(gifBadges, findsNothing);
    await tester.shot('always');

    await mode('always', 'never');
    expect(fullImages, findsNWidgets(2));
    await settleVideos(tester, vids(1));
    expect(videos, findsNWidgets(vids(1)), reason: 'only the bridged gif');
    if (hasVideo) {
      expect(
        widgetTester.widget<VideoPlayer>(videos).controller.value.volume,
        0,
      );
    }

    await mode('never', 'never');
    expect(fullImages, findsNothing);
    expect(videos, findsNothing);
    expect(gifBadges, findsNWidgets(vids(1) + 1), reason: 'gif (+ bridged)');
    await tester.shot('never');

    await widgetTester.tap(gifBadges.first, warnIfMissed: false);
    await tester.pumpFor(const Duration(seconds: 6));
    expect(
      fullImages.evaluate().length + videos.evaluate().length,
      1,
      reason: 'tap plays the tapped gif',
    );
    await tester.shot('tap-plays');

    await mode('wifi', 'wifi');
    auto.unmetered.value = false;
    await tester.pumpFor(const Duration(seconds: 3));
    expect(fullImages, findsNothing);
    expect(videos, findsNothing);
    auto.unmetered.value = true;
    await tester.pumpFor(const Duration(seconds: 6));
    expect(fullImages, findsNWidgets(2));
    await settleVideos(tester, vids(2));
    expect(videos, findsNWidgets(vids(2)));

    auto.unmetered.value = true;
    await mode('always', 'always');
    widgetTester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    await tester.pumpFor(const Duration(seconds: 4));
    expect(fullImages, findsNothing, reason: 'reduce motion');
    expect(videos, findsNothing, reason: 'reduce motion');
    widgetTester.platformDispatcher.clearAccessibilityFeaturesTestValue();
    await tester.pumpFor(const Duration(seconds: 6));
    await settleVideos(tester, vids(2));
    expect(videos, findsNWidgets(vids(2)));

    await tester.openRoom('Autoplay Perf');
    var maxVideos = 0;
    final scrollable = find.byType(Scrollable).first;
    for (var i = 0; i < 20; i++) {
      await widgetTester.fling(scrollable, const Offset(0, 500), 1200);
      await tester.pumpFor(const Duration(seconds: 5));
      final n = videos.evaluate().length;
      if (n > maxVideos) maxVideos = n;
      expect(n, lessThanOrEqualTo(2), reason: 'slot caps');
    }
    debugPrint('[AUTOPLAY] max concurrent VideoPlayer widgets: $maxVideos');
    if (hasVideo) expect(maxVideos, inInclusiveRange(1, 2));
    await tester.shot('perf-room');

    await widgetTester.binding.setSurfaceSize(const Size(1280, 1600));
    final c = tester.client;
    final encName =
        'Autoplay Encrypted ${DateTime.now().millisecondsSinceEpoch}';
    final encId = RoomId(
      await c.createRoom(
        name: encName,
        preset: CreateRoomPreset.privateChat,
        initialState: [
          StateEvent(
            type: EventTypes.Encryption,
            content: {'algorithm': AlgorithmTypes.megolmV1AesSha2},
          ),
        ],
      ),
    );
    await tester.waitForCondition(
      'encrypted room',
      () => c.getRoomById(encId)?.encrypted ?? false,
    );
    final encRoom = c.getRoomById(encId)!;
    const media = '/tmp/hairy-autoplay-seed/media';
    await encRoom.sendFileEvent(
      MatrixImageFile(
        bytes: File('$media/g0.gif').readAsBytesSync(),
        name: 'enc.gif',
        mimeType: 'image/gif',
      ),
    );
    await encRoom.sendFileEvent(
      MatrixVideoFile(
        bytes: File('$media/regular.mp4').readAsBytesSync(),
        name: 'enc.mp4',
        mimeType: 'video/mp4',
      ),
    );
    await tester.openRoom(encName);
    await tester.waitForCondition(
      'encrypted gif plays',
      () => fullImages.evaluate().length == 1,
    );
    await settleVideos(tester, vids(1));
    await tester.shot('encrypted');
  });
}
