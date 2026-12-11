// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/updater/app_version.dart';

enum UpdateOs { android, windows, linux, macos, other }

enum UpdateArch { x64, arm64, other }

enum UpdateKind { apk, windowsSetup, appImage, macosZip, macosDmg, releasePage }

class ReleaseAsset {
  final String name;
  final Uri url;
  final int? size;
  final String? sha256;

  const ReleaseAsset({
    required this.name,
    required this.url,
    this.size,
    this.sha256,
  });

  static final _digest = RegExp(r'^sha256:([0-9a-fA-F]{64})$');

  static ReleaseAsset? fromJson(Object? json) {
    if (json is! Map) return null;
    final name = json['name'];
    final url = json['browser_download_url'];
    if (name is! String || url is! String) return null;
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    final digest = json['digest'];
    final size = json['size'];
    return ReleaseAsset(
      name: name,
      url: uri,
      size: size is int ? size : null,
      sha256: digest is String
          ? _digest.firstMatch(digest)?.group(1)?.toLowerCase()
          : null,
    );
  }
}

class ReleaseInfo {
  final String tag;
  final AppVersion version;
  final String notes;
  final Uri pageUrl;
  final List<ReleaseAsset> assets;

  const ReleaseInfo({
    required this.tag,
    required this.version,
    required this.notes,
    required this.pageUrl,
    required this.assets,
  });

  String get versionString => tag.replaceFirst(RegExp('^v'), '');

  String get plainNotes => notes
      .replaceAll('\r\n', '\n')
      .replaceAllMapped(RegExp(r'!?\[([^\]]*)\]\([^)]*\)'), (m) => m[1]!)
      .replaceAll(RegExp(r'^#{1,6}\s*', multiLine: true), '')
      .replaceAll(RegExp(r'^\s*[-*+]\s+', multiLine: true), '• ')
      .replaceAll(RegExp(r'(\*\*|__|`)'), '')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();

  /// Returns null for drafts, prereleases and anything unparseable.
  static ReleaseInfo? fromJson(Object? json) {
    if (json is! Map) return null;
    if (json['draft'] == true || json['prerelease'] == true) return null;
    final tag = json['tag_name'];
    if (tag is! String) return null;
    final version = AppVersion.tryParse(tag);
    if (version == null || version.isPreRelease) return null;
    final page = json['html_url'];
    final assets = json['assets'];
    return ReleaseInfo(
      tag: tag,
      version: version,
      notes: json['body'] is String ? json['body'] as String : '',
      pageUrl: Uri.tryParse(page is String ? page : '') ?? Uri(),
      assets: [
        if (assets is List)
          for (final a in assets) ?ReleaseAsset.fromJson(a),
      ],
    );
  }

  ReleaseAsset? assetNamed(String name) {
    for (final asset in assets) {
      if (asset.name == name) return asset;
    }
    return null;
  }
}

class UpdateEnvironment {
  final UpdateOs os;
  final UpdateArch arch;
  final String? appImagePath;
  final String? macosBundlePath;
  final bool macosBundleWritable;

  const UpdateEnvironment({
    required this.os,
    this.arch = UpdateArch.other,
    this.appImagePath,
    this.macosBundlePath,
    this.macosBundleWritable = false,
  });
}

class UpdatePlan {
  final UpdateKind kind;
  final ReleaseAsset? asset;

  const UpdatePlan(this.kind, [this.asset]);
}

/// Picks what to do for [release] on [env]. Falls back to the release page
/// whenever the matching asset is missing.
UpdatePlan planUpdate(ReleaseInfo release, UpdateEnvironment env) {
  final v = release.versionString;
  UpdatePlan assetPlan(UpdateKind kind, String name) {
    final asset = release.assetNamed(name);
    return asset == null
        ? const UpdatePlan(UpdateKind.releasePage)
        : UpdatePlan(kind, asset);
  }

  switch (env.os) {
    case UpdateOs.android:
      return assetPlan(UpdateKind.apk, 'HairyChat-$v-universal.apk');
    case UpdateOs.windows:
      return assetPlan(
        UpdateKind.windowsSetup,
        'HairyChat-$v-windows-x64-setup.exe',
      );
    case UpdateOs.linux:
      final path = env.appImagePath;
      if (path == null || path.isEmpty || env.arch == UpdateArch.other) {
        return const UpdatePlan(UpdateKind.releasePage);
      }
      return assetPlan(
        UpdateKind.appImage,
        'HairyChat-$v-linux-${env.arch.name}.AppImage',
      );
    case UpdateOs.macos:
      return env.macosBundlePath != null && env.macosBundleWritable
          ? assetPlan(UpdateKind.macosZip, 'HairyChat-$v-macos.zip')
          : assetPlan(UpdateKind.macosDmg, 'HairyChat-$v-macos.dmg');
    case UpdateOs.other:
      return const UpdatePlan(UpdateKind.releasePage);
  }
}
