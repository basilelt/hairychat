// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/updater/update_ui.dart';
import 'package:material_ui/material_ui.dart';

class UpdateSettingsTiles extends StatefulWidget {
  const UpdateSettingsTiles({super.key});

  @override
  State<UpdateSettingsTiles> createState() => _UpdateSettingsTilesState();
}

class _UpdateSettingsTilesState extends State<UpdateSettingsTiles> {
  @override
  Widget build(BuildContext context) {
    if (!UpdateUi.platformMayUpdate) return const SizedBox.shrink();
    final l10n = L10n.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SwitchListTile.adaptive(
          secondary: const Icon(Icons.system_update_outlined),
          title: Text(l10n.hairyUpdateAutoCheck),
          subtitle: Text(l10n.hairyUpdateAutoCheckInfo),
          value: AppSettings.checkForUpdates.value,
          onChanged: (value) async {
            await AppSettings.checkForUpdates.setItem(value);
            if (mounted) setState(() {});
          },
        ),
        ListTile(
          leading: const Icon(Icons.refresh_outlined),
          title: Text(l10n.hairyUpdateCheckNow),
          onTap: () => UpdateUi.manualCheck(context),
        ),
      ],
    );
  }
}
