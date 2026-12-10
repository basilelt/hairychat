// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'cpu_profiler.dart';

class PerfResult {
  final String name;
  final int wallMs;
  final int cpuMs;
  final int uiCpuMs;
  final int frames;
  final double buildP50;
  final double buildP90;
  final double buildP99;
  final double buildWorst;
  final int missed;

  PerfResult(
    this.name,
    this.wallMs,
    this.cpuMs,
    this.uiCpuMs,
    this.frames,
    this.buildP50,
    this.buildP90,
    this.buildP99,
    this.buildWorst,
    this.missed,
  );

  Map<String, Object> toJson() => {
    'name': name,
    'wall_ms': wallMs,
    'cpu_ms': cpuMs,
    'ui_thread_cpu_ms': uiCpuMs,
    'frames': frames,
    'build_p50_ms': buildP50,
    'build_p90_ms': buildP90,
    'build_p99_ms': buildP99,
    'build_worst_ms': buildWorst,
    'missed_build_frames': missed,
  };
}

({int total, int ui}) processCpuMs() {
  var total = 0;
  var ui = 0;
  try {
    final stat = File('/proc/self/stat').readAsStringSync();
    final fields = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
    total = (int.parse(fields[11]) + int.parse(fields[12])) * 10;
    for (final task in Directory('/proc/self/task').listSync()) {
      final comm = File('${task.path}/comm').readAsStringSync().trim();
      final stat = File('${task.path}/stat').readAsStringSync();
      final fields = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
      final ms = (int.parse(fields[11]) + int.parse(fields[12])) * 10;
      if (comm.endsWith('.ui') || task.path.endsWith('/$pid')) ui += ms;
    }
  } catch (_) {}
  return (total: total, ui: ui);
}

double _pct(List<double> sorted, double p) => sorted.isEmpty
    ? 0
    : sorted[((sorted.length - 1) * p).round().clamp(0, sorted.length - 1)];

final List<PerfResult> results = [];

Future<PerfResult> measure(
  IntegrationTestWidgetsFlutterBinding binding,
  String name,
  Future<void> Function() action,
) async {
  final timings = <FrameTiming>[];
  void callback(List<FrameTiming> t) => timings.addAll(t);
  binding.addTimingsCallback(callback);
  if (profiler.available) await profiler.clear();
  final cpu0 = processCpuMs();
  final startedAt = DateTime.now().toUtc();
  final sw = Stopwatch()..start();
  await action();
  sw.stop();
  final cpu1 = processCpuMs();
  final endedAt = DateTime.now().toUtc();
  await Future<void>.delayed(const Duration(milliseconds: 300));
  binding.removeTimingsCallback(callback);
  final build =
      timings.map((t) => t.buildDuration.inMicroseconds / 1000).toList()
        ..sort();
  final r = PerfResult(
    name,
    sw.elapsedMilliseconds,
    cpu1.total - cpu0.total,
    cpu1.ui - cpu0.ui,
    timings.length,
    _pct(build, 0.5),
    _pct(build, 0.9),
    _pct(build, 0.99),
    build.isEmpty ? 0 : build.last,
    build.where((b) => b > 16.6).length,
  );
  results.add(r);
  if (profiler.available) {
    for (final l in [
      ...await profiler.timelineSummary(),
      ...await profiler.summary(),
    ]) {
      // ignore: avoid_print
      print('PERF_PROFILE $name $l');
    }
  }
  // ignore: avoid_print
  print(
    'PERF_MARK $name ${startedAt.toIso8601String()} ${endedAt.toIso8601String()}',
  );
  final line = jsonEncode(r.toJson());
  // ignore: avoid_print
  print('PERF_RESULT $line');
  return r;
}

void publishResults(IntegrationTestWidgetsFlutterBinding binding) {
  binding.reportData = {'results': results.map((r) => r.toJson()).toList()};
}

Future<void> realDelay(WidgetTester tester, Duration d) async {
  final end = DateTime.now().add(d);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 100));
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

Future<void> idle(IntegrationTestWidgetsFlutterBinding binding, Duration d) =>
    Future<void>.delayed(d);

String threadNames() {
  try {
    return Directory('/proc/self/task')
        .listSync()
        .map((t) => File('${t.path}/comm').readAsStringSync().trim())
        .toSet()
        .join(',');
  } catch (_) {
    return '';
  }
}
