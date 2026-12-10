import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

const _marker = 'data-hc';

// The analyzer rejects \p{Extended_Pictographic}, which the VM supports.
final _atomic = RegExp(
  // ignore: valid_regexps
  r'https?://[^\s<>"]+|www\.[^\s<>"]+|[@#!+][A-Za-z0-9._=/+-]+:[A-Za-z0-9.-]+(?::\d+)?|[\w.+-]+@[\w-]+(?:\.[\w-]+)+|`[^`\n]+`|(?:\p{Extended_Pictographic}|\p{Regional_Indicator})(?:[\u{FE0F}\u{200D}\u{1F3FB}-\u{1F3FF}]|\p{Extended_Pictographic}|\p{Regional_Indicator})*|[0-9][0-9:.,/%-]*[0-9%]',
  unicode: true,
);

final _letters = RegExp(r'\p{L}', unicode: true);

const _spanMarker = 'data-hs';
const _formatTags = {'a', 'strong', 'b', 'em', 'i', 'u', 's', 'del', 'strike'};

class FormatSpan {
  const FormatSpan(this.tag, this.attributes, this.text);

  final String tag;
  final Map<Object, String> attributes;
  final String text;
}

class PreparedText {
  PreparedText(
    this.engineHtml,
    this.fragments,
    this.translatableLetters, [
    this.spans = const [],
  ]);

  final String engineHtml;
  final List<String> fragments;
  final int translatableLetters;
  final List<FormatSpan> spans;

  bool get isTranslatable => translatableLetters > 0;
}

PreparedText prepareHtml(String html) {
  final doc = html_parser.parseFragment(html);
  final fragments = <String>[];
  final spans = <FormatSpan>[];
  var letters = 0;

  Element placeholder(String originalHtml, String inner) {
    final index = fragments.length;
    fragments.add(originalHtml);
    final el = Element.tag('kbd')
      ..attributes[_marker] = '$index'
      ..append(Text(inner));
    return el;
  }

  bool isPill(Element e) {
    final href = e.attributes['href'] ?? '';
    return e.localName == 'a' &&
        (href.startsWith('https://matrix.to/#/') || href.startsWith('matrix:'));
  }

  bool linkLooksLikeUrl(Element e) {
    final text = e.text.trim();
    return e.localName == 'a' &&
        RegExp(r'^(https?://|www\.)\S+$').hasMatch(text);
  }

  void walk(Node node) {
    for (final child in List<Node>.of(node.nodes)) {
      if (child is Element) {
        final name = child.localName;
        if (name == 'mx-reply') {
          child.remove();
        } else if (name == 'pre') {
          final code = Element.tag('code')
            ..attributes[_marker] = '${fragments.length}';
          fragments.add(child.outerHtml);
          code.append(Text(child.text));
          final pre = Element.tag('pre')..append(code);
          child.replaceWith(pre);
        } else if (name == 'code' || name == 'kbd' || name == 'samp') {
          child.replaceWith(placeholder(child.outerHtml, child.text));
        } else if (name == 'img') {
          child.replaceWith(placeholder(child.outerHtml, ''));
        } else if (isPill(child) || linkLooksLikeUrl(child)) {
          child.replaceWith(placeholder(child.outerHtml, child.text));
        } else {
          if (_formatTags.contains(name) &&
              child.children.isEmpty &&
              child.text.trim().isNotEmpty) {
            child.attributes[_spanMarker] = '${spans.length}';
            spans.add(
              FormatSpan(name!, {
                for (final e in child.attributes.entries)
                  if (e.key != _spanMarker) e.key: e.value,
              }, child.text),
            );
          }
          walk(child);
        }
      } else if (child is Text) {
        final text = child.data;
        final nodes = <Node>[];
        var last = 0;
        for (final m in _atomic.allMatches(text)) {
          if (m.start > last) {
            final s = text.substring(last, m.start);
            letters += _letters.allMatches(s).length;
            nodes.add(Text(s));
          }
          final original = m.group(0)!;
          nodes.add(
            placeholder(
              original.replaceAll('&', '&amp;').replaceAll('<', '&lt;'),
              original,
            ),
          );
          last = m.end;
        }
        if (last == 0) {
          letters += _letters.allMatches(text).length;
        } else {
          if (last < text.length) {
            final s = text.substring(last);
            letters += _letters.allMatches(s).length;
            nodes.add(Text(s));
          }
          for (final n in nodes) {
            node.insertBefore(n, child);
          }
          child.remove();
        }
      }
    }
  }

  walk(doc);
  return PreparedText(_serialize(doc), fragments, letters, spans);
}

String _serialize(DocumentFragment doc) => doc.nodes
    .map(
      (n) => n is Element
          ? n.outerHtml
          : (n as Text).text
                .replaceAll('&', '&amp;')
                .replaceAll('<', '&lt;')
                .replaceAll('>', '&gt;'),
    )
    .join();

