// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:fluffychat/utils/problem_report/lag_stats.dart';
import 'package:fluffychat/utils/problem_report/log_buffer.dart';
import 'package:fluffychat/utils/problem_report/problem_report.dart';
import 'package:fluffychat/utils/problem_report/redactor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

const secrets = [
  'matrix.canary.example',
  'canary.example',
  '@mallory:canary.example',
  '!roomcanary:canary.example',
  'Canary Room Name',
  'syt_canary_token_0123456789abcdef',
  'launch codes are 1234',
];

Redactor redactor() => Redactor(
  known: [
    (value: 'matrix.canary.example', kind: RedactKind.server),
    (value: 'canary.example', kind: RedactKind.server),
    (value: 'Canary Room Name', kind: RedactKind.name),
    (value: 'syt_canary_token_0123456789abcdef', kind: RedactKind.token),
    (value: 'launch codes are 1234', kind: RedactKind.text),
  ],
);

void main() {
  final now = DateTime(2026, 12, 10, 12);

  test('ring buffer is bounded and windowed', () {
    final ring = LogRing.instance..clear();
    for (var i = 0; i < LogRing.capacity + 500; i++) {
      ring.add(
        LogEvent('line $i'),
        at: now.subtract(Duration(seconds: 2000 - i)),
      );
    }
    expect(ring.length, LogRing.capacity);
    final recent = ring.since(const Duration(minutes: 1), now: now);
    expect(recent.length, lessThanOrEqualTo(61));
    expect(recent.first.event.title, startsWith('line '));
    ring.clear();
  });

  test('log formatting redacts, collapses repeats and drops verbose', () {
    final r = redactor();
    final lines = ProblemReportBuilder.formatLogs(
      [
        TimedLog(
          now,
          LogEvent(
            'GET https://matrix.canary.example/_matrix/client/v3/sync -> 200',
            level: Level.info,
          ),
        ),
        TimedLog(now, LogEvent('same', level: Level.warning)),
        TimedLog(now, LogEvent('same', level: Level.warning)),
        TimedLog(now, LogEvent('very verbose', level: Level.verbose)),
        TimedLog(
          now,
          LogEvent(
            'Send failed',
            level: Level.error,
            exception: Exception('M_FORBIDDEN for @mallory:canary.example'),
            stackTrace: StackTrace.fromString(
              '#0 f (package:matrix/src/room.dart:10:1)\n#1 g (file:///home/mallory/x.dart:3:3)',
            ),
          ),
        ),
      ],
      r,
      now: now,
    );
    final text = lines.join('\n');
    expect(text, contains('/_matrix/client/v3/sync'));
    expect(text, contains('(x2)'));
    expect(text, isNot(contains('verbose')));
    expect(text, contains('package:matrix/src/room.dart:10'));
    expect(text, isNot(contains('mallory')));
    expect(text, isNot(contains('canary')));
  });

  test('log count is capped to the most recent lines', () {
    final lines = ProblemReportBuilder.formatLogs(
      [
        for (var i = 0; i < 1000; i++)
          TimedLog(now, LogEvent('line number $i')),
      ],
      redactor(),
      now: now,
    );
    expect(lines, hasLength(ProblemReportBuilder.maxLogLines));
    expect(lines.last, contains('line number 999'));
  });

  ProblemReport build({bool lag = true}) => ProblemReportBuilder.build(
    kind: lag ? ReportKind.lag : ReportKind.bug,
    clients: const [],
    redactor: redactor(),
    now: now,
    deviceInfo: {
      'app_version': '2.11.6',
      'model': 'Pixel 8',
      'screen': {'logical_width': 412},
    },
    settings: {'render_html': true},
    description:
        'Opening Canary Room Name is slow, @mallory:canary.example says launch codes are 1234',
    logs: [
      TimedLog(
        now,
        LogEvent(
          'Token syt_canary_token_0123456789abcdef used on matrix.canary.example',
        ),
      ),
    ],
    capture: !lag
        ? null
        : LagCapture(
            startUs: 0,
            endUs: 5000000,
            refreshRateHz: 60,
            frames: [
              const FrameSample(
                vsyncStartUs: 1000000,
                rasterFinishUs: 1150000,
                buildUs: 120000,
                rasterUs: 20000,
                totalUs: 150000,
                vsyncOverheadUs: 100,
              ),
            ],
            routes: const [RouteChange(0, '/rooms/!roomcanary:canary.example')],
            spans: const [OpSpan('room.open', 900000, 1200000)],
          ),
  );

  test('report JSON and Markdown contain no canary strings', () {
    final report = build();
    final json = report.exportJson();
    final md = report.exportMarkdown();
    final summary = report.summaryMarkdown();
    for (final out in [json, md, summary]) {
      for (final secret in secrets) {
        expect(out, isNot(contains(secret)), reason: secret);
      }
      expect(out.toLowerCase(), isNot(contains('mallory')));
    }
    final parsed = jsonDecode(json) as Map<String, Object?>;
    expect(parsed['schema'], 1);
    expect(parsed['kind'], 'lag');
    expect(parsed.containsKey('lag'), isTrue);
    expect(json, contains('/rooms/:id'));
    expect(json, contains('room.open'));
  });

  test('excluded sections disappear from every output', () {
    final report = build();
    report.section(SectionId.logs)!.included = false;
    report.section(SectionId.description)!.included = false;
    expect(report.exportJson(), isNot(contains('"logs"')));
    expect(report.exportMarkdown(), isNot(contains('Recent logs')));
  });

  test('user edits are redacted again on export', () {
    final report = build();
    report.section(SectionId.logs)!.text = 'edited: @mallory:canary.example';
    report.title = 'Problem on canary.example';
    final json = report.exportJson();
    expect(json, isNot(contains('mallory')));
    expect(json, isNot(contains('canary.example')));
  });

  test('summary is compact enough for a URL', () {
    expect(build().summaryMarkdown().length, lessThan(2500));
  });

  test('bug reports carry no lag section', () {
    final json = jsonDecode(build(lag: false).exportJson()) as Map;
    expect(json.containsKey('lag'), isFalse);
  });
}
