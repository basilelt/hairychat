// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/utils/updater/release_info.dart';
import 'package:fluffychat/utils/updater/update_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

enum InstallResult {
  permissionNeeded,
  openedPage,
  openedDmg,
  systemInstallerOpened,
  exitForInstaller,
  appImageReplaced,
  macosSwapScheduled,
}

const _storeInstallers = {
  'com.android.vending',
  'org.fdroid.fdroid',
  'org.fdroid.basic',
  'com.aurora.store',
  'com.amazon.venezia',
  'com.sec.android.app.samsungapps',
  'com.huawei.appmarket',
  'com.xiaomi.mipicks',
  'com.heliboard.store',
  'com.looker.droidify',
  'com.machiav3lli.fdroid',
  'dev.imranr.obtainium',
};

class UpdateContext {
  final UpdateEnvironment env;
  final bool supported;

  const UpdateContext(this.env, this.supported);
}

class UpdateInstaller {
  static const _channel = MethodChannel('${AppConfig.appId}/updater');

  final UpdateService service;
  final UpdateEnvironment env;
  final Directory? tempDirOverride;

  UpdateInstaller(this.service, this.env, {this.tempDirOverride});

  static Future<UpdateContext> detect(String packageName) async {
    if (kIsWeb) {
      return const UpdateContext(UpdateEnvironment(os: UpdateOs.other), false);
    }
    final arch = switch (Abi.current()) {
      Abi.linuxX64 || Abi.windowsX64 || Abi.macosX64 => UpdateArch.x64,
      Abi.linuxArm64 || Abi.windowsArm64 || Abi.macosArm64 => UpdateArch.arm64,
      _ => UpdateArch.other,
    };
    if (Platform.isAndroid) {
      var supported = packageName == AppConfig.appId;
      try {
        final installer = await _channel.invokeMethod<String>(
          'installerPackage',
        );
        if (installer != null && _storeInstallers.contains(installer)) {
          supported = false;
        }
      } catch (_) {
        supported = false;
      }
      return UpdateContext(UpdateEnvironment(os: UpdateOs.android), supported);
    }
    if (Platform.isWindows) {
      return UpdateContext(
        UpdateEnvironment(os: UpdateOs.windows, arch: arch),
        true,
      );
    }
    if (Platform.isLinux) {
      return UpdateContext(
        UpdateEnvironment(
          os: UpdateOs.linux,
          arch: arch,
          appImagePath: Platform.environment['APPIMAGE'],
        ),
        true,
      );
    }
    if (Platform.isMacOS) {
      final bundle = macosBundlePath(
        Platform.resolvedExecutable,
        Platform.environment['HOME'],
        (path) => Directory(path).existsSync(),
      );
      return UpdateContext(
        UpdateEnvironment(
          os: UpdateOs.macos,
          arch: arch,
          macosBundlePath: bundle,
          macosBundleWritable:
              bundle != null &&
              _canWrite(p.dirname(bundle)) &&
              Directory(macosHelperPath).existsSync(),
        ),
        true,
      );
    }
    return const UpdateContext(UpdateEnvironment(os: UpdateOs.other), false);
  }

