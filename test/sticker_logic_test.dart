// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/hairy_server_config.dart';
import 'package:fluffychat/utils/hairy_stickers/sticker_logic.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

void main() {
  canonicalEncodeTests();
  contentOpsTests();
  group('size cap', () {
    test('small pack fits', () {
      ensurePackFits({
        'pack': {'display_name': 'a'},
        'images': {},
      });
    });

    test('counts utf8 bytes, not characters', () {
      final content = {
        'pack': {'display_name': 'é' * 31000},
      };
      expect(serializedSize(content), greaterThan(60000));
      expect(
        () => ensurePackFits(content),
        throwsA(isA<PackTooLargeException>()),
      );
    });

    test('exactly at the cap is accepted', () {
      final base = serializedSize({'a': ''});
      final content = {'a': 'x' * (maxPackBytes - base)};
      expect(serializedSize(content), maxPackBytes);
      ensurePackFits(content);
      expect(
        () => ensurePackFits({'a': 'x' * (maxPackBytes - base + 1)}),
        throwsA(isA<PackTooLargeException>()),
      );
    });
  });

  group('serialization', () {
    test('roundtrip keeps unknown keys and image order', () {
      final content = <String, Object?>{
        'pack': {
          'display_name': 'P',
          'x.custom': 1,
          'usage': ['sticker'],
        },
        'images': {
          'zeta': {
            'url': 'mxc://s/a',
            'body': 'Z',
            'info': {'w': 1},
          },
          'alpha': {'url': 'mxc://s/b', 'extra': true},
        },
      };
      final parsed = BasicEvent(
        type: 'x',
        content: content,
      ).parsedImagePackContent;
      final out = parsed.toJson();
      expect((out['images'] as Map).keys.toList(), ['zeta', 'alpha']);
      expect((out['pack'] as Map)['x.custom'], 1);
      expect((out['images'] as Map)['alpha'], containsPair('extra', true));
    });
  });

  group('search normalization', () {
    test('accents, case, underscores and hyphens are ignored', () {
      expect(normalizeSearch('Été_Chaud-Çà'), 'ete chaud ca');
      expect(
        matchesSearch(
          normalizeSearch('happy_cat'),
          normalizeSearch('HAPPY cat'),
        ),
        true,
      );
      expect(
        matchesSearch(normalizeSearch('café'), normalizeSearch('cafe')),
        true,
      );
      expect(
        matchesSearch(normalizeSearch('dog'), normalizeSearch('cat')),
        false,
      );
    });

    test('empty query matches everything', () {
      expect(matchesSearch('x', ''), true);
    });
  });

  group('pack order merge', () {
    test('ordered first, unknown appended with fallback sort', () {
      final merged = mergePackOrder<String>(
        ['d', 'b', 'a', 'c'],
        ['c', 'missing', 'a', 'c'],
        (s) => s,
        fallback: (a, b) => a.compareTo(b),
      );
      expect(merged, ['c', 'a', 'b', 'd']);
    });

    test('empty order falls back', () {
      expect(
        mergePackOrder<String>(
          ['b', 'a'],
          [],
          (s) => s,
          fallback: (a, b) => a.compareTo(b),
        ),
        ['a', 'b'],
      );
    });
  });

  group('subscription diff', () {
    test('adds new packs, preserves other rooms and extra keys', () {
      final result = computeEmoteRooms(
        current: {
          'rooms': {
            '!other:s': {'k': {}},
            '!st:s': {
              'a': {'keep': 1},
            },
          },
          'future': true,
        },
        available: {
          '!st:s': {'a', 'b'},
        },
        optOut: {},
      )!;
      final rooms = result['rooms'] as Map;
      expect(rooms['!other:s'], {'k': {}});
      expect(rooms['!st:s'], {
        'a': {'keep': 1},
        'b': {},
      });
      expect(result['future'], true);
    });

    test('no change returns null', () {
      expect(
        computeEmoteRooms(
          current: {
            'rooms': {
              '!st:s': {'a': {}, 'b': {}},
            },
          },
          available: {
            '!st:s': {'b', 'a'},
          },
          optOut: {},
        ),
        isNull,
      );
    });

    test('opt-out is honoured and removes stale and opted-out packs', () {
      final result = computeEmoteRooms(
        current: {
          'rooms': {
            '!st:s': {'a': {}, 'gone': {}},
          },
        },
        available: {
          '!st:s': {'a', 'b'},
        },
        optOut: {
          '!st:s': {'a'},
        },
      )!;
      expect(result['rooms'], {
        '!st:s': {'b': {}},
      });
    });

    test('nothing to subscribe and no data writes nothing', () {
      expect(
        computeEmoteRooms(current: null, available: {}, optOut: {}),
        isNull,
      );
    });

    test('room fully opted out is dropped', () {
      final result = computeEmoteRooms(
        current: {
          'rooms': {
            '!st:s': {'a': {}},
          },
        },
        available: {
          '!st:s': {'a'},
        },
        optOut: {
          '!st:s': {'a'},
        },
      )!;
      expect(result['rooms'], isEmpty);
    });
  });

  group('shortcodes and recents', () {
    test('sanitize and unique', () {
      expect(sanitizeShortcode(' Happy Cat!.png '), 'Happy_Catpng');
      expect(uniqueShortcode('cat', ['cat', 'cat_2']), 'cat_3');
      expect(isValidShortcode('a-b_9'), true);
      expect(isValidShortcode('a b'), false);
    });

    test('recents are deduplicated, newest first, capped', () {
      var r = <String>[];
      for (var i = 0; i < 30; i++) {
        r = pushRecent(r, 'mxc://s/$i');
      }
      r = pushRecent(r, 'mxc://s/10');
      expect(r.length, maxRecents);
      expect(r.first, 'mxc://s/10');
      expect(r.where((e) => e == 'mxc://s/10').length, 1);
    });
  });

  group('upload decision', () {
    test('oversized static is resized, animated is kept or rejected', () {
      expect(
        decideUpload(
          bytes: 100,
          animated: false,
          width: 1000,
          height: 10,
        ).resize,
        true,
      );
      expect(
        decideUpload(
          bytes: 100,
          animated: false,
          width: 100,
          height: 100,
        ).resize,
        false,
      );
      expect(
        decideUpload(
          bytes: 3 << 20,
          animated: true,
          width: 100,
          height: 100,
        ).reject,
        true,
      );
      expect(
        decideUpload(
          bytes: 1 << 20,
          animated: true,
          width: 900,
          height: 900,
        ).reject,
        false,
      );
    });

    test('detects animated gif and not static', () {
      final anim = [
        0x47,
        0x49,
        0x46,
        0x38,
        0x39,
        0x61,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0x21,
        0xF9,
        4,
        0,
        0,
        0,
        0,
        0,
        0x2C,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0x21,
        0xF9,
        4,
        0,
        0,
        0,
        0,
        0,
        0x2C,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
      ];
      expect(isAnimatedImage(anim), true);
      expect(isAnimatedImage(anim.sublist(0, 30)), false);
    });
  });

  group('server config', () {
    test('parses optional keys', () {
      final c = HairyServerConfig.fromWellKnown({
        hairyWellKnownKey: {
          'sticker_rooms': ['!a:s', 3],
          'push_gateway_url': 'https://g/notify',
        },
      });
      expect(c.stickerRooms, ['!a:s']);
      expect(c.pushGatewayUrl, 'https://g/notify');
      expect(c.mediaImportUrl, isNull);
    });

    test('absent key yields empty config', () {
      final c = HairyServerConfig.fromWellKnown({'m.homeserver': {}});
      expect(c.stickerRooms, isEmpty);
      expect(c, const HairyServerConfig());
    });
  });
}

