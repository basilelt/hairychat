// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:fluffychat/utils/problem_report/lag_stats.dart';
import 'package:fluffychat/utils/problem_report/report_trace.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:matrix/matrix.dart';

enum RecorderState { idle, recording, finished }

typedef RouteReader = String Function();

/// Records frame timings and operation spans while the user reproduces lag.
/// Nothing is registered with the engine while idle.
class LagRecorder extends ChangeNotifier
    with WidgetsBindingObserver
    implements ReportTraceSink {
  static final LagRecorder instance = LagRecorder();

  static const maxDuration = Duration(seconds: 60);
  static const memoryInterval = Duration(seconds: 5);
  static const maxFrames = 20000;
  static const maxSpans = 5000;

  RecorderState _state = RecorderState.idle;
  RecorderState get state => _state;
  bool get isRecording => _state == RecorderState.recording;

  LagCapture? capture;

  Listenable? _routeListenable;
  RouteReader? _routeReader;
  List<Client> Function() _clients = () => const [];

  final List<FrameSample> _frames = [];
  final List<OpSpan> _spans = [];
  final List<RouteChange> _routes = [];
  final List<LifecycleChange> _lifecycle = [];
  final List<MemorySample> _memory = [];
  final List<int> _syncs = [];
  final List<StreamSubscription<dynamic>> _syncSubs = [];
  Timer? _limitTimer;
  Timer? _memoryTimer;
  int _startUs = 0;
  int _callbackUs = 0;
  int _callbackCount = 0;
  int _traceUs = 0;
  int _traceCount = 0;
  String? _lastRoute;

  void configure({
    Listenable? routeListenable,
    RouteReader? routeReader,
    List<Client> Function()? clients,
  }) {
    _routeListenable = routeListenable ?? _routeListenable;
    _routeReader = routeReader ?? _routeReader;
    _clients = clients ?? _clients;
  }

  int get elapsedMs => isRecording ? (traceNow() - _startUs) ~/ 1000 : 0;

  void start() {
    if (isRecording) return;
    _reset();
    _state = RecorderState.recording;
    _startUs = traceNow();
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
    WidgetsBinding.instance.addObserver(this);
    ReportTrace.attach(this);
    _routeListenable?.addListener(_onRoute);
    _onRoute();
    _sampleMemory();
    _memoryTimer = Timer.periodic(memoryInterval, (_) => _sampleMemory());
    _limitTimer = Timer(maxDuration, () => stop(atLimit: true));
    for (final client in _clients()) {
      _syncSubs.add(client.onSync.stream.listen((_) => _syncs.add(traceNow())));
    }
    notifyListeners();
  }

  Future<LagCapture?> stop({bool atLimit = false}) async {
    if (!isRecording) return capture;
    _limitTimer?.cancel();
    _memoryTimer?.cancel();
    _routeListenable?.removeListener(_onRoute);
    _sampleMemory();
    // Timings arrive in batches; give the last frames a moment to be delivered.
    await Future<void>.delayed(const Duration(milliseconds: 400));
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    WidgetsBinding.instance.removeObserver(this);
    ReportTrace.attach(null);
    for (final sub in _syncSubs) {
      await sub.cancel();
    }
    _syncSubs.clear();
    capture = LagCapture(
      startUs: _startUs,
      endUs: traceNow(),
      stoppedAtLimit: atLimit,
      refreshRateHz: _refreshRate(),
      frames: List.unmodifiable(_frames),
      spans: List.unmodifiable(_spans),
      routes: List.unmodifiable(_routes),
      lifecycle: List.unmodifiable(_lifecycle),
      memory: List.unmodifiable(_memory),
      syncsUs: List.unmodifiable(_syncs),
      overhead: RecordingOverhead(
        callbackUs: _callbackUs,
        callbackCount: _callbackCount,
        traceUs: _traceUs,
        traceCount: _traceCount,
      ),
    );
    _state = RecorderState.finished;
    notifyListeners();
    return capture;
  }

  void discard() {
    if (isRecording) {
      _limitTimer?.cancel();
      _memoryTimer?.cancel();
      _routeListenable?.removeListener(_onRoute);
      SchedulerBinding.instance.removeTimingsCallback(_onTimings);
      WidgetsBinding.instance.removeObserver(this);
      ReportTrace.attach(null);
      for (final sub in _syncSubs) {
        sub.cancel();
      }
      _syncSubs.clear();
    }
    _reset();
    capture = null;
    _state = RecorderState.idle;
    notifyListeners();
  }

  void _reset() {
    _frames.clear();
    _spans.clear();
    _routes.clear();
    _lifecycle.clear();
    _memory.clear();
    _syncs.clear();
    _callbackUs = 0;
    _callbackCount = 0;
    _traceUs = 0;
    _traceCount = 0;
    _lastRoute = null;
  }

  void _onTimings(List<FrameTiming> timings) {
    final sw = Stopwatch()..start();
    for (final t in timings) {
      if (_frames.length >= maxFrames) break;
      _frames.add(
        FrameSample(
          vsyncStartUs: t.timestampInMicroseconds(FramePhase.vsyncStart),
          rasterFinishUs: t.timestampInMicroseconds(FramePhase.rasterFinish),
          buildUs: t.buildDuration.inMicroseconds,
          rasterUs: t.rasterDuration.inMicroseconds,
          totalUs: t.totalSpan.inMicroseconds,
          vsyncOverheadUs: t.vsyncOverhead.inMicroseconds,
        ),
      );
    }
    _callbackCount++;
    _callbackUs += sw.elapsedMicroseconds;
  }

  void _onRoute() {
    final route = _routeReader?.call() ?? 'unknown';
    if (route == _lastRoute) return;
    _lastRoute = route;
    _routes.add(RouteChange(traceNow(), route));
  }

  void _sampleMemory() {
    try {
      _memory.add(
        MemorySample(traceNow(), ProcessInfo.currentRss, ProcessInfo.maxRss),
      );
    } catch (_) {}
  }

  double _refreshRate() {
    try {
      final rate = PlatformDispatcher.instance.displays.first.refreshRate;
      return rate > 0 ? rate : 60;
    } catch (_) {
      return 60;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycle.add(LifecycleChange(traceNow(), state.name));
  }

  @override
  void addSpan(OpSpan span, int bookkeepingUs) {
    if (_spans.length < maxSpans) _spans.add(span);
    _traceCount++;
    _traceUs += bookkeepingUs;
  }
}
