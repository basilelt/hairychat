// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

enum RedactKind {
  user,
  room,
  alias,
  event,
  server,
  device,
  name,
  token,
  secret,
  url,
  mxc,
  email,
  phone,
  ip,
  path,
  file,
  text,
}

typedef KnownSecret = ({String value, RedactKind kind});

/// Replaces confidential data with stable placeholders such as `<user#1>`.
/// One instance per report keeps numbering consistent across every section.
class Redactor {
  static const maxLineLength = 400;
  static const maxStackFrames = 12;

  final Map<RedactKind, Map<String, int>> _seen = {};
  final List<KnownSecret> _known = [];
  RegExp? _knownLong;
  RegExp? _knownShort;
  Map<String, RedactKind> _knownKinds = {};

  Redactor({Iterable<KnownSecret> known = const []}) {
    addKnown(known);
  }

  int get placeholderCount =>
      _seen.values.fold(0, (sum, values) => sum + values.length);

  Map<String, int> get placeholderCounts => {
    for (final e in _seen.entries)
      if (e.value.isNotEmpty) e.key.name: e.value.length,
  };

  void addKnown(Iterable<KnownSecret> secrets) {
    for (final secret in secrets) {
      final value = secret.value.trim();
      if (value.length < 2) continue;
      _known.add((value: value, kind: secret.kind));
      final encoded = Uri.encodeComponent(value);
      if (encoded != value) _known.add((value: encoded, kind: secret.kind));
    }
    _rebuildKnown();
  }

  void _rebuildKnown() {
    final unique = <String, RedactKind>{};
    for (final k in _known) {
      unique.putIfAbsent(k.value.toLowerCase(), () => k.kind);
    }
    _knownKinds = unique;
    final values = unique.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    final long = values.where((v) => v.length >= 4).map(RegExp.escape);
    final short = values.where((v) => v.length < 4).map(RegExp.escape);
    _knownLong = long.isEmpty
        ? null
        : RegExp(long.join('|'), caseSensitive: false, unicode: true);
    _knownShort = short.isEmpty
        ? null
        : RegExp(
            r'(?<![\p{L}\p{N}_])(?:' + short.join('|') + r')(?![\p{L}\p{N}_])',
            caseSensitive: false,
            unicode: true,
          );
  }

  String placeholder(RedactKind kind, String value) {
    final map = _seen.putIfAbsent(kind, () => {});
    final n = map.putIfAbsent(value.toLowerCase(), () => map.length + 1);
    return '<${kind.name}#$n>';
  }

