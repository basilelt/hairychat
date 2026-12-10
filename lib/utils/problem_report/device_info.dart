// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// Collects an allowlisted set of fields. Host names, device names,
/// fingerprints and hardware identifiers are never read.
Future<Map<String, Object?>> collectDeviceInfo() async {
  final info = <String, Object?>{
    'mode': kReleaseMode
        ? 'release'
        : kProfileMode
        ? 'profile'
        : 'debug',
    'platform': kIsWeb ? 'web' : Platform.operatingSystem,
    if (!kIsWeb) 'dart': Platform.version.split(' ').first,
  };
  try {
    final package = await PackageInfo.fromPlatform();
    info['app_version'] = package.version;
    info['build_number'] = package.buildNumber;
  } catch (_) {}
  try {
    final plugin = DeviceInfoPlugin();
    if (kIsWeb) {
      info['browser'] = (await plugin.webBrowserInfo).browserName.name;
    } else if (Platform.isAndroid) {
      final a = await plugin.androidInfo;
      info['os_version'] =
          'Android ${a.version.release} (SDK ${a.version.sdkInt})';
      info['manufacturer'] = a.manufacturer;
      info['model'] = a.model;
      info['abi'] = a.supportedAbis.firstOrNull;
      info['physical_device'] = a.isPhysicalDevice;
    } else if (Platform.isIOS) {
      final i = await plugin.iosInfo;
      info['os_version'] = 'iOS ${i.systemVersion}';
      info['model'] = i.utsname.machine;
      info['physical_device'] = i.isPhysicalDevice;
    } else if (Platform.isLinux) {
      final l = await plugin.linuxInfo;
      info['os_version'] = l.prettyName;
    } else if (Platform.isMacOS) {
      final m = await plugin.macOsInfo;
      info['os_version'] = 'macOS ${m.majorVersion}.${m.minorVersion}';
      info['model'] = m.model;
    } else if (Platform.isWindows) {
      final w = await plugin.windowsInfo;
      info['os_version'] =
          'Windows ${w.majorVersion}.${w.minorVersion} build ${w.buildNumber}';
    }
  } catch (_) {}
  try {
    final dispatcher = PlatformDispatcher.instance;
    final view = dispatcher.views.first;
    info['locale_language'] = dispatcher.locale.languageCode;
    info['screen'] = {
      'logical_width': (view.physicalSize.width / view.devicePixelRatio)
          .round(),
      'logical_height': (view.physicalSize.height / view.devicePixelRatio)
          .round(),
      'device_pixel_ratio': (view.devicePixelRatio * 100).round() / 100,
      'refresh_rate_hz': view.display.refreshRate > 0
          ? view.display.refreshRate.round()
          : null,
    };
  } catch (_) {}
  return info;
}
