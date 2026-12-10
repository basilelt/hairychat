// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:collection';

import 'package:matrix/matrix.dart';

class TimedLog {
  final DateTime at;
  final LogEvent event;

  const TimedLog(this.at, this.event);
}

/// Fixed-size ring of the latest log events. Only stores references, nothing
/// is formatted or redacted until a report is built.
class LogRing {
  static final LogRing instance = LogRing._();

  static const capacity = 1500;
  static const sdkListCap = 3000;

  final Queue<TimedLog> _events = Queue();
  bool _installed = false;

  LogRing._();

  int get length => _events.length;

  void install() {
    if (_installed) return;
    _installed = true;
    final previous = Logs().onLog;
    Logs().onLog = (event) {
      previous?.call(event);
      add(event);
      final sdk = Logs().outputEvents;
      if (sdk.length > sdkListCap) {
        sdk.removeRange(0, sdk.length - sdkListCap ~/ 2);
      }
    };
  }

  void add(LogEvent event, {DateTime? at}) {
    _events.addLast(TimedLog(at ?? DateTime.now(), event));
    while (_events.length > capacity) {
      _events.removeFirst();
    }
  }

  void clear() => _events.clear();

  List<TimedLog> since(Duration window, {DateTime? now}) {
    final cutoff = (now ?? DateTime.now()).subtract(window);
    return _events.where((e) => !e.at.isBefore(cutoff)).toList();
  }
}
