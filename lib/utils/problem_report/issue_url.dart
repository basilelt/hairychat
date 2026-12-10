// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

abstract final class IssueUrl {
  /// GitHub rejects request lines above roughly 8 KB.
  static const maxLength = 7000;
  static const truncationNote = '\n…(truncated, see attached report file)';

  /// Builds a prefilled "new issue" link for an issue form template. Fields
  /// are shortened, longest first, until the encoded URL fits [limit].
  static Uri build({
    required Uri base,
    required String template,
    required String title,
    required Map<String, String> fields,
    int limit = maxLength,
  }) {
    final values = {...fields};
    var shortTitle = title;
    final origin = Uri(
      scheme: base.scheme,
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: base.path,
    );

    String render() {
      final params = {'template': template, 'title': shortTitle, ...values};
      final query = params.entries
          .map(
            (e) =>
                '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value)}',
          )
          .join('&');
      return '$origin?$query';
    }

    var url = render();
    for (var guard = 0; url.length > limit && guard < 500; guard++) {
      final candidates = values.entries.where((e) => e.value.isNotEmpty);
      if (candidates.isEmpty) {
        shortTitle = shortTitle.substring(0, shortTitle.length ~/ 2);
      } else {
        final longest = candidates.reduce(
          (a, b) =>
              Uri.encodeComponent(a.value).length >=
                  Uri.encodeComponent(b.value).length
              ? a
              : b,
        );
        var raw = longest.value;
        if (raw.endsWith(truncationNote)) {
          raw = raw.substring(0, raw.length - truncationNote.length);
        }
        final keep = (raw.length * 0.8).floor();
        values[longest.key] = keep < 20
            ? ''
            : _cutAtBoundary(raw, keep) + truncationNote;
      }
      url = render();
    }
    return Uri.parse(url);
  }

  static String _cutAtBoundary(String s, int keep) {
    var end = keep;
    if (end > 0 && end < s.length && _isHighSurrogate(s.codeUnitAt(end - 1))) {
      end--;
    }
    return s.substring(0, end).trimRight();
  }

  static bool _isHighSurrogate(int unit) => unit >= 0xD800 && unit <= 0xDBFF;
}
