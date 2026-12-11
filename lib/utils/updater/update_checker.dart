// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/updater/app_version.dart';
import 'package:fluffychat/utils/updater/release_info.dart';
import 'package:fluffychat/utils/updater/update_service.dart';

abstract class UpdateStore {
  bool get autoCheckEnabled;
  String get lastCheckDate;
  String get skippedVersion;
  Future<void> setLastCheckDate(String value);
  Future<void> setSkippedVersion(String value);
}

class AppSettingsUpdateStore implements UpdateStore {
  const AppSettingsUpdateStore();

  @override
  bool get autoCheckEnabled => AppSettings.checkForUpdates.value;

  @override
  String get lastCheckDate => AppSettings.lastUpdateCheckDate.value;

  @override
  String get skippedVersion => AppSettings.skippedUpdateVersion.value;

  @override
  Future<void> setLastCheckDate(String value) =>
      AppSettings.lastUpdateCheckDate.setItem(value);

  @override
  Future<void> setSkippedVersion(String value) =>
      AppSettings.skippedUpdateVersion.setItem(value);
}

enum UpdateStatus { skipped, unsupported, upToDate, available, failed }

class UpdateOutcome {
  final UpdateStatus status;
  final ReleaseInfo? release;

  const UpdateOutcome(this.status, [this.release]);
}

class UpdateChecker {
  final UpdateService service;
  final UpdateStore store;
  final AppVersion? current;
  final bool isReleaseBuild;
  final bool platformSupported;
  final DateTime Function() now;

  UpdateChecker({
    required this.service,
    required this.store,
    required this.current,
    required this.isReleaseBuild,
    required this.platformSupported,
    DateTime Function()? now,
  }) : now = now ?? DateTime.now;

  bool get _eligible {
    final version = current;
    return platformSupported &&
        isReleaseBuild &&
        version != null &&
        !version.isPreRelease;
  }

  String get _today => now().toIso8601String().split('T').first;

  Future<UpdateOutcome> check({required bool manual}) async {
    if (!_eligible) return const UpdateOutcome(UpdateStatus.unsupported);
    if (!manual) {
      if (!store.autoCheckEnabled || store.lastCheckDate == _today) {
        return const UpdateOutcome(UpdateStatus.skipped);
      }
    }
    await store.setLastCheckDate(_today);
    final release = await service.fetchLatest();
    if (release == null) return const UpdateOutcome(UpdateStatus.failed);
    if (!UpdateService.isNewer(release, current!)) {
      return const UpdateOutcome(UpdateStatus.upToDate);
    }
    if (!manual && store.skippedVersion == release.tag) {
      return const UpdateOutcome(UpdateStatus.skipped);
    }
    return UpdateOutcome(UpdateStatus.available, release);
  }

  Future<void> skip(ReleaseInfo release) =>
      store.setSkippedVersion(release.tag);
}
