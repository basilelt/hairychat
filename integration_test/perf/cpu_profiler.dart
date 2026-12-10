// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:developer' as developer;
import 'dart:isolate';

// ignore: depend_on_referenced_packages
import 'package:vm_service/vm_service.dart' as vm;
// ignore: depend_on_referenced_packages
import 'package:vm_service/vm_service_io.dart';

class CpuProfiler {
  vm.VmService? _service;
  String? _isolateId;

  bool get available => _service != null;

  Future<void> connect() async {
    try {
      final uri = (await developer.Service.getInfo()).serverUri;
      if (uri == null) return;
      final ws = uri.replace(
        scheme: 'ws',
        path: '${uri.path}${uri.path.endsWith('/') ? '' : '/'}ws',
      );
      _service = await vmServiceConnectUri(ws.toString());
      _isolateId = developer.Service.getIsolateId(Isolate.current);
    } catch (_) {
      _service = null;
    }
  }

  Future<void> clear() async {
    final id = _isolateId;
    if (_service == null || id == null) return;
    await _service!.clearCpuSamples(id);
    await _service!.setVMTimelineFlags(['Dart', 'Embedder']);
    await _service!.clearVMTimeline();
  }

  Future<List<String>> timelineSummary() async {
    if (_service == null) return [];
    final tl = await _service!.getVMTimeline();
    final events = tl.traceEvents ?? [];
    final open = <String, List<int>>{};
    final total = <String, int>{};
    final count = <String, int>{};
    final worst = <String, int>{};
    void add(String name, int dur) {
      total[name] = (total[name] ?? 0) + dur;
      count[name] = (count[name] ?? 0) + 1;
      if (dur > (worst[name] ?? 0)) worst[name] = dur;
    }

    for (final e in events) {
      final j = e.json;
      if (j == null) continue;
      final name = j['name']?.toString() ?? '';
      final ph = j['ph'];
      final tid = j['tid'];
      final ts = (j['ts'] as num?)?.toInt() ?? 0;
      if (ph == 'X') {
        add(name, (j['dur'] as num?)?.toInt() ?? 0);
      } else if (ph == 'B') {
        (open['$tid|$name'] ??= []).add(ts);
      } else if (ph == 'E') {
        final stack = open['$tid|$name'];
        if (stack != null && stack.isNotEmpty) {
          add(name, ts - stack.removeLast());
        }
      }
    }
    final names = total.keys.toList()
      ..sort((a, b) => total[b]!.compareTo(total[a]!));
    return [
      'TIMELINE (name total_ms count worst_ms):',
      for (final n in names.take(
        const int.fromEnvironment('PERF_TL_TOP', defaultValue: 25),
      ))
        '  $n ${(total[n]! / 1000).toStringAsFixed(1)} ${count[n]} ${(worst[n]! / 1000).toStringAsFixed(1)}',
    ];
  }

  Future<List<String>> summary({int top = 90}) async {
    final id = _isolateId;
    if (_service == null || id == null) return [];
    final samples = await _service!.getCpuSamples(id, 0, 1 << 40);
    final fns = samples.functions ?? [];
    String name(vm.ProfileFunction f) {
      final fn = f.function;
      final n = fn is vm.FuncRef
          ? '${fn.owner is vm.ClassRef ? '${(fn.owner as vm.ClassRef).name}.' : ''}${fn.name}'
          : fn.toString();
      final url = f.resolvedUrl ?? '';
      return '$n ($url)';
    }

    final total = samples.sampleCount ?? 1;
    final app =
        fns.where((f) {
            final u = f.resolvedUrl ?? '';
            return u.isNotEmpty &&
                !u.contains('org-dartlang-sdk') &&
                !u.contains('flutter_test');
          }).toList()
          ..sort((a, b) => (b.inclusiveTicks ?? 0) - (a.inclusiveTicks ?? 0));
    final excl = [...fns]
      ..sort((a, b) => (b.exclusiveTicks ?? 0) - (a.exclusiveTicks ?? 0));
    return [
      'samples=$total',
      'TOP INCLUSIVE (app+sdk):',
      for (final f in app.take(top))
        '  ${((f.inclusiveTicks ?? 0) * 100 / total).toStringAsFixed(1)}% incl ${((f.exclusiveTicks ?? 0) * 100 / total).toStringAsFixed(1)}% self ${name(f)}',
      'TOP EXCLUSIVE:',
      for (final f in excl.take(top ~/ 2))
        '  ${((f.exclusiveTicks ?? 0) * 100 / total).toStringAsFixed(1)}% self ${name(f)}',
    ];
  }
}

final profiler = CpuProfiler();
