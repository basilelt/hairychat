// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../utils/fluffy_chat_tester.dart';
import 'harness.dart';

String stats(String name, List<FrameTiming> t) {
  if (t.isEmpty) return '[PERF] $name: no frames';
  double ms(Duration d) => d.inMicroseconds / 1000;
  final build = t.map((f) => ms(f.buildDuration)).toList()..sort();
  final raster = t.map((f) => ms(f.rasterDuration)).toList()..sort();
  final total = t.map((f) => ms(f.totalSpan)).toList()..sort();
  double p(List<double> l, double q) => l[((l.length - 1) * q).round()];
  final avg = total.reduce((a, b) => a + b) / total.length;
  final slow = total.where((x) => x > 16.7).length;
  return '[PERF] $name: frames=${t.length} build p50=${p(build, .5).toStringAsFixed(1)} '
      'p90=${p(build, .9).toStringAsFixed(1)} max=${build.last.toStringAsFixed(1)} | '
      'raster p50=${p(raster, .5).toStringAsFixed(1)} p90=${p(raster, .9).toStringAsFixed(1)} '
      'max=${raster.last.toStringAsFixed(1)} | total avg=${avg.toStringAsFixed(1)} '
      'p90=${p(total, .9).toStringAsFixed(1)} max=${total.last.toStringAsFixed(1)} | '
      'frames>16.7ms=$slow';
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Scroll a room of 30 GIFs and 10 videos', (widgetTester) async {
    final tester = await widgetTester.startFluffyChatTest();
    await tester.login();
    await tester.openRoom('Autoplay Perf');
    await widgetTester.pump(const Duration(seconds: 5));

    final scrollable = find.byType(Scrollable).evaluate().isEmpty
        ? null
        : find.byType(Scrollable).first;
    expect(scrollable, isNotNull);
    for (var run = 1; run <= 3; run++) {
      final frames = <FrameTiming>[];
      void cb(List<FrameTiming> t) => frames.addAll(t);
      SchedulerBinding.instance.addTimingsCallback(cb);
      for (var i = 0; i < 12; i++) {
        await widgetTester.fling(scrollable!, const Offset(0, 500), 1800);
        await widgetTester.pump(const Duration(milliseconds: 700));
      }
      for (var i = 0; i < 12; i++) {
        await widgetTester.fling(scrollable!, const Offset(0, -500), 1800);
        await widgetTester.pump(const Duration(milliseconds: 700));
      }
      SchedulerBinding.instance.removeTimingsCallback(cb);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      debugPrint(stats('run $run scroll frames', frames));
    }
  });
}
