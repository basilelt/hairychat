import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

Future<void> main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;
    final code = input.config.code;
    final packageRoot = input.packageRoot;
    final skipMarker = File.fromUri(packageRoot.resolve('.skip-native'));
    output.dependencies.add(skipMarker.uri);
    if (skipMarker.existsSync()) return;

    final platform = switch (code.targetOS) {
      OS.linux => 'linux',
      OS.macOS => 'macos',
      OS.android => 'android',
      OS.iOS =>
        code.iOS.targetSdk == IOSSdk.iPhoneSimulator ? 'ios-sim' : 'ios',
      _ => null,
    };
    final arch = switch (code.targetArchitecture) {
      Architecture.arm64 => 'arm64',
      Architecture.x64 => 'x64',
      _ => null,
    };
    if (platform == null || arch == null) {
      stderr.writeln(
        'hairy_translate: no on-device engine for '
        '${code.targetOS}/${code.targetArchitecture}',
      );
      return;
    }
    if (platform == 'ios-sim' && arch != 'arm64') return;
    if (platform.startsWith('ios') && arch != 'arm64') return;

    final native = packageRoot.resolve('native/');
    for (final dir in ['capi/', 'patches/', 'build/']) {
      output.dependencies.add(native.resolve(dir));
    }

    final localWork = File.fromUri(native.resolve('.local-work'));
    final work = localWork.existsSync()
        ? Directory.fromUri(native)
        : Directory.fromUri(input.outputDirectoryShared.resolve('bt/'));
    work.createSync(recursive: true);
    final env = <String, String>{'BT_WORK_DIR': work.path};
    if (code.targetOS == OS.android) {
      env['ANDROID_NDK'] = _ndkRoot(code.cCompiler!.compiler.toFilePath());
    }

    Future<void> run(String script, List<String> arguments) async {
      final process = await Process.start(
        'bash',
        [native.resolve(script).toFilePath(), ...arguments],
        environment: env,
        mode: ProcessStartMode.inheritStdio,
      );
      final exitCode = await process.exitCode;
      if (exitCode != 0) {
        throw Exception('hairy_translate: $script failed with $exitCode');
      }
    }

    await run('build/fetch-engine.sh', []);
    await run('build/build.sh', [platform, arch]);

    final libName = switch (code.targetOS) {
      OS.macOS || OS.iOS => 'libbergamot.dylib',
      _ => 'libbergamot.so',
    };
    final lib = work.uri.resolve('out/$platform-$arch/lib/$libName');
    output.assets.code.add(
      CodeAsset(
        package: input.packageName,
        name: 'src/bindings.dart',
        linkMode: DynamicLoadingBundled(),
        file: lib,
      ),
    );
  });
}

String _ndkRoot(String clang) {
  var dir = File(clang).parent;
  for (var i = 0; i < 5; i++) {
    dir = dir.parent;
  }
  return dir.path;
}
