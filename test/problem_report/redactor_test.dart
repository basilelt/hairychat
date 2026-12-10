// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/problem_report/redactor.dart';
import 'package:flutter_test/flutter_test.dart';

const event43 = r'$Zk3vJq0pXw9nTt2uYb7cLmR4sHeA1dGfKoPiNqWxEyU';
const session43 = '8xYzAbCdEf0123456789abcdefghijklmnopqrstuv';
const token = 'syt_testtesttesttest_000000';

Redactor redactor() => Redactor(
  known: const [
    (value: 'matrix.example.org', kind: RedactKind.server),
    (value: 'example.org', kind: RedactKind.server),
    (value: 'Super Secret Club', kind: RedactKind.name),
    (value: 'Alice Wonderland', kind: RedactKind.name),
    (value: 'ABCDEFGHIJ', kind: RedactKind.device),
    (value: 'Bob', kind: RedactKind.name),
  ],
);

void main() {
  group('Matrix identifiers', () {
    test('user, room, alias and event IDs', () {
      final r = redactor();
      final out = r.redact(
        'Failed to decrypt $event43 in !AbCdEfGhIj:example.org '
        'from @alice:example.org, alias #secret-club:example.org',
      );
      expect(out, isNot(contains('alice')));
      expect(out, isNot(contains('AbCdEfGhIj')));
      expect(out, isNot(contains('secret-club')));
      expect(out, isNot(contains(event43)));
      expect(out, contains('<user#1>'));
      expect(out, contains('<room#1>'));
      expect(out, contains('<alias#1>'));
      expect(out, contains('<event#1>'));
    });

    test('v12 room IDs without a server part', () {
      final out = redactor().redact(
        '!Zk3vJq0pXw9nTt2uYb7cLmR4sHeA1dGfKoPiNqWxEyU joined',
      );
      expect(out, '<room#1> joined');
    });

    test('percent-encoded IDs inside paths', () {
      final out = redactor().redact(
        'PUT /rooms/%21AbCdEfGhIj%3Aexample.org/send/m.room.message/42',
      );
      expect(out, isNot(contains('AbCdEfGhIj')));
      expect(out, isNot(contains('example.org')));
    });

    test('same ID gets the same placeholder, other IDs get new ones', () {
      final r = redactor();
      final out = r.redact(
        '@alice:example.org @bob:example.org @alice:example.org',
      );
      expect(out, '<user#1> <user#2> <user#1>');
    });

    test('user IDs with a port', () {
      final out = redactor().redact('@carol:chat.other.net:8448 left');
      expect(out, '<user#1> left');
    });
  });

  group('URLs', () {
    test('Matrix API URL keeps only the endpoint template', () {
      final out = redactor().redact(
        'GET https://matrix.example.org/_matrix/client/v3/rooms/!AbCdEfGhIj:example.org/messages?from=t123-456_789&dir=b -> 200',
      );
      expect(out, isNot(contains('example.org')));
      expect(out, isNot(contains('t123')));
      expect(out, contains('/_matrix/client/v3/rooms/:p/messages'));
      expect(out, endsWith('-> 200'));
    });

    test('unknown path segments in endpoints are generalised', () {
      final out = redactor().redact(
        'https://hs.tld.net/_matrix/media/v3/download/hs.tld.net/AbCdEfGh1234',
      );
      expect(out, isNot(contains('AbCdEfGh1234')));
      expect(out, contains('/_matrix/media/v3/download/:p/:p'));
    });

    test('non-Matrix URLs are fully replaced', () {
      final out = redactor().redact(
        'Opening https://ko-fi.com/post/some-private-slug?x=1, then done',
      );
      expect(
        out,
        '<url#1>, then done'.replaceFirst('<url#1>', out.split(',').first),
      );
      expect(out, startsWith('Opening <url#1>'));
      expect(out, isNot(contains('ko-fi')));
      expect(out, isNot(contains('slug')));
    });

    test('mxc URIs', () {
      final out = redactor().redact(
        'Unable to load mxc://example.org/AbCdEfGhIjKl',
      );
      expect(out, 'Unable to load <mxc#1>');
    });

    test('URL with credentials and token in query', () {
      final out = redactor().redact(
        'GET http://user:hunter2@198.51.100.5:8008/foo?access_token=$token',
      );
      expect(out, isNot(contains('hunter2')));
      expect(out, isNot(contains('198.51.100.5')));
      expect(out, isNot(contains(token)));
    });

    test('scheme-less Matrix URL', () {
      final out = redactor().redact(
        'error from hs.fancy.dev/_matrix/client/v3/sync',
      );
      expect(out, isNot(contains('fancy')));
    });

    test('custom scheme deep links', () {
      final out = redactor().redact(
        'Deep link io.github.basilelt.hairychat://chat/!AbCdEfGhIj:example.org',
      );
      expect(out, isNot(contains('AbCdEfGhIj')));
      expect(out, contains('<url#1>'));
    });
  });

  group('secrets', () {
    test('bearer tokens', () {
      final out = redactor().redact('Authorization: Bearer $token');
      expect(out, isNot(contains(token)));
    });

    test('syt_ tokens and long tokens standing alone', () {
      final out = redactor().redact('Got $token and $session43');
      expect(out, isNot(contains('syt_')));
      expect(out, isNot(contains(session43)));
    });

    test('JSON login response', () {
      final out = redactor().redact(
        '{"user_id":"@alice:example.org","access_token":"$token","refresh_token":"mat_abc123def456ghi789","device_id":"ABCDEFGHIJ","home_server":"example.org"}',
      );
      for (final secret in [
        token,
        'mat_abc',
        'ABCDEFGHIJ',
        'alice',
        'example.org',
      ]) {
        expect(out, isNot(contains(secret)));
      }
    });

    test('key=value pairs', () {
      final out = redactor().redact(
        'password=hunter2 passphrase: correct horse battery staple recovery_key=EsTc 1234',
      );
      expect(out, isNot(contains('hunter2')));
      expect(out, isNot(contains('correct')));
    });

    test('Dart map toString with pusher data', () {
      final out = redactor().redact(
        'Pusher: {app_id: io.github.basilelt.hairychat, pushkey: fcm:APA91bHkexampleexampleexample, data: {url: https://push.example.org/_matrix/push/v1/notify, format: event_id_only}}',
      );
      expect(out, isNot(contains('APA91')));
      expect(out, isNot(contains('push.example.org')));
      expect(out, startsWith('Pusher: '));
    });

    test('device ID from the dictionary and as stand-alone word', () {
      final out = redactor().redact('Device ABCDEFGHIJ verified, abcdefghij');
      expect(out, isNot(contains('ABCDEFGHIJ')));
      expect(out.toLowerCase(), isNot(contains('abcdefghij')));
    });

    test('olm session keys / curve25519 keys', () {
      final out = redactor().redact(
        'sender_key: 8xYzaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa curve25519:QRSTUVWXYZ=VeryLongKey1111111111aaaaaaaaaaaaa',
      );
      expect(out, isNot(contains('8xYz')));
      expect(out, isNot(contains('VeryLongKey')));
    });
  });

  group('structural scrubbing', () {
    test('message bodies in Dart maps are dropped, keys kept', () {
      final out = redactor().redact(
        'Sending {msgtype: m.text, body: my secret plan is to leave, format: org.matrix.custom.html}',
      );
      expect(out, isNot(contains('secret plan')));
      expect(out, isNot(contains('leave')));
      expect(out, contains('<payload'));
      expect(out, contains('msgtype'));
    });

    test('message bodies in JSON', () {
      final out = redactor().redact(
        '{"type":"m.room.message","content":{"msgtype":"m.text","body":"call me at midnight"},"sender":"@alice:example.org"}',
      );
      expect(out, isNot(contains('midnight')));
      expect(out, isNot(contains('alice')));
    });

    test('unquoted body outside braces', () {
      final out = redactor().redact('Event body: hello world, how are you');
      expect(out, isNot(contains('hello')));
      expect(out, isNot(contains('how are')));
    });

    test('room names, topics and display names', () {
      final out = redactor().redact(
        'Room name: Anything Goes topic: our secret hideout displayname: Zed Zeta',
      );
      expect(out, isNot(contains('Anything')));
      expect(out, isNot(contains('hideout')));
      expect(out, isNot(contains('Zed')));
    });

    test('errcode and status survive for debugging', () {
      final out = redactor().redact(
        'MatrixException: {"errcode":"M_LIMIT_EXCEEDED","error":"Too many requests for @alice:example.org","retry_after_ms":2000}',
      );
      expect(out, contains('M_LIMIT_EXCEEDED'));
      expect(out, contains('retry_after_ms=2000'));
      expect(out, isNot(contains('Too many')));
      expect(out, isNot(contains('alice')));
    });

    test('quoted prose is dropped', () {
      final out = redactor().redact('Typed "see you at the secret place" ok');
      expect(out, isNot(contains('secret place')));
    });

    test('long lines are truncated', () {
      final out = redactor().redact('x ' * 1000);
      expect(out.length, lessThan(500));
      expect(out, contains('chars>'));
    });

    test('exceptions keep type and scrubbed message only', () {
      final out = redactor().describeError(
        const FormatException('bad token for @alice:example.org'),
      );
      expect(out, startsWith('FormatException'));
      expect(out, isNot(contains('alice')));
    });
  });

  group('contact data, network and files', () {
    test('email addresses', () {
      final out = redactor().redact(
        'invite sent to jane.doe+x@mail.example.com',
      );
      expect(out, 'invite sent to <email#1>');
    });

    test('IPv4 with and without port', () {
      final out = redactor().redact(
        'SocketException: Connection refused, address = 192.0.2.20, port = 443; peer 203.0.113.7:8448',
      );
      expect(out, isNot(contains('192.0.2')));
      expect(out, isNot(contains('203.0.113.7')));
      expect(out, contains('port = 443'));
    });

    test('IPv6', () {
      final out = redactor().redact(
        'peer 2001:db8:85a3::8a2e:370:7334 and fe80::1ff:fe23:4567:890a',
      );
      expect(out, isNot(contains('2001')));
      expect(out, isNot(contains('fe80')));
    });

    test('timestamps and versions are left alone', () {
      const line =
          '2026-12-10 16:56:29 version 2.11.6+3580 at 12:30:45 build 1.2.3';
      expect(redactor().redact(line), line);
    });

    test('phone numbers', () {
      final out = redactor().redact(
        'call +33 6 12 34 56 78 or 06 12 34 56 78 or (415) 555-2671 or +1-415-555-2671',
      );
      expect(out, isNot(contains('12 34')));
      expect(out, isNot(contains('555')));
    });

    test('file names and paths', () {
      final out = redactor().redact(
        'Unable to open "IMG_2031 (1).jpg" and /data/user/0/io.github.basilelt.hairychat/cache/holiday-photo.png and C:\\Users\\jane\\Documents\\cv.pdf',
      );
      expect(out, isNot(contains('IMG_2031')));
      expect(out, isNot(contains('holiday')));
      expect(out, isNot(contains('jane')));
      expect(out, isNot(contains('cv.pdf')));
    });

    test('bare homeserver in text via dictionary', () {
      final out = redactor().redact(
        'Connecting to matrix.example.org failed (example.org)',
      );
      expect(out, isNot(contains('example.org')));
    });

    test('unknown hostnames', () {
      final out = redactor().redact(
        'lookup failed for chat.somewhere-else.net:8448',
      );
      expect(out, isNot(contains('somewhere')));
    });

    test('localhost with port', () {
      expect(
        redactor().redact('http client localhost:18609 down'),
        isNot(contains('18609')),
      );
    });
  });

  group('dictionary', () {
    test('replaces longest first and case-insensitively', () {
      final out = redactor().redact(
        'Joined super secret club and Super Secret Club!',
      );
      expect(out, isNot(contains('ecret')));
      expect(out, 'Joined <name#1> and <name#1>!');
    });

    test('short names only match whole words', () {
      final out = redactor().redact('Bob typed, Bobby did not, bob again');
      expect(out, contains('Bobby'));
      expect(out, isNot(contains('Bob typed')));
      expect(out, isNot(contains('bob again')));
    });

    test('percent-encoded dictionary entries', () {
      final out = redactor().redact('room Super%20Secret%20Club');
      expect(out, isNot(contains('Secret')));
    });

    test('regex metacharacters in dictionary values are literal', () {
      final r = Redactor(
        known: const [(value: 'a+b (c)?', kind: RedactKind.name)],
      );
      expect(r.redact('see a+b (c)? and aab c'), 'see <name#1> and aab c');
    });
  });

  group('stack traces', () {
    test('keeps only package/dart file and line', () {
      const stack = '''
#0      Client.sync (package:matrix/src/client.dart:1234:56)
#1      ChatListController.onChatTap (package:fluffychat/pages/chat_list/chat_list.dart:140:7)
#2      _rootRunUnary (dart:async/zone.dart:1407:47)
#3      main (file:///home/jane/dev/hairychat/lib/main.dart:10:3)
#4      abc.def (libapp.so+0x123456)
<asynchronous suspension>''';
      final out = redactor().scrubStackTrace(stack);
      expect(out, contains('package:matrix/src/client.dart:1234'));
      expect(
        out,
        contains('package:fluffychat/pages/chat_list/chat_list.dart:140'),
      );
      expect(out, contains('dart:async/zone.dart:1407'));
      expect(out, isNot(contains('jane')));
      expect(out, isNot(contains('Client.sync')));
      expect(out, isNot(contains('libapp')));
      expect(out, isNot(contains(':56')));
    });

    test('obfuscated traces collapse to a count', () {
      final out = redactor().scrubStackTrace(
        '#00 abs 00007f1 virt 1 _kDartIsolateSnapshotInstructions+0x1\n#01 abs 0000a2',
      );
      expect(out, '<2 frames omitted>');
    });

    test('frame count is capped', () {
      final stack = List.generate(
        50,
        (i) => '#$i f (package:a/b.dart:$i:1)',
      ).join('\n');
      expect(
        redactor().scrubStackTrace(stack).split('\n'),
        hasLength(Redactor.maxStackFrames),
      );
    });
  });

  group('routes', () {
    test('route templates never contain IDs', () {
      final r = redactor();
      expect(r.routeTemplate('/rooms/!AbCdEfGhIj:example.org'), '/rooms/:id');
      expect(
        r.routeTemplate('/rooms/!AbCdEfGhIj:example.org/details?x=1'),
        '/rooms/:id/details',
      );
      expect(r.routeTemplate('/rooms/settings/chat'), '/rooms/settings/chat');
      expect(r.routeTemplate('/rooms/:roomid'), '/rooms/:roomid');
      expect(
        r.routeTemplate('/rooms/newprivatechat#@bob:example.org'),
        '/rooms/newprivatechat',
      );
    });
  });

  group('properties', () {
    final lines = [
      'Sync: GET https://matrix.example.org/_matrix/client/v3/sync?since=s123_456&timeout=30000 -> 200',
      'Authorization: Bearer $token',
      'Sending {msgtype: m.text, body: secret plan}',
      'Failed to decrypt $event43 from @alice:example.org in !AbCdEfGhIj:example.org',
      'SocketException: address = 192.0.2.20 (OS Error: errno = 111)',
      'Opened Super Secret Club with Alice Wonderland',
      'Unable to load mxc://example.org/AbCdEfGh',
    ];

    test('redaction is idempotent and placeholders survive a second pass', () {
      final r = redactor();
      for (final line in lines) {
        final once = r.redact(line);
        expect(r.redact(once), once, reason: line);
      }
    });

    test('leaf pass leaves a redacted report untouched', () {
      final r = redactor();
      final text = lines.map(r.redact).join('\n');
      expect(r.redactLeaf(text), text);
    });

    test('leaf pass catches leaks in a finished document', () {
      final r = redactor();
      final out = r.redactLeaf(
        '{"note": "Alice Wonderland at @x:example.org"}',
      );
      expect(out, isNot(contains('Alice')));
      expect(out, isNot(contains('@x')));
      expect(out, startsWith('{"note":'));
    });

    test('placeholder counts are reported', () {
      final r = redactor();
      lines.map(r.redact).toList();
      expect(r.placeholderCount, greaterThan(5));
      expect(r.placeholderCounts, contains('user'));
    });

    test('plain log lines are not mangled', () {
      const plain = 'Welcome to HairyChat <3';
      expect(redactor().redact(plain), plain);
      const plain2 = 'Sync took 123 ms, 3 rooms updated';
      expect(redactor().redact(plain2), plain2);
    });
  });
}
