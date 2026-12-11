// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/space_mute/space_mute_ui.dart';
import 'package:fluffychat/utils/space_mute/space_mute_core.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

extension RoomMuteExtension on Room {
  SpaceMuteLevel get notificationLevel => switch (pushRuleState) {
    PushRuleState.notify => SpaceMuteLevel.all,
    PushRuleState.mentionsOnly => SpaceMuteLevel.mentions,
    PushRuleState.dontNotify => SpaceMuteLevel.mute,
  };

  bool get isNotificationsSilenced => pushRuleState != PushRuleState.notify;

  String muteActionLabel(L10n l10n) => switch (notificationLevel) {
    SpaceMuteLevel.all => l10n.mute,
    SpaceMuteLevel.mentions => l10n.spaceNotificationsMentions,
    SpaceMuteLevel.mute => l10n.unmuteChat,
  };

  IconData get muteActionIcon => switch (notificationLevel) {
    SpaceMuteLevel.all => Icons.notifications_on_outlined,
    SpaceMuteLevel.mentions => Icons.alternate_email,
    SpaceMuteLevel.mute => Icons.notifications_off_outlined,
  };

  Future<void> pickNotificationLevel(BuildContext context) async {
    final level = await showNotificationLevelPicker(
      context,
      current: notificationLevel,
    );
    if (level == null || !context.mounted) return;
    await showFutureLoadingDialog(
      context: context,
      future: () => setPushRuleState(switch (level) {
        SpaceMuteLevel.all => PushRuleState.notify,
        SpaceMuteLevel.mentions => PushRuleState.mentionsOnly,
        SpaceMuteLevel.mute => PushRuleState.dontNotify,
      }),
    );
  }
}
