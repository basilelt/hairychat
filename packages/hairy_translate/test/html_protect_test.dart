import 'package:flutter_test/flutter_test.dart';
import 'package:hairy_translate/hairy_translate.dart';

String roundTrip(String html) {
  final prepared = prepareHtml(html);
  return restoreHtml(prepared.engineHtml, prepared.fragments);
}

void main() {
  refineTests();
  group('prepareHtml', () {
    test('protects mention pills, links shown as URLs and inline code', () {
      final prepared = prepareHtml(
        'Salut <a href="https://matrix.to/#/@bob:example.org">Bob</a>, '
        'voir <a href="https://example.com/a">https://example.com/a</a> '
        'et <code>print(1)</code> merci',
      );
      expect(prepared.fragments, hasLength(3));
      expect(prepared.engineHtml, contains('data-hc="0"'));
      expect(prepared.engineHtml, isNot(contains('matrix.to')));
      expect(prepared.isTranslatable, isTrue);
    });

    test('keeps ordinary links translatable but intact', () {
      final prepared = prepareHtml(
        'Regarde <a href="https://example.com/x">ce lien</a> ici',
      );
      expect(prepared.fragments, isEmpty);
      expect(prepared.engineHtml, contains('href="https://example.com/x"'));
    });

    test('drops the reply fallback', () {
      final prepared = prepareHtml(
        '<mx-reply><blockquote>old</blockquote></mx-reply>Bonjour',
      );
      expect(prepared.engineHtml, 'Bonjour');
    });

    test('protects bare urls, matrix ids, emails and emoji in text', () {
      final prepared = prepareHtml(
        'Mail bob@example.org ou https://example.com/a?b=1 '
        'ou @alice:example.org 😂 👍🏽',
      );
      expect(prepared.fragments, [
        'bob@example.org',
        'https://example.com/a?b=1',
        '@alice:example.org',
        '😂',
        '👍🏽',
      ]);
    });

    test('keeps custom emoji images in place as placeholders', () {
      final prepared = prepareHtml(
        'Hello <img data-mx-emoticon src="mxc://a/b" alt=":x:" height="32"> there',
      );
      expect(prepared.fragments.single, startsWith('<img'));
    });

    test('nothing to translate for emoji, urls and numbers only', () {
      expect(
        prepareHtml('😂 https://example.com 12:30').isTranslatable,
        isFalse,
      );
    });

    test('protects code blocks as a whole', () {
      final prepared = prepareHtml(
        '<p>Avant</p><pre><code class="language-dart">var x = 1;\n</code></pre>',
      );
      expect(prepared.fragments.single, contains('language-dart'));
      expect(prepared.engineHtml, contains('<pre><code data-hc="0">'));
    });
  });

  group('restoreHtml', () {
    test('round trip restores the originals', () {
      const samples = [
        'Salut <a href="https://matrix.to/#/@bob:example.org">Bob</a>, ça va ?',
        '<p>Un</p><pre><code class="language-dart">var x = 1;\n</code></pre><p>Deux</p>',
        'Voir https://example.com/a?b=1 puis <code>x &lt; y</code>.',
        'Texte <img src="mxc://a/b" data-mx-emoticon alt=":x:"> fin',
      ];
      for (final s in samples) {
        final restored = roundTrip(s);
        expect(
          restored,
          contains(
            RegExp(r'https://matrix\.to|example\.com|var x|x &lt; y|mxc://a/b'),
          ),
        );
        for (final tag in ['<code', '<img', '<pre']) {
          expect(
            RegExp(tag).allMatches(restored).length,
            RegExp(tag).allMatches(s).length,
            reason: '$tag in $s',
          );
        }
      }
    });

    test('inserts the spaces the engine drops around placeholders', () {
      final restored = restoreHtml(
        'Hi<kbd data-hc="0">Bob</kbd>, merci<kbd data-hc="1">https://x.org</kbd>thank you',
        ['<a href="https://matrix.to/#/@bob:x.org">Bob</a>', 'https://x.org'],
      );
      expect(restored, contains('Hi <a'));
      expect(restored, contains('merci https://x.org thank you'));
    });

    test('appends placeholders the engine lost', () {
      final restored = restoreHtml('Hello', ['<a href="https://x.org">x</a>']);
      expect(restored, 'Hello <a href="https://x.org">x</a>');
    });

    test('plain text is escaped and keeps its line breaks', () {
      expect(plainToHtml('a < b\nc & d'), 'a &lt; b<br>c &amp; d');
    });
  });
}

void refineTests() {
  group('refineSpans', () {
    test('moves a drifted tag onto the separately translated span', () {
      final prepared = prepareHtml(
        'Salut <a href="https://example.com/g">ce guide</a>, '
        '<strong>merci beaucoup</strong>',
      );
      expect(prepared.spans.map((s) => s.text), ['ce guide', 'merci beaucoup']);
      final out = refineSpans(
        'Hi <a href="https://example.com/g" data-hs="0">at this guide</a>, '
        '<strong data-hs="1">thank you very</strong> much',
        prepared.spans,
        ['this guide', 'thank you very much'],
      );
      expect(
        out,
        'Hi at <a href="https://example.com/g">this guide</a>, '
        '<strong>thank you very much</strong>',
      );
    });

    test('keeps the engine placement when the span translation is absent', () {
      final prepared = prepareHtml('Un <em>exemple</em> simple');
      expect(
        refineSpans('An <em data-hs="0">example</em> simple', prepared.spans, [
          'completely different',
        ]),
        'An <em>example</em> simple',
      );
    });

    test('merges a span the engine split into several tags', () {
      final prepared = prepareHtml('Dis <strong>merci beaucoup</strong>');
      expect(
        refineSpans(
          'Say <strong data-hs="0">thank</strong> <strong data-hs="0">you</strong>',
          prepared.spans,
          ['thank you'],
        ),
        'Say <strong>thank you</strong>',
      );
    });

    test('restores a link the engine dropped', () {
      final prepared = prepareHtml(
        'Lis <a href="https://e.com/x">ce guide</a>',
      );
      expect(
        refineSpans('Read this guide', prepared.spans, ['this guide']),
        'Read <a href="https://e.com/x">this guide</a>',
      );
    });
  });
}