void contentOpsTests() {
  Map<String, Object?> sample() => {
    'pack': {'display_name': 'P'},
    'images': {
      'a': {'url': 'mxc://s/a'},
      'b': {'url': 'mxc://s/b'},
      'c': {'url': 'mxc://s/c'},
    },
  };
  List<String> keys(Map<String, Object?> c) => orderedImageCodes(c);

  group('content ops', () {
    test('rename sorts alphabetically and rejects duplicates', () {
      expect(keys(renameImageInContent(sample(), 'b', 'x')), ['a', 'c', 'x']);
      expect(
        () => renameImageInContent(sample(), 'b', 'a'),
        throwsArgumentError,
      );
    });
    test('remove many', () {
      expect(keys(removeImagesFromContent(sample(), {'a', 'c'})), ['b']);
    });
    test('reorder and move before', () {
      expect(keys(reorderImagesInContent(sample(), ['c', 'a'])), [
        'c',
        'a',
        'b',
      ]);
      expect(keys(moveImageWithinContent(sample(), 'c', 'a')), ['c', 'a', 'b']);
      expect(keys(moveImageWithinContent(sample(), 'a', 'zzz')), [
        'b',
        'c',
        'a',
      ]);
    });
    test('stored order survives rename, delete and add', () {
      var c = reorderImagesInContent(sample(), ['c', 'a', 'b']);
      expect(keys(c), ['c', 'a', 'b']);
      c = renameImageInContent(c, 'a', 'z');
      expect(keys(c), ['c', 'z', 'b']);
      c = removeImagesFromContent(c, {'z'});
      expect(keys(c), ['c', 'b']);
      c = addImageToContent(c, 'A', {'url': 'mxc://s/n'});
      expect(keys(c), ['c', 'b', 'A']);
    });
    test('without stored order codes are alphabetical', () {
      final c = addImageToContent(sample(), 'Aa', {'url': 'mxc://s/n'});
      expect(keys(c), ['a', 'Aa', 'b', 'c']);
    });
    test('add and meta do not mutate input', () {
      final s = sample();
      final added = addImageToContent(s, 'd', {'url': 'mxc://s/d'});
      expect(keys(s), ['a', 'b', 'c']);
      expect(keys(added), ['a', 'b', 'c', 'd']);
      final m = setPackMeta(s, displayName: 'Q', usage: ['sticker']);
      expect((m['pack'] as Map)['display_name'], 'Q');
      expect((m['pack'] as Map)['usage'], ['sticker']);
    });
  });
}

void canonicalEncodeTests() {
  test('canonicalEncode ignores key order', () {
    expect(
      canonicalEncode({
        'b': 1,
        'a': {'y': 1, 'x': 2},
      }),
      canonicalEncode({
        'a': {'x': 2, 'y': 1},
        'b': 1,
      }),
    );
  });
}
