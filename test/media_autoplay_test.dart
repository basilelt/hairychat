// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:fluffychat/utils/media_autoplay.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

void main() {
  group('shouldAutoplay', () {
    for (final mode in AutoplayMode.values) {
      for (final unmetered in [true, false]) {
        for (final reduceMotion in [true, false]) {
          final expected =
              !reduceMotion &&
              (mode == AutoplayMode.always ||
                  (mode == AutoplayMode.wifi && unmetered));
          test('$mode unmetered=$unmetered reduceMotion=$reduceMotion', () {
            expect(
              shouldAutoplay(
                mode: mode,
                unmetered: unmetered,
                reduceMotion: reduceMotion,
              ),
              expected,
            );
          });
        }
      }
    }
  });

  group('isUnmetered', () {
    test('wifi and ethernet are unmetered', () {
      expect(isUnmetered([ConnectivityResult.wifi]), isTrue);
      expect(isUnmetered([ConnectivityResult.ethernet]), isTrue);
      expect(
        isUnmetered([ConnectivityResult.mobile, ConnectivityResult.wifi]),
        isTrue,
      );
    });
    test('cellular only is metered', () {
      expect(isUnmetered([ConnectivityResult.mobile]), isFalse);
    });
    test('unknown, offline and empty are treated as unmetered', () {
      expect(isUnmetered([ConnectivityResult.none]), isTrue);
      expect(isUnmetered([ConnectivityResult.other]), isTrue);
      expect(isUnmetered(const []), isTrue);
    });
  });

  group('AutoplayMode.parse', () {
    test('falls back to always', () {
      expect(AutoplayMode.parse(null), AutoplayMode.always);
      expect(AutoplayMode.parse('bogus'), AutoplayMode.always);
      expect(AutoplayMode.parse('wifi'), AutoplayMode.wifi);
      expect(AutoplayMode.parse('never'), AutoplayMode.never);
    });
  });

  group('classifyMedia', () {
    MediaKind image(Map<String, Object?> info) =>
        classifyMedia(MessageTypes.Image, info);
    MediaKind video(Map<String, Object?> info) =>
        classifyMedia(MessageTypes.Video, info);

    test('image mimetypes', () {
      expect(image({'mimetype': 'image/gif'}), MediaKind.gifImage);
      expect(image({'mimetype': 'image/apng'}), MediaKind.gifImage);
      expect(image({'mimetype': 'image/webp'}), MediaKind.maybeAnimatedImage);
      expect(image({'mimetype': 'image/png'}), MediaKind.still);
      expect(image({'mimetype': 'image/jpeg'}), MediaKind.still);
      expect(image(const {}), MediaKind.still);
    });

    test('bridge flags on images', () {
      expect(
        image({'mimetype': 'image/png', 'is_animated': true}),
        MediaKind.gifImage,
      );
      expect(
        image({'mimetype': 'image/png', 'fi.mau.gif': true}),
        MediaKind.gifImage,
      );
      expect(image({'is_animated': false}), MediaKind.still);
    });

    test('mautrix gif-as-video flags', () {
      expect(video({'fi.mau.gif': true}), MediaKind.gifVideo);
      expect(video({'fi.mau.autoplay': true}), MediaKind.gifVideo);
      expect(video({'fi.mau.discord.gifv': true}), MediaKind.gifVideo);
      expect(
        video({
          'mimetype': 'video/mp4',
          'fi.mau.gif': true,
          'fi.mau.loop': true,
          'fi.mau.autoplay': true,
          'fi.mau.hide_controls': true,
          'fi.mau.no_audio': true,
        }),
        MediaKind.gifVideo,
      );
    });

    test('regular videos', () {
      expect(video({'mimetype': 'video/mp4'}), MediaKind.video);
      expect(video({'fi.mau.gif': false}), MediaKind.video);
      expect(video({'fi.mau.gif': 'true'}), MediaKind.video);
    });

    test('other message types are still', () {
      expect(
        classifyMedia(MessageTypes.File, {'mimetype': 'image/gif'}),
        MediaKind.still,
      );
    });
  });

  group('PlaybackSlots', () {
    test('caps concurrent owners and promotes waiting ones', () {
      final slots = PlaybackSlots(2);
      final a = Object(), b = Object(), c = Object();
      var notified = 0;
      slots.addListener(() => notified++);
      expect(slots.acquire(a), isTrue);
      expect(slots.acquire(b), isTrue);
      expect(slots.acquire(c), isFalse);
      expect(slots.has(c), isFalse);
      slots.release(a);
      expect(notified, 1);
      expect(slots.has(c), isTrue);
      expect(slots.acquire(a), isFalse);
      slots.release(a);
      expect(slots.has(a), isFalse);
    });
  });
}