  static final _url = RegExp(
    r'''(?<![\w])[a-zA-Z][a-zA-Z0-9+.\-]{1,15}://[^\s"'<>\\)\]}]+''',
  );
  static final _bareMatrixUrl = RegExp(
    r'''[\w.\-]+\.[a-zA-Z]{2,}(?::\d+)?/_matrix[^\s"'<>\\)\]}]*''',
  );
  static final _wwwUrl = RegExp(r'''\bwww\.[^\s"'<>\\)\]}]+''');
  static final _bearer = RegExp(
    r'\b(Bearer|Basic)\s+[A-Za-z0-9._~+/=\-]{6,}',
    caseSensitive: false,
  );
  static final _secretKeyValue = RegExp(
    r'''(["']?)\b((?:access_?token|refresh_?token|id_?token|auth_?token|token|password|passphrase|pass_?word|pin|secret|api_?key|private_?key|recovery_?key|session_?(?:key|id)|sender_?key|device_?(?:id|key)|pickle|signature|authorization|login_?token|client_?secret|p256dh|auth|endpoint|pushkey|push_?key|gateway_?url|ed25519|curve25519|identity_?key|fingerprint)[A-Za-z0-9_\-]*)\1(\s*[:=]\s*)(?!<[a-z]+#\d)(?:"[^"]*"|'[^']*'|[^\s,;}\]&]+)''',
    caseSensitive: false,
  );
  static final _textKeyValue = RegExp(
    r'''(["']?)\b(formatted_body|body|topic|displayname|display_name|avatar_url|room_name|name|alias|canonical_alias|reason|filename|file_name|url)\1(\s*[:=]\s*)(?!<[a-z]+#\d)(?:"(?:[^"\\]|\\.)*"|'[^']*'|[^\n]*)''',
    caseSensitive: false,
  );
  static final _userId = RegExp(
    r'(?:@|%40)[A-Za-z0-9._=\-/+]+(?::|%3[Aa])[A-Za-z0-9.\-]+(?:(?::|%3[Aa])\d{1,5})?',
  );
  static final _roomId = RegExp(
    r'(?:!|%21)(?:[A-Za-z0-9._=\-]+(?::|%3[Aa])[A-Za-z0-9.\-]+(?:(?::|%3[Aa])\d{1,5})?|[A-Za-z0-9_\-]{20,})',
  );
  static final _alias = RegExp(
    r'(?:#|%23)[A-Za-z0-9._=\-/+]+(?::|%3[Aa])[A-Za-z0-9.\-]+(?:(?::|%3[Aa])\d{1,5})?',
  );
  static final _eventId = RegExp(
    r'(?:\$|%24)(?:[A-Za-z0-9_+/=\-]{20,}|[A-Za-z0-9_+/=\-]+(?::|%3[Aa])[A-Za-z0-9.\-]+)',
  );
  static final _email = RegExp(
    r'\b[A-Za-z0-9._%+\-]+@[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)+\b',
  );
  static final _ipv4 = RegExp(
    r'(?<![\w.])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?::\d{1,5})?(?![\w.]*\w)',
  );
  static final _ipv6 = RegExp(
    r'(?<![\w:.])\[?(?:[0-9A-Fa-f]{0,4}:){2,7}[0-9A-Fa-f]{0,4}\]?(?![\w:])',
  );
  static final _phone = RegExp(
    r'(?<![\w+])(?:\+\d[\d\s().\-]{6,}\d|0\d(?:[\s.\-]?\d{2}){4}|\(?\d{3}\)?[\s.\-]\d{3}[\s.\-]\d{4})(?![\w])',
  );
  static final _hostname = RegExp(
    r'\b(?:[A-Za-z0-9\-]+\.)+(?:com|org|net|io|im|eu|fr|de|uk|us|ch|app|dev|xyz|cloud|tech|online|site|nl|be|es|ru|se|dk|pl|cz|ca|jp|cn|au|nz|tv|lan)(?::\d{1,5})?\b',
    caseSensitive: false,
  );
  static final _localhost = RegExp(
    r'\blocalhost(?::\d{1,5})?\b',
    caseSensitive: false,
  );
  static final _path = RegExp(
    r'''(?<![\w:/.])/(?:home|Users|data|storage|sdcard|var|tmp|private|mnt|opt|root|run|proc|system|cache|app|media)/[^\s,;)"'<>]+|\b[A-Za-z]:\\[^\s,;)"'<>]+''',
  );
  static final _quotedFile = RegExp(
    r'''(["'])[^"'\n]+\.(?:jpe?g|png|gif|webp|heic|heif|avif|jxl|bmp|svg|pdf|docx?|xlsx?|pptx?|odt|txt|rtf|zip|rar|7z|tar|gz|mp3|m4a|aac|ogg|opus|wav|flac|mp4|mov|mkv|webm|avi|apk|csv|json|enc|db|sqlite)\1''',
    caseSensitive: false,
  );
  static final _file = RegExp(
    r'(?<![\w/:])[\w\-.()+%]+\.(?:jpe?g|png|gif|webp|heic|heif|avif|jxl|bmp|svg|pdf|docx?|xlsx?|pptx?|odt|txt|rtf|zip|rar|7z|tar|gz|mp3|m4a|aac|ogg|opus|wav|flac|mp4|mov|mkv|webm|avi|apk|csv|json|enc|db|sqlite)\b',
    caseSensitive: false,
  );
  static final _longToken = RegExp(r'(?<![\w+/=\-])[A-Za-z0-9_+=\-]{24,}');
  static final _prefixedToken = RegExp(
    r'\b(?:syt|mct|mat|mar|sk|pk|ghp|gho|ghs|github_pat|xox[abprs]|eyJ)[A-Za-z0-9_\-.]{8,}',
  );
  static final _quotedProse = RegExp(
    r'''"[^"\n]*\s[^"\n]*\s[^"\n]*"|(?<![\w])'[^'\n]*\s[^'\n]*\s[^'\n]*'(?!\w)''',
  );
  static final _errcode = RegExp(r'''errcode["']?\s*[:=]\s*["']?(M_[A-Z_]+)''');
  static final _stackFrame = RegExp(
    r'((?:package:[\w.\-]+/[^\s):]+|dart:[\w\-]+(?:/[^\s):]+)?)):(\d+)',
  );

