// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui';

import 'package:fluffychat/utils/problem_report/lag_recorder.dart';
import 'package:fluffychat/utils/problem_report/lag_stats.dart';
import 'package:fluffychat/utils/problem_report/report_trace.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

FrameSample frame(int startMs, int totalMs, {int build = 2, int raster = 3}) =>
    FrameSample(
      vsyncStartUs: startMs * 1000,
      rasterFinishUs: (startMs + totalMs) * 1000,
      buildUs: build * 1000,
      rasterUs: raster * 1000,
      totalUs: totalMs * 1000,
      vsyncOverheadUs: 500,
    );

void main() {
  group('summarizeLag', () {
    final capture = LagCapture(
      startUs: 0,
      endUs: 10000000,
      refreshRateHz: 60,
      frames: [
        for (var i = 0; i < 90; i++) frame(i * 16, 8),
        frame(2000, 20, build: 18),
        frame(2100, 40, build: 35),
        frame(2200, 150, build: 20, raster: 120),
        frame(7000, 120),
      ],
      spans: const [
        OpSpan('space.switch', 1900000, 2300000),
        OpSpan('chat_list.build', 2050000, 2090000),
        OpSpan('picker.open', 6900000, 7050000),
      ],
      routes: const [
        RouteChange(0, '/rooms'),
        RouteChange(5000000, '/rooms/:roomid'),
      ],
      lifecycle: const [LifecycleChange(3000000, 'inactive')],
      memory: const [
        MemorySample(0, 200 * 1048576, 300 * 1048576),
        MemorySample(5000000, 260 * 1048576, 300 * 1048576),
        MemorySample(10000000, 240 * 1048576, 300 * 1048576),
      ],
      syncsUs: const [1000000, 4000000, 5000000],
      overhead: const RecordingOverhead(
        callbackUs: 4000,
        callbackCount: 20,
        traceUs: 1000,
        traceCount: 3,
      ),
    );
    final json = summarizeLag(capture);
    final frames = json['frames']! as Map<String, Object?>;

    test('counts jank by threshold', () {
      expect(frames['count'], 94);
      expect(frames['jank_over_16ms'], 4);
      expect(frames['jank_over_33ms'], 3);
      expect(frames['jank_over_100ms'], 2);
      expect(frames['over_budget'], 4);
    });

    test('percentiles come from the sorted sample', () {
      final total = frames['total_ms']! as Map<String, Object?>;
      expect(total['p50'], 8.0);
      expect(total['max'], 150.0);
      expect(total['p99'], greaterThanOrEqualTo(40.0));
    });

    test('worst frames carry route and overlapping operations', () {
      final worst = (json['worst_frames']! as List)
          .cast<Map<String, Object?>>();
      expect(worst.first['total_ms'], 150.0);
      expect(worst.first['route'], '/rooms');
      expect(worst.first['operations'], contains('space.switch'));
      expect(worst[1]['total_ms'], 120.0);
      expect(worst[1]['route'], '/rooms/:roomid');
      expect(worst[1]['operations'], contains('picker.open'));
    });

    test('per-route aggregation', () {
      final routes = json['routes']! as Map<String, Object?>;
      expect((routes['/rooms']! as Map)['frames'], 93);
      expect((routes['/rooms/:roomid']! as Map)['frames'], 1);
    });

    test('operations, memory, sync and overhead', () {
      final ops = json['operations']! as Map<String, Object?>;
      expect(ops.keys, containsAll(['space.switch', 'picker.open']));
      expect((json['memory']! as Map)['rss_peak_mb'], 260);
      expect((json['sync']! as Map)['count'], 3);
      expect((json['sync']! as Map)['interval_max_ms'], 3000.0);
      final overhead = json['recording_overhead']! as Map;
      expect(overhead['percent_of_recording'], 0.1);
    });

    test('empty capture does not divide by zero', () {
      final empty = summarizeLag(
        const LagCapture(startUs: 5, endUs: 5, refreshRateHz: 0),
      );
      expect((empty['frames']! as Map)['count'], 0);
      expect((empty['recording_overhead']! as Map)['percent_of_recording'], 0);
    });

    test('120 Hz budget', () {
      final json120 = summarizeLag(
        LagCapture(
          startUs: 0,
          endUs: 1000000,
          refreshRateHz: 120,
          frames: [frame(0, 10), frame(20, 5)],
        ),
      );
      expect((json120['frames']! as Map)['over_budget'], 1);
    });
  });

  group('recorder', () {
    testWidgets('registers nothing while idle and cleans up after stop', (
      tester,
    ) async {
      final recorder = LagRecorder();
      final dispatcher = tester.binding.platformDispatcher;
      expect(ReportTrace.active, isFalse);
      expect(ReportTrace.measure('x', () => 7), 7);
      final before = dispatcher.onReportTimings;

      recorder.start();
      expect(ReportTrace.active, isTrue);
      expect(dispatcher.onReportTimings, isNotNull);
      ReportTrace.measure('op', () => 1 + 1);

      dispatcher.onReportTimings!([
        FrameTiming(
          vsyncStart: 1000,
          buildStart: 1500,
          buildFinish: 9000,
          rasterStart: 9100,
          rasterFinish: 30000,
          rasterFinishWallTime: 30000,
        ),
      ]);
      final stopping = recorder.stop();
      await tester.pump(const Duration(seconds: 1));
      final capture = await stopping;

      expect(ReportTrace.active, isFalse);
      expect(dispatcher.onReportTimings, before);
      expect(capture!.frames, hasLength(1));
      expect(capture.frames.single.buildUs, 7500);
      expect(capture.spans.map((s) => s.name), ['op']);
      expect(capture.overhead.callbackCount, 1);
      expect(recorder.state, RecorderState.finished);
      recorder.discard();
      expect(recorder.state, RecorderState.idle);
    });

    testWidgets('named spans finish and leave nothing behind', (tester) async {
      final recorder = LagRecorder()..start();
      ReportTrace.startNamed('room.open');
      ReportTrace.finishAfterFrame('room.open');
      await tester.pump();
      await tester.pump();
      final stopping = recorder.stop();
      await tester.pump(const Duration(seconds: 1));
      final capture = await stopping;
      expect(capture!.spans.map((s) => s.name), contains('room.open'));
      recorder.discard();
    });
  });
}
