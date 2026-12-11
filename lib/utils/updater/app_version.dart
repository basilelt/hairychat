// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

class AppVersion implements Comparable<AppVersion> {
  final int major;
  final int minor;
  final int patch;
  final int hairy;
  final String? preRelease;

  const AppVersion(
    this.major,
    this.minor,
    this.patch, {
    this.hairy = 0,
    this.preRelease,
  });

  static final _pattern = RegExp(
    r'^v?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+.*)?$',
  );
  static final _hairySuffix = RegExp(r'^hairy\.(\d+)$');

  static AppVersion? tryParse(String input) {
    final match = _pattern.firstMatch(input.trim());
    if (match == null) return null;
    var hairy = 0;
    String? pre;
    final suffix = match.group(4);
    if (suffix != null) {
      final hairyMatch = _hairySuffix.firstMatch(suffix);
      if (hairyMatch != null) {
        hairy = int.parse(hairyMatch.group(1)!);
      } else {
        pre = suffix;
      }
    }
    return AppVersion(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
      hairy: hairy,
      preRelease: pre,
    );
  }

  bool get isPreRelease => preRelease != null;

  String get core => '$major.$minor.$patch';

  @override
  int compareTo(AppVersion other) {
    for (final pair in [
      (major, other.major),
      (minor, other.minor),
      (patch, other.patch),
    ]) {
      if (pair.$1 != pair.$2) return pair.$1.compareTo(pair.$2);
    }
    if (isPreRelease != other.isPreRelease) return isPreRelease ? -1 : 1;
    if (isPreRelease) return preRelease!.compareTo(other.preRelease!);
    return hairy.compareTo(other.hairy);
  }

  bool operator >(AppVersion other) => compareTo(other) > 0;

  @override
  bool operator ==(Object other) =>
      other is AppVersion && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch, hairy, preRelease);

  @override
  String toString() => preRelease != null
      ? '$core-$preRelease'
      : hairy > 0
      ? '$core-hairy.$hairy'
      : core;
}