  static const knownPayloadKeys = {
    'type',
    'msgtype',
    'content',
    'room_id',
    'sender',
    'event_id',
    'origin_server_ts',
    'status',
    'errcode',
    'error',
    'next_batch',
    'since',
    'limit',
    'state_key',
    'unsigned',
    'rooms',
    'join',
    'invite',
    'leave',
    'timeline',
    'state',
    'events',
    'ephemeral',
    'account_data',
    'to_device',
    'device_lists',
    'presence',
    'ev',
    'algorithm',
    'ciphertext',
    'session_id',
    'device_id',
    'retry_after_ms',
    'membership',
    'prev_batch',
    'limited',
    'chunk',
    'body',
    'format',
    'formatted_body',
    'info',
    'url',
    'name',
    'topic',
    'displayname',
    'avatar_url',
    'm.relates_to',
    'rel_type',
    'm.new_content',
    'm.mentions',
    'user_ids',
    'filter',
    'timeout',
    'full_state',
    'set_presence',
  };

  static const _structuralKeepKeys = {'errcode', 'status', 'retry_after_ms'};

  String redact(String input, {int? maxLength}) {
    if (input.isEmpty) return input;
    var s = input;
    s = _urls(s);
    s = _sigils(s);
    s = _dictionary(s);
    s = _payloads(s);
    s = _secrets(s);
    s = _quotedText(s);
    s = redactLeaf(s);
    return _truncate(s, maxLength ?? maxLineLength);
  }

  /// Idempotent subset of [redact] that never reshapes JSON or Markdown,
  /// so it is safe to run again over a finished report.
  String redactLeaf(String input) {
    var s = _sigils(input);
    s = _dictionary(s);
    s = _simple(s, _email, RedactKind.email);
    s = _simple(s, _prefixedToken, RedactKind.token);
    s = _ips(s);
    s = _simple(s, _phone, RedactKind.phone);
    s = _simple(s, _path, RedactKind.path);
    s = _simple(s, _quotedFile, RedactKind.file);
    s = _simple(s, _file, RedactKind.file);
    s = _simple(s, _hostname, RedactKind.server);
    s = _simple(s, _localhost, RedactKind.server);
    s = _longTokens(s);
    return s;
  }

  String _truncate(String s, int max) {
    if (s.length <= max) return s;
    return '${s.substring(0, max)}…<+${s.length - max} chars>';
  }

  String _simple(String s, RegExp pattern, RedactKind kind) =>
      s.replaceAllMapped(pattern, (m) => placeholder(kind, m[0]!));

  static final _placeholder = RegExp(r'<[a-z]+#\d+(?: [^>]*)?>');

  String _dictionary(String s) {
    if (_knownLong == null && _knownShort == null) return s;
    return s.splitMapJoin(
      _placeholder,
      onMatch: (m) => m[0]!,
      onNonMatch: _dictionarySegment,
    );
  }

  String _dictionarySegment(String s) {
    if (_knownLong != null) {
      s = s.replaceAllMapped(
        _knownLong!,
        (m) => placeholder(
          _knownKinds[m[0]!.toLowerCase()] ?? RedactKind.name,
          m[0]!,
        ),
      );
    }
    if (_knownShort != null) {
      s = s.replaceAllMapped(
        _knownShort!,
        (m) => placeholder(
          _knownKinds[m[0]!.toLowerCase()] ?? RedactKind.name,
          m[0]!,
        ),
      );
    }
    return s;
  }

  String _urls(String s) {
    String repl(Match m) {
      var raw = m[0]!;
      var tail = '';
      final trailing = RegExp(r'[.,;:!?]+$').firstMatch(raw);
      if (trailing != null) {
        tail = trailing[0]!;
        raw = raw.substring(0, trailing.start);
      }
      final lower = raw.toLowerCase();
      if (lower.startsWith('mxc://')) {
        return placeholder(RedactKind.mxc, raw) + tail;
      }
      final endpoint = _matrixEndpoint(raw);
      final ph = placeholder(RedactKind.url, raw);
      return (endpoint == null
              ? ph
              : '${ph.substring(0, ph.length - 1)} $endpoint>') +
          tail;
    }

    s = s.replaceAllMapped(_url, repl);
    s = s.replaceAllMapped(_bareMatrixUrl, repl);
    return s.replaceAllMapped(_wwwUrl, repl);
  }

