// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:fluffychat/utils/problem_report/lag_stats.dart';
import 'package:fluffychat/utils/problem_report/log_buffer.dart';
import 'package:fluffychat/utils/problem_report/redactor.dart';
import 'package:matrix/matrix.dart';

enum ReportKind { bug, lag }

enum SectionId { description, app, account, lag, logs }

class ReportSection {
  final SectionId id;
  final String title;
  final Map<String, Object?>? data;
  String? text;
  bool included;

  ReportSection({
    required this.id,
    required this.title,
    this.data,
    this.text,
    this.included = true,
  });

  bool get editable => text != null;
}

class AccountCounts {
  final int accounts;
  final int rooms;
  final int spaces;
  final int directChats;
  final int encryptedRooms;
  final int invites;

  const AccountCounts({
    this.accounts = 0,
    this.rooms = 0,
    this.spaces = 0,
    this.directChats = 0,
    this.encryptedRooms = 0,
    this.invites = 0,
  });

  factory AccountCounts.of(Iterable<Client> clients) {
    var rooms = 0, spaces = 0, direct = 0, encrypted = 0, invites = 0;
    final logged = clients.where((c) => c.isLogged()).toList();
    for (final client in logged) {
      for (final room in client.rooms) {
        if (room.membership == Membership.invite) {
          invites++;
          continue;
        }
        if (room.isSpace) {
          spaces++;
          continue;
        }
        rooms++;
        if (room.isDirectChat) direct++;
        if (room.encrypted) encrypted++;
      }
    }
    return AccountCounts(
      accounts: logged.length,
      rooms: rooms,
      spaces: spaces,
      directChats: direct,
      encryptedRooms: encrypted,
      invites: invites,
    );
  }

  Map<String, Object?> toJson() => {
    'accounts': accounts,
    'rooms': rooms,
    'spaces': spaces,
    'direct_chats': directChats,
    'encrypted_rooms': encryptedRooms,
    'pending_invites': invites,
  };
}

/// Everything the user can preview, edit and share. All strings inside have
/// passed through [redactor]; exports run a final leaf pass as a safety net.
class ProblemReport {
  static const schema = 1;

  final ReportKind kind;
  final Redactor redactor;
  final List<ReportSection> sections;
  String title;

  ProblemReport({
    required this.kind,
    required this.redactor,
    required this.sections,
    required this.title,
  });

  ReportSection? section(SectionId id) =>
      sections.where((s) => s.id == id).firstOrNull;

  Iterable<ReportSection> get included => sections.where((s) => s.included);

  Map<String, Object?> toJson() {
    final json = <String, Object?>{
      'schema': schema,
      'kind': kind.name,
      'title': redactor.redactLeaf(title),
    };
    for (final s in included) {
      json[s.id.name] = switch (s.id) {
        SectionId.description => redactor.redactLeaf(s.text ?? ''),
        SectionId.logs =>
          redactor
              .redactLeaf(s.text ?? '')
              .split('\n')
              .where((l) => l.isNotEmpty)
              .toList(),
        _ => s.data,
      };
    }
    json['privacy'] = {
      'redaction_placeholders': redactor.placeholderCounts,
      'notes':
          'Message text, room and user names, Matrix IDs, server addresses, tokens, keys, URLs, IPs and file names are removed before this report is created.',
    };
    return json;
  }

  String exportJson() =>
      redactor.redactLeaf(const JsonEncoder.withIndent('  ').convert(toJson()));

  String exportMarkdown() => redactor.redactLeaf(_markdown(full: true));

  /// Compact text for the pre-filled issue form.
  String summaryMarkdown() => redactor.redactLeaf(_markdown(full: false));

  String sectionMarkdown(ReportSection s) =>
      redactor.redactLeaf(_renderSection(s, full: true));

  String _markdown({required bool full}) {
    final b = StringBuffer('# ${redactor.redactLeaf(title)}\n\n');
    for (final s in included) {
      if (!full && (s.id == SectionId.logs || s.id == SectionId.description)) {
        continue;
      }
      b.writeln(_renderSection(s, full: full));
    }
    return b.toString().trimRight();
  }

  String _renderSection(ReportSection s, {required bool full}) {
    final b = StringBuffer('## ${s.title}\n\n');
    switch (s.id) {
      case SectionId.description:
        b.writeln(
          s.text?.trim().isEmpty ?? true ? '_No description._' : s.text!.trim(),
        );
      case SectionId.logs:
        b.writeln('```');
        b.writeln(s.text?.trim() ?? '');
        b.writeln('```');
      case SectionId.app:
        _writeTable(b, s.data!);
      case SectionId.account:
        _writeTable(b, s.data!);
      case SectionId.lag:
        _writeLag(b, s.data!, full: full);
    }
    return b.toString();
  }

