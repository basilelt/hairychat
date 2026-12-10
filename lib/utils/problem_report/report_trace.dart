// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:developer';

import 'package:fluffychat/utils/problem_report/lag_stats.dart';
import 'package:flutter/widgets.dart';

abstract interface class ReportTraceSink {
  void addSpan(OpSpan span, int bookkeepingUs);
}

/// Same clock as `FrameTiming.timestampInMicroseconds`.
int traceNow() => Timeline.now;

class TraceToken {
  final String name;
  final int startUs;

  const TraceToken(this.name, this.startUs);
}

/// Marks key operations. Costs one null check while no recording is running.
abstract final class ReportTrace {
  static ReportTraceSink? _sink;

  static bool get active => _sink != null;

  static void attach(ReportTraceSink? sink) {
    _sink = sink;
    if (sink == null) _named.clear();
  }

  static TraceToken? begin(String name) {
    if (_sink == null) return null;
    Timeline.instantSync('$name.begin');
    return TraceToken(name, Timeline.now);
  }

  static void end(TraceToken? token) {
    final sink = _sink;
    if (token == null || sink == null) return;
    final now = Timeline.now;
    Timeline.instantSync('${token.name}.end');
    sink.addSpan(OpSpan(token.name, token.startUs, now), Timeline.now - now);
  }

  static final Map<String, TraceToken> _named = {};

  /// Span that starts and ends in different places, such as a navigation.
  static void startNamed(String name) {
    final token = begin(name);
    if (token != null) _named[name] = token;
  }

  static void finishNamed(String name) => end(_named.remove(name));

  static void finishAfterFrame(String name) {
    if (!_named.containsKey(name)) return;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => finishNamed(name))
      ..ensureVisualUpdate();
  }

  static T measure<T>(String name, T Function() body) {
    final token = begin(name);
    if (token == null) return body();
    try {
      return body();
    } finally {
      end(token);
    }
  }
}