  static const _endpointWords = {
    '_matrix',
    'client',
    'media',
    'federation',
    'key',
    'push',
    'identity',
    'r0',
    'v1',
    'v2',
    'v3',
    'v4',
    'unstable',
    'rooms',
    'send',
    'state',
    'messages',
    'event',
    'sync',
    'keys',
    'upload',
    'query',
    'claim',
    'changes',
    'download',
    'thumbnail',
    'config',
    'preview_url',
    'login',
    'logout',
    'register',
    'whoami',
    'joined_rooms',
    'pushers',
    'set',
    'pushrules',
    'devices',
    'account_data',
    'user',
    'filter',
    'versions',
    'capabilities',
    'profile',
    'join',
    'leave',
    'members',
    'context',
    'receipt',
    'typing',
    'read_markers',
    'redact',
    'relations',
    'sendToDevice',
    'createRoom',
    'publicRooms',
    'directory',
    'room',
    'voip',
    'turnServer',
    'notifications',
    'delete_devices',
    'presence',
    'status',
    'invite',
    'kick',
    'ban',
    'forget',
    'initialSync',
    'search',
    'user_directory',
    'well-known',
    'matrix',
    'hierarchy',
    'summary',
    'rtc',
    'transports',
    'refresh',
    'sso',
    'redirect',
    'auth',
    'm.room.message',
    'm.room.encrypted',
    'm.room.member',
    'm.room.name',
    'm.room.topic',
    'm.room.avatar',
    'm.room.create',
    'm.room.power_levels',
    'm.room.join_rules',
    'm.room.redaction',
    'm.reaction',
    'm.sticker',
    'm.fully_read',
    'm.read',
    'm.push_rules',
    'm.direct',
    'm.space.child',
    'm.space.parent',
  };

  String? _matrixEndpoint(String url) {
    final i = url.indexOf('/_matrix/');
    if (i < 0) return null;
    var path = url.substring(i + 1);
    final cut = path.indexOf(RegExp(r'[?#]'));
    if (cut >= 0) path = path.substring(0, cut);
    final parts = path
        .split('/')
        .where((p) => p.isNotEmpty)
        .map((p) => _endpointWords.contains(p) ? p : ':p');
    return '/${parts.join('/')}';
  }

  String _secrets(String s) {
    s = s.replaceAllMapped(
      _bearer,
      (m) => '${m[1]} ${placeholder(RedactKind.token, m[0]!)}',
    );
    s = s.replaceAllMapped(_secretKeyValue, (m) {
      final key = m[2]!;
      final q = m[1]!;
      return '$q$key$q${m[3]}${placeholder(RedactKind.secret, m[0]!)}';
    });
    s = s.replaceAllMapped(_textKeyValue, (m) {
      final q = m[1]!;
      return '$q${m[2]}$q${m[3]}${placeholder(RedactKind.text, m[0]!)}';
    });
    return s;
  }

  String _sigils(String s) {
    s = _simple(s, _alias, RedactKind.alias);
    s = _simple(s, _userId, RedactKind.user);
    s = _simple(s, _roomId, RedactKind.room);
    s = _simple(s, _eventId, RedactKind.event);
    return s;
  }

  String _ips(String s) {
    s = _simple(s, _ipv4, RedactKind.ip);
    return s.replaceAllMapped(_ipv6, (m) {
      final v = m[0]!;
      final colons = ':'.allMatches(v).length;
      if (!v.contains('::') && colons < 5) return v;
      return placeholder(RedactKind.ip, v);
    });
  }

  String _longTokens(String s) => s.replaceAllMapped(_longToken, (m) {
    final v = m[0]!;
    final hasDigit = v.contains(RegExp(r'\d'));
    final hasLetter = v.contains(RegExp(r'[A-Za-z]'));
    if (!hasDigit || !hasLetter) return v;
    return placeholder(RedactKind.secret, v);
  });

  String _quotedText(String s) => s.replaceAllMapped(
    _quotedProse,
    (m) => placeholder(RedactKind.text, m[0]!),
  );

