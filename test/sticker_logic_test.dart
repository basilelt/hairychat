// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/hairy_stickers/sticker_logic.dart';
import 'package:fluffychat/utils/klipy/klipy_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

void main() {
  klipyTests();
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
        enabled: {'!st:s'},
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
          enabled: {'!st:s'},
        ),
        isNull,
      );
    });

    test('disabled room is removed, stale packs are dropped', () {
      final result = computeEmoteRooms(
        current: {
          'rooms': {
            '!st:s': {'a': {}, 'gone': {}},
            '!off:s': {'x': {}},
            '!unmanaged:s': {'y': {}},
          },
        },
        available: {
          '!st:s': {'a', 'b'},
          '!off:s': {'x'},
        },
        enabled: {'!st:s'},
      )!;
      expect(result['rooms'], {
        '!st:s': {'a': {}, 'b': {}},
        '!unmanaged:s': {'y': {}},
      });
    });

    test('nothing to subscribe and no data writes nothing', () {
      expect(
        computeEmoteRooms(current: null, available: {}, enabled: {}),
        isNull,
      );
    });

    test(
      'fresh device keeps account data as truth, later rooms auto-enable',
      () {
        expect(
          decideEnabledRooms(
            current: <String>{},
            sources: {'!off:s'},
            seen: {'!off:s'},
          ),
          isEmpty,
        );
        expect(
          decideEnabledRooms(
            current: <String>{},
            sources: {'!off:s', '!joined-later:s'},
            seen: {'!off:s'},
          ),
          {'!joined-later:s'},
        );
      },
    );

    test('rooms listed only in the legacy type count as enabled', () {
      final enabled = enabledRoomsUnion(null, {
        'rooms': {
          '!st:s': {'a': {}},
        },
      });
      expect(enabled, {'!st:s'});
      expect(
        enabledRoomsUnion(
          {'rooms': <String, Object?>{}},
          {
            'rooms': {
              '!st:s': {'a': {}},
            },
          },
        ),
        {'!st:s'},
      );
      expect(
        decideEnabledRooms(
          current: enabled,
          sources: {'!st:s'},
          seen: {'!st:s'},
        ),
        {'!st:s'},
      );
      final stable = computeEmoteRooms(
        current: null,
        available: {
          '!st:s': {'a'},
        },
        enabled: enabled,
      )!;
      expect(stable['rooms'], {
        '!st:s': {'a': {}},
      });
    });

    test('new source rooms are enabled by default, user choice is kept', () {
      expect(
        decideEnabledRooms(
          current: {'!on:s', '!gone:s'},
          sources: {'!on:s', '!off:s', '!new:s'},
          seen: {'!on:s', '!off:s'},
        ),
        {'!on:s', '!new:s'},
      );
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

void klipyTests() {
  Map<String, Object?> file(String url, int size) => {
    'url': url,
    'width': 100,
    'height': 80,
    'size': size,
  };

  Map<String, Object?> item(String slug, {int mdGif = 1000}) => {
    'slug': slug,
    'title': 'T $slug',
    'file': {
      'hd': {'gif': file('https://c/hd.gif', 9000000)},
      'md': {
        'gif': file('https://c/md.gif', mdGif),
        'webp': file('https://c/md.webp', 500),
      },
      'sm': {'webp': file('https://c/sm.webp', 100)},
    },
  };

  group('klipy', () {
    test('parses preview and send variants', () {
      final page = parseKlipyPage({
        'result': true,
        'data': {
          'data': [
            item('a'),
            {'nonsense': 1},
          ],
          'has_next': true,
        },
      });
      expect(page.items.length, 1);
      expect(page.hasNext, true);
      final g = page.items.single;
      expect(g.slug, 'a');
      expect(g.title, 'T a');
      expect(g.preview.url.toString(), 'https://c/sm.webp');
      expect(g.send.url.toString(), 'https://c/md.gif');
      expect(g.send.mimeType, 'image/gif');
    });

    test('oversized gif falls back to a smaller format', () {
      final g = parseKlipyItem(item('b', mdGif: 6 * 1024 * 1024))!;
      expect(g.send.url.toString(), 'https://c/md.webp');
    });

    test('has_next falls back to page fullness', () {
      expect(
        parseKlipyPage({
          'data': {'data': []},
        }).hasNext,
        false,
      );
      expect(
        parseKlipyPage({
          'data': {'data': List.generate(klipyPerPage, (i) => item('s$i'))},
        }).hasNext,
        true,
      );
      expect(parseKlipyPage('garbage').items, isEmpty);
    });
  });
}
