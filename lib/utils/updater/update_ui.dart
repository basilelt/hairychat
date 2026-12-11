// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/updater/app_version.dart';
import 'package:fluffychat/utils/updater/release_info.dart';
import 'package:fluffychat/utils/updater/update_checker.dart';
import 'package:fluffychat/utils/updater/update_installer.dart';
import 'package:fluffychat/utils/updater/update_service.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

abstract class UpdateUi {
  @visibleForTesting
  static UpdateService? serviceOverride;

  @visibleForTesting
  static UpdateContext? contextOverride;

  @visibleForTesting
  static String? versionOverride;

  static const _buildVersion = String.fromEnvironment('HAIRY_VERSION');

  static bool get platformMayUpdate =>
      !kIsWeb &&
      (Platform.isAndroid ||
          Platform.isWindows ||
          Platform.isLinux ||
          Platform.isMacOS);

  static Future<(UpdateChecker, UpdateInstaller)?> _prepare() async {
    if (!platformMayUpdate) return null;
    PackageInfo info;
    try {
      info = await PackageInfo.fromPlatform();
    } catch (_) {
      return null;
    }
    final ctx =
        contextOverride ?? await UpdateInstaller.detect(info.packageName);
    final version = versionOverride ?? _buildVersion;
    final service =
        serviceOverride ??
        UpdateService(appVersion: version.isEmpty ? info.version : version);
    return (
      UpdateChecker(
        service: service,
        store: const AppSettingsUpdateStore(),
        current: AppVersion.tryParse(version),
        isReleaseBuild:
            (kReleaseMode || contextOverride != null) && version.isNotEmpty,
        platformSupported: ctx.supported,
      ),
      UpdateInstaller(service, ctx.env),
    );
  }

  static Future<void> autoCheck(BuildContext context) async {
    final prepared = await _prepare();
    if (prepared == null) return;
    final (checker, installer) = prepared;
    final outcome = await checker.check(manual: false);
    final release = outcome.release;
    if (outcome.status != UpdateStatus.available ||
        release == null ||
        !context.mounted) {
      return;
    }
    await showPrompt(context, checker, installer, release);
  }

  static Future<void> manualCheck(BuildContext context) async {
    final l10n = L10n.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final prepared = await _prepare();
    final outcome = prepared == null
        ? const UpdateOutcome(UpdateStatus.unsupported)
        : await prepared.$1.check(manual: true);
    final release = outcome.release;
    if (outcome.status == UpdateStatus.available &&
        release != null &&
        context.mounted) {
      await showPrompt(context, prepared!.$1, prepared.$2, release);
      return;
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text(switch (outcome.status) {
          UpdateStatus.upToDate => l10n.hairyUpdateUpToDate,
          UpdateStatus.failed => l10n.hairyUpdateCheckFailed,
          _ => l10n.hairyUpdateUnsupported,
        }),
      ),
    );
  }

  static Future<void> showPrompt(
    BuildContext context,
    UpdateChecker checker,
    UpdateInstaller installer,
    ReleaseInfo release,
  ) async {
    final l10n = L10n.of(context);
    final choice = await showDialog<_Choice>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.hairyUpdateTitle(release.versionString)),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: SelectableText(
              release.notes.trim().isEmpty
                  ? l10n.hairyUpdateNoNotes
                  : release.notes.trim(),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(_Choice.skip),
            child: Text(l10n.hairyUpdateSkip),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(_Choice.later),
            child: Text(l10n.hairyUpdateLater),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(_Choice.update),
            child: Text(l10n.hairyUpdateNow),
          ),
        ],
      ),
    );
    switch (choice) {
      case _Choice.skip:
        await checker.skip(release);
      case _Choice.update:
        if (context.mounted) await _run(context, installer, release);
      case _Choice.later || null:
        break;
    }
  }

  static Future<void> _run(
    BuildContext context,
    UpdateInstaller installer,
    ReleaseInfo release,
  ) async {
    final l10n = L10n.of(context);
    final navigator = Navigator.of(context, rootNavigator: true);
    final messenger = ScaffoldMessenger.of(context);
    final plan = planUpdate(release, installer.env);
    final cancel = CancelToken();
    final progress = ValueNotifier<double?>(null);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text(l10n.hairyUpdateDownloading),
        content: ValueListenableBuilder<double?>(
          valueListenable: progress,
          builder: (context, value, _) => LinearProgressIndicator(value: value),
        ),
        actions: [
          TextButton(onPressed: cancel.cancel, child: Text(l10n.cancel)),
        ],
      ),
    );
    InstallResult? result;
    Object? error;
    try {
      result = await installer.install(
        release,
        plan,
        cancel: cancel,
        onProgress: (received, total) {
          progress.value = total == null || total == 0
              ? null
              : received / total;
        },
      );
    } on UpdateCancelled {
      result = null;
    } catch (e) {
      error = e;
    }
    navigator.pop();
    progress.dispose();
    if (error != null) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.hairyUpdateFailed(error.toString()))),
      );
      return;
    }
    if (result == null || !context.mounted) return;
    switch (result) {
      case InstallResult.permissionNeeded:
        final open = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(l10n.hairyUpdateAllowTitle),
            content: Text(l10n.hairyUpdateAllowBody),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(l10n.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(l10n.hairyUpdateOpenSettings),
              ),
            ],
          ),
        );
        if (open == true) await UpdateInstaller.openInstallPermissionSettings();
      case InstallResult.exitForInstaller:
      case InstallResult.macosSwapScheduled:
        await Future<void>.delayed(const Duration(milliseconds: 300));
        exit(0);
      case InstallResult.appImageReplaced:
        final restart = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(l10n.hairyUpdateReplacedTitle),
            content: Text(l10n.hairyUpdateReplacedBody),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(l10n.hairyUpdateLater),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(l10n.hairyUpdateRestart),
              ),
            ],
          ),
        );
        if (restart == true) {
          await UpdateInstaller.restartAppImage(installer.env.appImagePath!);
        }
      case InstallResult.openedDmg:
      case InstallResult.systemInstallerOpened:
        messenger.showSnackBar(
          SnackBar(content: Text(l10n.hairyUpdateOpenedInstaller)),
        );
      case InstallResult.openedPage:
        break;
    }
  }
}

enum _Choice { update, later, skip }
