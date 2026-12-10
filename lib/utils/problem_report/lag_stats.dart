// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

class FrameSample {
  final int vsyncStartUs;
  final int rasterFinishUs;
  final int buildUs;
  final int rasterUs;
  final int totalUs;
  final int vsyncOverheadUs;

  const FrameSample({
    required this.vsyncStartUs,
    required this.rasterFinishUs,
    required this.buildUs,
    required this.rasterUs,
    required this.totalUs,
    required this.vsyncOverheadUs,
  });
}

class OpSpan {
  final String name;
  final int startUs;
  final int endUs;

  const OpSpan(this.name, this.startUs, this.endUs);

  int get durationUs => endUs - startUs;
}

class RouteChange {
  final int atUs;
  final String template;

  const RouteChange(this.atUs, this.template);
}

class LifecycleChange {
  final int atUs;
  final String state;

  const LifecycleChange(this.atUs, this.state);
}

class MemorySample {
  final int atUs;
  final int rssBytes;
  final int maxRssBytes;

  const MemorySample(this.atUs, this.rssBytes, this.maxRssBytes);
}

class RecordingOverhead {
  final int callbackUs;
  final int callbackCount;
  final int traceUs;
  final int traceCount;

  const RecordingOverhead({
    this.callbackUs = 0,
    this.callbackCount = 0,
    this.traceUs = 0,
    this.traceCount = 0,
  });
}

class LagCapture {
  final int startUs;
  final int endUs;
  final bool stoppedAtLimit;
  final double refreshRateHz;
  final List<FrameSample> frames;
  final List<OpSpan> spans;
  final List<RouteChange> routes;
  final List<LifecycleChange> lifecycle;
  final List<MemorySample> memory;
  final List<int> syncsUs;
  final RecordingOverhead overhead;

  const LagCapture({
    required this.startUs,
    required this.endUs,
    required this.refreshRateHz,
    this.stoppedAtLimit = false,
    this.frames = const [],
    this.spans = const [],
    this.routes = const [],
    this.lifecycle = const [],
    this.memory = const [],
    this.syncsUs = const [],
    this.overhead = const RecordingOverhead(),
  });
}

double ms(int us) => (us / 100).round() / 10;

double percentile(List<int> sorted, double p) {
  if (sorted.isEmpty) return 0;
  final i = ((sorted.length - 1) * p).round().clamp(0, sorted.length - 1);
  return ms(sorted[i]);
}

Map<String, Object?> distribution(Iterable<int> micros) {
  final sorted = micros.toList()..sort();
  return {
    'p50': percentile(sorted, 0.5),
    'p90': percentile(sorted, 0.9),
    'p99': percentile(sorted, 0.99),
    'max': sorted.isEmpty ? 0.0 : ms(sorted.last),
  };
}

String? _routeAt(List<RouteChange> routes, int us) {
  String? current;
  for (final r in routes) {
    if (r.atUs > us) break;
    current = r.template;
  }
  return current;
}