  static bool _canWrite(String dir) {
    try {
      final probe = File(p.join(dir, '.hairychat-write-probe'));
      probe.writeAsStringSync('');
      probe.deleteSync();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Unsandboxed helper in the running bundle that performs the swap: a
  /// child process would inherit the App Sandbox, which forbids writing into
  /// app bundles and clearing quarantine.
  static String get macosHelperPath => p.join(
    p.dirname(p.dirname(Platform.resolvedExecutable)),
    'Helpers',
    'HairyUpdater.app',
  );

  /// Resolves the .app to replace. Homebrew and translocated copies run from a
  /// path that is not the installed bundle, so those map to the Applications
  /// folders instead.
  static String? macosBundlePath(
    String executable,
    String? home,
    bool Function(String) exists,
  ) {
    final parts = p.split(executable);
    final appIndex = parts.lastIndexWhere((e) => e.endsWith('.app'));
    final running = appIndex < 0
        ? null
        : p.joinAll(parts.sublist(0, appIndex + 1));
    final indirect =
        running == null ||
        parts.contains('Caskroom') ||
        parts.contains('AppTranslocation');
    if (!indirect) return running;
    for (final candidate in [
      '/Applications/HairyChat.app',
      if (home != null) p.join(home, 'Applications', 'HairyChat.app'),
    ]) {
      if (exists(candidate)) return candidate;
    }
    return null;
  }

  Future<Directory> _updateDir() async {
    final base = tempDirOverride ?? await getTemporaryDirectory();
    final dir = Directory(p.join(base.path, 'hairychat-update'));
    if (await dir.exists()) await dir.delete(recursive: true);
    await dir.create(recursive: true);
    return dir;
  }

  Future<InstallResult> install(
    ReleaseInfo release,
    UpdatePlan plan, {
    void Function(int received, int? total)? onProgress,
    CancelToken? cancel,
  }) async {
    final asset = plan.asset;
    if (plan.kind == UpdateKind.releasePage || asset == null) {
      await launchUrl(release.pageUrl, mode: LaunchMode.externalApplication);
      return InstallResult.openedPage;
    }
    switch (plan.kind) {
      case UpdateKind.apk:
        return _installApk(asset, onProgress, cancel);
      case UpdateKind.windowsSetup:
        final dir = await _updateDir();
        final file = await service.download(
          asset,
          File(p.join(dir.path, asset.name)),
          onProgress: onProgress,
          cancel: cancel,
        );
        await Process.start(
          file.path,
          const [],
          mode: ProcessStartMode.detached,
        );
        return InstallResult.exitForInstaller;
      case UpdateKind.appImage:
        return _replaceAppImage(release, asset, onProgress, cancel);
      case UpdateKind.macosZip:
        return _swapMacosBundle(release, asset, onProgress, cancel);
      case UpdateKind.macosDmg:
        final dir = await _updateDir();
        final file = await service.download(
          asset,
          File(p.join(dir.path, asset.name)),
          onProgress: onProgress,
          cancel: cancel,
        );
        await Process.run('open', [file.path]);
        return InstallResult.openedDmg;
      case UpdateKind.releasePage:
        throw StateError('unreachable');
    }
  }

  Future<InstallResult> _installApk(
    ReleaseAsset asset,
    void Function(int, int?)? onProgress,
    CancelToken? cancel,
  ) async {
    final allowed =
        await _channel.invokeMethod<bool>('canInstallPackages') ?? false;
    if (!allowed) return InstallResult.permissionNeeded;
    final dir = await _updateDir();
    final file = await service.download(
      asset,
      File(p.join(dir.path, asset.name)),
      onProgress: onProgress,
      cancel: cancel,
    );
    await _channel.invokeMethod<void>('installApk', {'path': file.path});
    return InstallResult.systemInstallerOpened;
  }

  static Future<void> openInstallPermissionSettings() =>
      _channel.invokeMethod<void>('openInstallPermissionSettings');

  Future<InstallResult> _replaceAppImage(
    ReleaseInfo release,
    ReleaseAsset asset,
    void Function(int, int?)? onProgress,
    CancelToken? cancel,
  ) async {
    final target = env.appImagePath!;
    final part = File(p.join(p.dirname(target), '.${asset.name}.part'));
    try {
      await service.download(
        asset,
        part,
        onProgress: onProgress,
        cancel: cancel,
      );
    } on FileSystemException {
      await launchUrl(release.pageUrl, mode: LaunchMode.externalApplication);
      return InstallResult.openedPage;
    }
    await finishAppImageReplace(part, target);
    return InstallResult.appImageReplaced;
  }

  /// Writes next to the target, so the final rename is atomic and safe to do
  /// while the old image is still running.
  static Future<void> finishAppImageReplace(File part, String target) async {
    final chmod = await Process.run('chmod', ['755', part.path]);
    if (chmod.exitCode != 0) {
      await part.delete();
      throw UpdateException('chmod failed: ${chmod.stderr}');
    }
    await part.rename(target);
  }

  static Future<void> restartAppImage(String path) async {
    await Process.start(path, const [], mode: ProcessStartMode.detached);
    exit(0);
  }

  Future<InstallResult> _swapMacosBundle(
    ReleaseInfo release,
    ReleaseAsset asset,
    void Function(int, int?)? onProgress,
    CancelToken? cancel,
  ) async {
    final dest = env.macosBundlePath!;
    final staging = Directory(macosStagingPath(dest));
    if (await staging.exists()) await staging.delete(recursive: true);
    await staging.create(recursive: true);
    final zip = await service.download(
      asset,
      File(p.join(staging.path, asset.name)),
      onProgress: onProgress,
      cancel: cancel,
    );
    final dir = await _updateDir();
    final extracted = Directory(p.join(dir.path, 'extracted'));
    final unzip = await Process.run('ditto', [
      '-x',
      '-k',
      zip.path,
      extracted.path,
    ]);
    if (unzip.exitCode != 0) throw UpdateException('unzip failed');
    final apps = extracted
        .listSync()
        .whereType<Directory>()
        .where((d) => d.path.endsWith('.app'))
        .toList();
    if (apps.length != 1) throw const UpdateException('Unexpected archive');
    final app = apps.single.path;
    final infoPlist = File(p.join(app, 'Contents', 'Info.plist'));
    final infoBytes = await infoPlist.readAsBytes();
    final isBinary =
        utf8.decode(infoBytes.take(6).toList(), allowMalformed: true) ==
        'bplist';
    final infoXml = isBinary
        ? null
        : utf8.decode(infoBytes, allowMalformed: true);
    Future<String?> plist(String key) async {
      if (infoXml != null) return plistString(infoXml, key);
      final r = await Process.run('/usr/bin/plutil', [
        '-extract',
        key,
        'raw',
        '-o',
        '-',
        infoPlist.path,
      ]);
      return r.exitCode == 0 ? (r.stdout as String).trim() : null;
    }

    if (await plist('CFBundleIdentifier') != AppConfig.appId) {
      throw const UpdateException('Bundle identifier mismatch');
    }
    if (await plist('CFBundleShortVersionString') != release.version.core) {
      throw const UpdateException('Bundle version mismatch');
    }
    await dir.delete(recursive: true);
    await File(
      p.join(staging.path, 'job'),
    ).writeAsString('$pid\n${zip.path}\n$dest\n');
    final open = await Process.run('/usr/bin/open', ['-n', macosHelperPath]);
    if (open.exitCode != 0) {
      throw UpdateException('Could not start the updater: ${open.stderr}');
    }
    return InstallResult.macosSwapScheduled;
  }

  /// Next to the installed app, where the sandbox may write and the helper
  /// may read: the helper cannot read HairyChat's container.
  static String macosStagingPath(String dest) =>
      p.join(p.dirname(dest), '.hairychat-update');
}

@visibleForTesting
String? plistString(String xml, String key) {
  final match = RegExp(
    '<key>${RegExp.escape(key)}</key>\\s*<string>([^<]*)</string>',
  ).firstMatch(xml);
  return match?.group(1)?.trim();
}