  static void _writeTable(
    StringBuffer b,
    Map<String, Object?> data, {
    String prefix = '',
  }) {
    for (final e in data.entries) {
      final v = e.value;
      if (v is Map<String, Object?>) {
        _writeTable(b, v, prefix: '$prefix${e.key}.');
      } else {
        b.writeln('- $prefix${e.key}: $v');
      }
    }
  }

  static void _writeLag(
    StringBuffer b,
    Map<String, Object?> lag, {
    required bool full,
  }) {
    final frames = lag['frames']! as Map<String, Object?>;
    final total = frames['total_ms']! as Map<String, Object?>;
    final build = frames['build_ms']! as Map<String, Object?>;
    final raster = frames['raster_ms']! as Map<String, Object?>;
    b.writeln(
      '- Recorded ${lag['recorded_ms']} ms at ${lag['refresh_rate_hz']} Hz '
      '(budget ${lag['frame_budget_ms']} ms), ${frames['count']} frames',
    );
    b.writeln(
      '- Frames over budget: ${frames['over_budget']}; '
      '>16 ms: ${frames['jank_over_16ms']}, >33 ms: ${frames['jank_over_33ms']}, '
      '>100 ms: ${frames['jank_over_100ms']}',
    );
    b.writeln(
      '- Total frame time p50/p90/p99/max: ${total['p50']}/${total['p90']}/${total['p99']}/${total['max']} ms',
    );
    b.writeln(
      '- Build p90/p99: ${build['p90']}/${build['p99']} ms; raster p90/p99: ${raster['p90']}/${raster['p99']} ms',
    );
    final worst = (lag['worst_frames']! as List).cast<Map<String, Object?>>();
    if (worst.isNotEmpty) {
      b.writeln('\nWorst frames:\n');
      for (final w in worst) {
        b.writeln(
          '- ${w['total_ms']} ms (build ${w['build_ms']}, raster ${w['raster_ms']}) '
          'at +${w['at_ms']} ms on `${w['route']}`'
          '${(w['operations']! as List).isEmpty ? '' : ' during ${(w['operations']! as List).join(', ')}'}',
        );
      }
    }
    final ops = (lag['operations']! as Map<String, Object?>).entries.toList();
    if (ops.isNotEmpty) {
      b.writeln('\nOperations:\n');
      for (final e in ops) {
        final o = e.value! as Map<String, Object?>;
        final d = o['duration_ms']! as Map<String, Object?>;
        b.writeln(
          '- `${e.key}` x${o['count']}: p50 ${d['p50']} ms, max ${d['max']} ms',
        );
      }
    }
    if (full) {
      final routes = (lag['routes']! as Map<String, Object?>).entries.toList();
      if (routes.isNotEmpty) {
        b.writeln('\nPer route:\n');
        for (final e in routes) {
          final r = e.value! as Map<String, Object?>;
          final d = r['total_ms']! as Map<String, Object?>;
          b.writeln(
            '- `${e.key}`: ${r['frames']} frames, ${r['jank_over_33ms']} over 33 ms, p90 ${d['p90']} ms',
          );
        }
      }
      final mem = lag['memory']! as Map<String, Object?>;
      if (mem.containsKey('rss_peak_mb')) {
        b.writeln(
          '\nMemory: start ${mem['rss_start_mb']} MB, end ${mem['rss_end_mb']} MB, peak ${mem['rss_peak_mb']} MB',
        );
      }
      final sync = lag['sync']! as Map<String, Object?>;
      b.writeln('Syncs during recording: ${sync['count']}');
      final o = lag['recording_overhead']! as Map<String, Object?>;
      b.writeln(
        'Recording overhead: ${o['percent_of_recording']}% '
        '(${o['timings_callback_total_ms']} ms in ${o['timings_callbacks']} timing callbacks, '
        '${o['trace_total_ms']} ms for ${o['trace_spans']} spans)',
      );
    }
  }
}

class ProblemReportBuilder {
  static const logWindow = Duration(minutes: 10);
  static const maxLogLines = 300;

  /// Words that must never appear in a report, taken from the live accounts.
  static List<KnownSecret> knownSecrets(Iterable<Client> clients) {
    final out = <KnownSecret>[];
    void add(String? value, RedactKind kind) {
      if (value != null && value.trim().isNotEmpty) {
        out.add((value: value, kind: kind));
      }
    }

    for (final client in clients) {
      final userId = client.userID;
      add(userId, RedactKind.user);
      if (userId != null) {
        add(userId.localpart, RedactKind.user);
        add(userId.domain, RedactKind.server);
      }
      final hs = client.homeserver;
      if (hs != null) {
        add(hs.host, RedactKind.server);
        add(hs.toString(), RedactKind.url);
      }
      add(client.accessToken, RedactKind.token);
      add(client.deviceID, RedactKind.device);
      add(client.deviceName, RedactKind.device);
      var count = 0;
      for (final room in client.rooms) {
        if (count++ > 800) break;
        add(room.id, RedactKind.room);
        add(room.name, RedactKind.name);
        add(room.getLocalizedDisplayname(), RedactKind.name);
        add(room.topic, RedactKind.text);
        add(room.canonicalAlias, RedactKind.alias);
        final preview = room.lastEvent?.body;
        if (preview != null && preview.length >= 4) {
          add(
            preview.length > 500 ? preview.substring(0, 500) : preview,
            RedactKind.text,
          );
        }
        final partner = room.directChatMatrixID;
        if (partner != null) {
          add(partner, RedactKind.user);
          add(partner.localpart, RedactKind.user);
          add(
            room.unsafeGetUserFromMemoryOrFallback(partner).displayName,
            RedactKind.name,
          );
        }
      }
      if (userId != null) {
        add(
          client.rooms.firstOrNull
              ?.unsafeGetUserFromMemoryOrFallback(userId)
              .displayName,
          RedactKind.name,
        );
      }
    }
    return out;
  }