/// Builds the JSON-ready metrics section from raw samples. Pure function so
/// it can be tested without a Flutter binding.
Map<String, Object?> summarizeLag(LagCapture c, {int worstCount = 5}) {
  final frames = c.frames;
  final wallUs = c.endUs - c.startUs;
  final budgetUs = c.refreshRateHz > 0
      ? (1e6 / c.refreshRateHz).round()
      : 16667;

  int over(int Function(FrameSample) f, int thresholdUs) =>
      frames.where((x) => f(x) > thresholdUs).length;

  final routes = [...c.routes]..sort((a, b) => a.atUs.compareTo(b.atUs));
  final spans = [...c.spans]..sort((a, b) => a.startUs.compareTo(b.startUs));

  List<String> opsFor(FrameSample f) {
    final names = <String>{};
    for (final s in spans) {
      if (s.startUs > f.rasterFinishUs) break;
      if (s.endUs >= f.vsyncStartUs - 300000) names.add(s.name);
    }
    return names.toList();
  }

  final worst = [...frames]..sort((a, b) => b.totalUs.compareTo(a.totalUs));
  final perRoute = <String, List<FrameSample>>{};
  for (final f in frames) {
    final route = _routeAt(routes, f.vsyncStartUs) ?? 'unknown';
    perRoute.putIfAbsent(route, () => []).add(f);
  }

  final opStats = <String, List<int>>{};
  for (final s in spans) {
    opStats.putIfAbsent(s.name, () => []).add(s.durationUs);
  }

  final rss = c.memory.map((m) => m.rssBytes).toList();
  final syncs = [...c.syncsUs]..sort();
  final syncGaps = <int>[
    for (var i = 1; i < syncs.length; i++) syncs[i] - syncs[i - 1],
  ];

  return {
    'recorded_ms': ms(wallUs),
    'stopped_at_limit': c.stoppedAtLimit,
    'refresh_rate_hz': c.refreshRateHz,
    'frame_budget_ms': ms(budgetUs),
    'frames': {
      'count': frames.length,
      'over_budget': over((f) => f.totalUs, budgetUs),
      'jank_over_16ms': over((f) => f.totalUs, 16000),
      'jank_over_33ms': over((f) => f.totalUs, 33000),
      'jank_over_100ms': over((f) => f.totalUs, 100000),
      'build_ms': distribution(frames.map((f) => f.buildUs)),
      'raster_ms': distribution(frames.map((f) => f.rasterUs)),
      'total_ms': distribution(frames.map((f) => f.totalUs)),
      'vsync_overhead_ms': distribution(frames.map((f) => f.vsyncOverheadUs)),
      'slow_build_frames': over((f) => f.buildUs, budgetUs),
      'slow_raster_frames': over((f) => f.rasterUs, budgetUs),
    },
    'worst_frames': [
      for (final f in worst.take(worstCount))
        {
          'at_ms': ms(f.vsyncStartUs - c.startUs),
          'total_ms': ms(f.totalUs),
          'build_ms': ms(f.buildUs),
          'raster_ms': ms(f.rasterUs),
          'route': _routeAt(routes, f.vsyncStartUs) ?? 'unknown',
          'operations': opsFor(f),
        },
    ],
    'routes': {
      for (final e in perRoute.entries)
        e.key: {
          'frames': e.value.length,
          'jank_over_33ms': e.value.where((f) => f.totalUs > 33000).length,
          'total_ms': distribution(e.value.map((f) => f.totalUs)),
        },
    },
    'operations': {
      for (final e in opStats.entries)
        e.key: {'count': e.value.length, 'duration_ms': distribution(e.value)},
    },
    'lifecycle': [
      for (final l in c.lifecycle)
        {'at_ms': ms(l.atUs - c.startUs), 'state': l.state},
    ],
    'memory': {
      'samples': rss.length,
      if (rss.isNotEmpty) ...{
        'rss_start_mb': (rss.first / 1048576).round(),
        'rss_end_mb': (rss.last / 1048576).round(),
        'rss_peak_mb': (rss.reduce((a, b) => a > b ? a : b) / 1048576).round(),
        'max_rss_mb': (c.memory.last.maxRssBytes / 1048576).round(),
      },
    },
    'sync': {
      'count': syncs.length,
      if (syncGaps.isNotEmpty) ...{
        'interval_avg_ms': ms(
          (syncGaps.reduce((a, b) => a + b) / syncGaps.length).round(),
        ),
        'interval_max_ms': ms(syncGaps.reduce((a, b) => a > b ? a : b)),
      },
    },
    'recording_overhead': {
      'timings_callback_total_ms': ms(c.overhead.callbackUs),
      'timings_callbacks': c.overhead.callbackCount,
      'trace_total_ms': ms(c.overhead.traceUs),
      'trace_spans': c.overhead.traceCount,
      'percent_of_recording': wallUs <= 0
          ? 0.0
          : ((c.overhead.callbackUs + c.overhead.traceUs) * 1000 / wallUs)
                    .round() /
                10,
    },
  };
}