  /// Collapses `{...}` and `[...]` payloads (JSON or Dart `Map.toString()`)
  /// to key names only, since message content cannot be spotted by regex.
  String _payloads(String s) {
    final out = StringBuffer();
    var i = 0;
    while (i < s.length) {
      final c = s[i];
      if (c != '{') {
        out.write(c);
        i++;
        continue;
      }
      final end = _matchingBrace(s, i);
      if (end == null) {
        out.write(s.substring(i));
        break;
      }
      final inner = s.substring(i + 1, end);
      if (!RegExp(r'[:=]').hasMatch(inner) || _isPlaceholderOnly(inner)) {
        out.write(s.substring(i, end + 1));
      } else {
        out.write(_describePayload(inner));
      }
      i = end + 1;
    }
    return out.toString();
  }

  bool _isPlaceholderOnly(String inner) => RegExp(
    r'^\s*<[a-z]+#\d+(?: [^>]*)?>\s*$',
  ).hasMatch(inner.replaceAll(RegExp(r'\s'), ' '));

  int? _matchingBrace(String s, int start) {
    var depth = 0;
    final limit = (start + 6000).clamp(0, s.length);
    for (var i = start; i < limit; i++) {
      final c = s[i];
      if (c == '{') depth++;
      if (c == '}') {
        depth--;
        if (depth == 0) return i;
      }
    }
    return null;
  }

  String _describePayload(String inner) {
    final keys = <String>[];
    var other = 0;
    final keyPattern = RegExp(
      r'''(?:^|[{,]\s*)["']?([A-Za-z_][\w.]{0,40})["']?\s*:''',
    );
    for (final m in keyPattern.allMatches(inner)) {
      final key = m[1]!;
      if (knownPayloadKeys.contains(key)) {
        if (!keys.contains(key)) keys.add(key);
      } else {
        other++;
      }
    }
    final preserved = <String>[];
    final errcode = _errcode.firstMatch(inner);
    if (errcode != null) preserved.add('errcode=${errcode[1]}');
    for (final key in _structuralKeepKeys.where((k) => k != 'errcode')) {
      final m = RegExp('$key["\']?\\s*[:=]\\s*(\\d+)').firstMatch(inner);
      if (m != null) preserved.add('$key=${m[1]}');
    }
    final shown = keys.where((k) => k != 'errcode').take(8).join(',');
    final parts = [
      ...preserved,
      if (shown.isNotEmpty) shown,
      if (other > 0) '+$other other keys',
    ];
    return '{<payload ${parts.join(' ')}>}'.replaceAll('  ', ' ');
  }

  /// Keeps only `package:`/`dart:` file and line of each frame. Obfuscated,
  /// absolute-path or otherwise unparseable frames are dropped.
  String scrubStackTrace(Object? stack, {int maxFrames = maxStackFrames}) {
    if (stack == null) return '';
    final frames = <String>[];
    var dropped = 0;
    for (final line in stack.toString().split('\n')) {
      if (line.trim().isEmpty) continue;
      final m = _stackFrame.firstMatch(line);
      if (m == null) {
        dropped++;
        continue;
      }
      if (frames.length < maxFrames) frames.add('${m[1]}:${m[2]}');
    }
    if (dropped > 0 && frames.isEmpty) return '<$dropped frames omitted>';
    return frames.join('\n');
  }

  /// Describes an exception without leaking its message: type plus scrubbed,
  /// truncated text.
  String describeError(Object? error) {
    if (error == null) return '';
    return '${error.runtimeType}: ${redact(error.toString(), maxLength: 300)}';
  }

  static const _routeWords = {
    'rooms',
    'settings',
    'notifications',
    'style',
    'devices',
    'chat',
    'sources',
    'emotes',
    'addaccount',
    'sign_in',
    'sign_up',
    'login',
    'homeserver',
    'security',
    'password',
    'ignorelist',
    '3pid',
    'home',
    'logs',
    'configs',
    'archive',
    'newgroup',
    'newprivatechat',
    'invite',
    'search',
    'details',
    'encryption',
    'permissions',
    'access',
    'members',
    'report',
    'preview',
    'spaces',
    'emoji',
    'stickers',
    'bootstrap',
    'share',
    'about',
  };

  /// Turns a concrete location into a template: `/rooms/!x:s/details` becomes
  /// `/rooms/:id/details`. Prefer passing the router's own route template.
  String routeTemplate(String path) {
    final clean = path.split(RegExp(r'[?#]')).first;
    final parts = clean
        .split('/')
        .where((p) => p.isNotEmpty)
        .map((p) => p.startsWith(':') || _routeWords.contains(p) ? p : ':id');
    return '/${parts.join('/')}';
  }
}
