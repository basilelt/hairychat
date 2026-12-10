// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: avoid_print, depend_on_referenced_packages
import 'package:vm_service/vm_service.dart' as vm;
import 'package:vm_service/vm_service_io.dart';

Future<void> main(List<String> args) async {
  final uri = Uri.parse(args[0]);
  final seconds = int.parse(args[1]);
  final ws = uri.replace(
    scheme: 'ws',
    path: '${uri.path}${uri.path.endsWith('/') ? '' : '/'}ws',
  );
  final service = await vmServiceConnectUri(ws.toString());
  final isolates = (await service.getVM()).isolates ?? [];
  final main = isolates.firstWhere((i) => i.name == 'main');
  await service.clearCpuSamples(main.id!);
  await service.setVMTimelineFlags(['Dart', 'Embedder']);
  await service.clearVMTimeline();
  await Future<void>.delayed(Duration(seconds: seconds));
  final samples = await service.getCpuSamples(main.id!, 0, 1 << 40);
  final total = samples.sampleCount ?? 1;
  final fns = [...(samples.functions ?? <vm.ProfileFunction>[])]
    ..sort((a, b) => (b.inclusiveTicks ?? 0) - (a.inclusiveTicks ?? 0));
  print('samples=$total');
  for (final f in fns.take(60)) {
    final fn = f.function;
    final n = fn is vm.FuncRef
        ? '${fn.owner is vm.ClassRef ? '${(fn.owner as vm.ClassRef).name}.' : ''}${fn.name}'
        : fn.toString();
    final url = (f.resolvedUrl ?? '').split('/').skip(3).join('/');
    print(
      '${((f.inclusiveTicks ?? 0) * 100 / total).toStringAsFixed(1)}% incl '
      '${((f.exclusiveTicks ?? 0) * 100 / total).toStringAsFixed(1)}% self $n ($url)',
    );
  }
  final tl = await service.getVMTimeline();
  final counts = <String, int>{};
  for (final e in tl.traceEvents ?? <vm.TimelineEvent>[]) {
    final j = e.json;
    if (j == null || j['ph'] == 'E') continue;
    final name = j['name'].toString();
    counts[name] = (counts[name] ?? 0) + 1;
  }
  final top = counts.entries.toList()..sort((a, b) => b.value - a.value);
  print(
    'TIMELINE counts: ${top.take(12).map((e) => '${e.key}=${e.value}').join(', ')}',
  );
  await service.dispose();
}