String restoreHtml(String translated, List<String> fragments) {
  final doc = html_parser.parseFragment(translated);
  final seen = <int>{};
  void walk(Node node) {
    for (final child in List<Node>.of(node.nodes)) {
      if (child is Element) {
        final index = int.tryParse(child.attributes[_marker] ?? '');
        if (index != null && index < fragments.length) {
          seen.add(index);
          final replacement = html_parser.parseFragment(fragments[index]);
          if (child.localName == 'code' && child.parent?.localName == 'pre') {
            child.parent!.replaceWith(replacement);
          } else {
            if (!fragments[index].startsWith('<img')) _separate(child);
            child.replaceWith(replacement);
          }
        } else {
          walk(child);
        }
      }
    }
  }

  walk(doc);
  final lost = [
    for (var i = 0; i < fragments.length; i++)
      if (!seen.contains(i)) fragments[i],
  ];
  final body = _serialize(doc);
  return lost.isEmpty ? body : '$body ${lost.join(' ')}';
}

final _wordChar = RegExp(r'[\p{L}\p{N}]', unicode: true);

void _separate(Element placeholder) {
  final siblings = placeholder.parentNode?.nodes ?? const <Node>[];
  final at = siblings.indexOf(placeholder);
  final before = at > 0 ? siblings[at - 1] : null;
  if (before is Text &&
      before.data.isNotEmpty &&
      _wordChar.hasMatch(before.data[before.data.length - 1])) {
    before.data = '${before.data} ';
  }
  final after = at >= 0 && at + 1 < siblings.length ? siblings[at + 1] : null;
  if (after is Text &&
      after.data.isNotEmpty &&
      _wordChar.hasMatch(after.data[0])) {
    after.data = ' ${after.data}';
  }
}

String plainToHtml(String text) {
  final escaped = text
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');
  return escaped.replaceAll('\r\n', '\n').replaceAll('\n', '<br>');
}

final _trailingPunctuation = RegExp(r'[\s.!?,;:…]+$');

String refineSpans(
  String translated,
  List<FormatSpan> spans,
  List<String> spanTranslations,
) {
  var doc = html_parser.parseFragment(translated);

  List<Text> textNodes() {
    final nodes = <Text>[];
    void collect(Node node) {
      for (final child in node.nodes) {
        if (child is Text) {
          nodes.add(child);
        } else if (child is Element && child.attributes[_marker] == null) {
          collect(child);
        }
      }
    }

    collect(doc);
    return nodes;
  }

  for (var i = 0; i < spans.length && i < spanTranslations.length; i++) {
    final wanted = spanTranslations[i]
        .replaceAll(_trailingPunctuation, '')
        .trim();
    if (wanted.isEmpty) continue;
    final snapshot = _serialize(doc);
    final existing = doc.querySelectorAll('[$_spanMarker="$i"]');
    var anchor = -1;
    if (existing.isNotEmpty) {
      final owned = _descendants(existing.first);
      var offset = 0;
      for (final n in textNodes()) {
        if (owned.contains(n)) {
          anchor = offset;
          break;
        }
        offset += n.data.length;
      }
      for (final element in existing) {
        final parent = element.parentNode!;
        for (final n in element.nodes.toList()) {
          parent.insertBefore(n, element);
        }
        element.remove();
        _mergeText(parent);
      }
    }
    final nodes = textNodes();
    final lower = wanted.toLowerCase();
    Text? hit;
    var at = -1;
    var bestDistance = 1 << 30;
    var position = 0;
    for (final n in nodes) {
      final data = n.data;
      final haystack = data.toLowerCase();
      if (haystack.length == data.length) {
        var from = 0;
        while (true) {
          final found = haystack.indexOf(lower, from);
          if (found < 0) break;
          final distance = anchor < 0 ? 0 : (position + found - anchor).abs();
          if (hit == null || distance < bestDistance) {
            hit = n;
            at = found;
            bestDistance = distance;
          }
          from = found + 1;
        }
      }
      position += data.length;
    }
    if (hit == null) {
      doc = html_parser.parseFragment(snapshot);
      continue;
    }
    final data = hit.data;
    final parent = hit.parentNode!;
    if (at > 0) parent.insertBefore(Text(data.substring(0, at)), hit);
    final wrapper = Element.tag(spans[i].tag)
      ..attributes.addAll(spans[i].attributes)
      ..append(Text(data.substring(at, at + wanted.length)));
    parent.insertBefore(wrapper, hit);
    if (at + wanted.length < data.length) {
      parent.insertBefore(Text(data.substring(at + wanted.length)), hit);
    }
    hit.remove();
  }
  for (final e in doc.querySelectorAll('[$_spanMarker]')) {
    e.attributes.remove(_spanMarker);
  }
  return _serialize(doc);
}

void _mergeText(Node parent) {
  final nodes = parent.nodes.toList();
  for (var i = nodes.length - 1; i > 0; i--) {
    final a = nodes[i - 1];
    final b = nodes[i];
    if (a is Text && b is Text) {
      a.data += b.data;
      b.remove();
    }
  }
}

Set<Node> _descendants(Node node) {
  final out = <Node>{};
  void walk(Node n) {
    for (final c in n.nodes) {
      out.add(c);
      walk(c);
    }
  }

  walk(node);
  return out;
}