  static List<String> formatLogs(
    Iterable<TimedLog> logs,
    Redactor redactor, {
    DateTime? now,
    int maxLines = maxLogLines,
  }) {
    final at = now ?? DateTime.now();
    const levels = {
      Level.wtf: 'F',
      Level.error: 'E',
      Level.warning: 'W',
      Level.info: 'I',
      Level.debug: 'D',
    };
    final lines = <String>[];
    String? previous;
    var repeats = 0;
    void flush() {
      if (repeats > 0 && lines.isNotEmpty) {
        lines[lines.length - 1] += ' (x${repeats + 1})';
      }
      repeats = 0;
    }

    for (final log in logs) {
      final level = levels[log.event.level];
      if (level == null) continue;
      final cap = log.event.level.index >= Level.debug.index
          ? 160
          : Redactor.maxLineLength;
      var line = redactor.redact(log.event.title, maxLength: cap);
      if (log.event.exception != null) {
        line += ' | ${redactor.describeError(log.event.exception)}';
      }
      final key = '$level$line';
      if (key == previous) {
        repeats++;
        continue;
      }
      flush();
      previous = key;
      final age = (at.difference(log.at).inMilliseconds / 100).round() / 10;
      lines.add('[-${age}s] $level $line');
      final stack = redactor.scrubStackTrace(
        log.event.stackTrace,
        maxFrames: 6,
      );
      if (stack.isNotEmpty) {
        lines.addAll(stack.split('\n').map((l) => '    at $l'));
      }
    }
    flush();
    return lines.length <= maxLines
        ? lines
        : lines.sublist(lines.length - maxLines);
  }

  static ProblemReport build({
    required ReportKind kind,
    required Iterable<Client> clients,
    required Map<String, Object?> deviceInfo,
    required Map<String, Object?> settings,
    LagCapture? capture,
    String description = '',
    Iterable<TimedLog> logs = const [],
    Redactor? redactor,
    DateTime? now,
  }) {
    final r = redactor ?? Redactor(known: knownSecrets(clients));
    final lag = capture == null ? null : summarizeLag(capture);
    if (lag != null) _templateRoutes(lag, r);
    final report = ProblemReport(
      kind: kind,
      redactor: r,
      title: kind == ReportKind.lag ? 'Lag report' : 'Bug report',
      sections: [
        ReportSection(
          id: SectionId.description,
          title: 'What happened',
          text: r.redact(description, maxLength: 2000),
        ),
        ReportSection(
          id: SectionId.app,
          title: 'App and device',
          data: {
            ..._scrubMap(deviceInfo, r),
            if (settings.isNotEmpty) 'settings': settings,
          },
        ),
        ReportSection(
          id: SectionId.account,
          title: 'Account sizes (counts only)',
          data: AccountCounts.of(clients).toJson(),
        ),
        if (lag != null)
          ReportSection(id: SectionId.lag, title: 'Lag recording', data: lag),
        ReportSection(
          id: SectionId.logs,
          title: 'Recent logs (redacted)',
          text: formatLogs(logs, r, now: now).join('\n'),
        ),
      ],
    );
    return report;
  }

  static Map<String, Object?> _scrubMap(Map<String, Object?> map, Redactor r) =>
      {
        for (final e in map.entries)
          e.key: e.value is String
              ? r.redact(e.value! as String, maxLength: 120)
              : e.value is Map<String, Object?>
              ? _scrubMap(e.value! as Map<String, Object?>, r)
              : e.value,
      };

  static void _templateRoutes(Map<String, Object?> lag, Redactor r) {
    String t(Object? route) =>
        route == 'unknown' ? 'unknown' : r.routeTemplate(route.toString());
    for (final w
        in (lag['worst_frames']! as List).cast<Map<String, Object?>>()) {
      w['route'] = t(w['route']);
    }
    final routes = lag['routes']! as Map<String, Object?>;
    final rewritten = <String, Object?>{};
    for (final e in routes.entries) {
      var key = t(e.key);
      while (rewritten.containsKey(key)) {
        key = '$key~';
      }
      rewritten[key] = e.value;
    }
    lag['routes'] = rewritten;
  }
}
