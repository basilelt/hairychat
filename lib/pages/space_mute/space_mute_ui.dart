// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/space_mute/space_mute_core.dart';
import 'package:fluffychat/utils/space_mute/space_mute_service.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/adaptive_dialog_action.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

extension SpaceMuteLevelL10n on SpaceMuteLevel {
  String label(L10n l10n) => switch (this) {
    SpaceMuteLevel.all => l10n.spaceNotificationsAll,
    SpaceMuteLevel.mentions => l10n.spaceNotificationsMentions,
    SpaceMuteLevel.mute => l10n.spaceNotificationsMute,
  };

  IconData get icon => switch (this) {
    SpaceMuteLevel.all => Icons.notifications_outlined,
    SpaceMuteLevel.mentions => Icons.alternate_email,
    SpaceMuteLevel.mute => Icons.notifications_off_outlined,
  };
}

String spaceLevelLabel(L10n l10n, SpaceMuteLevel? level) =>
    level?.label(l10n) ?? l10n.spaceNotificationsCustom;

Future<void> showSpaceNotificationMenu(
  BuildContext context,
  Room space,
  Offset globalPosition,
) async {
  final l10n = L10n.of(context);
  final service = SpaceMuteService.of(space.client);
  final current = service.spaceLevel(space.id);
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final theme = Theme.of(context);
  final level = await showMenu<SpaceMuteLevel>(
    context: context,
    position: RelativeRect.fromRect(
      globalPosition & const Size(1, 1),
      Offset.zero & overlay.size,
    ),
    items: [
      PopupMenuItem<SpaceMuteLevel>(
        enabled: false,
        child: Text(
          l10n.spaceNotificationsCurrent(spaceLevelLabel(l10n, current)),
          style: TextStyle(color: theme.colorScheme.secondary),
        ),
      ),
      for (final option in SpaceMuteLevel.values)
        PopupMenuItem(
          value: option,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(option.icon),
              const SizedBox(width: 12),
              Text(option.label(l10n)),
              if (option == current) ...[
                const SizedBox(width: 12),
                const Icon(Icons.check, size: 18),
              ],
            ],
          ),
        ),
    ],
  );
  if (level == null || !context.mounted) return;
  await showSpaceMuteProgress(context, space, level);
}

Future<void> showSpaceNotificationDialog(
  BuildContext context,
  Room space,
) async {
  final level = await showAdaptiveDialog<SpaceMuteLevel>(
    context: context,
    builder: (_) => _SpaceLevelDialog(space: space),
  );
  if (level == null || !context.mounted) return;
  await showSpaceMuteProgress(context, space, level);
}

Future<void> showSpaceMuteProgress(
  BuildContext context,
  Room space,
  SpaceMuteLevel level,
) => showAdaptiveDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => SpaceMuteProgressDialog(space: space, level: level),
);

class _SpaceLevelDialog extends StatelessWidget {
  final Room space;

  const _SpaceLevelDialog({required this.space});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final service = SpaceMuteService.of(space.client);
    return ValueListenableBuilder<int>(
      valueListenable: service.revision,
      builder: (context, _, _) {
        final current = service.spaceLevel(space.id);
        return AlertDialog(
          title: Text(l10n.spaceNotifications),
          content: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    space.getLocalizedDisplayname(MatrixLocals(l10n)),
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    l10n.spaceNotificationsCurrent(
                      spaceLevelLabel(l10n, current),
                    ),
                    style: TextStyle(color: theme.colorScheme.secondary),
                  ),
                  const SizedBox(height: 8),
                  for (final option in SpaceMuteLevel.values)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(option.icon),
                      title: Text(option.label(l10n)),
                      trailing: option == current
                          ? Icon(Icons.check, color: theme.colorScheme.primary)
                          : null,
                      onTap: () => Navigator.of(context).pop(option),
                    ),
                  const SizedBox(height: 8),
                  Text(
                    l10n.spaceNotificationsDescription,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
          actions: [
            AdaptiveDialogAction(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l10n.close),
            ),
          ],
        );
      },
    );
  }
}

class SpaceMuteProgressDialog extends StatefulWidget {
  final Room space;
  final SpaceMuteLevel level;

  const SpaceMuteProgressDialog({
    required this.space,
    required this.level,
    super.key,
  });

  @override
  State<SpaceMuteProgressDialog> createState() =>
      _SpaceMuteProgressDialogState();
}

class _SpaceMuteProgressDialogState extends State<SpaceMuteProgressDialog> {
  int _done = 0;
  int _total = 0;
  bool _running = true;
  List<String> _failed = const [];

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    setState(() {
      _running = true;
      _failed = const [];
    });
    SpaceMuteResult? result;
    Object? error;
    try {
      result = await SpaceMuteService.of(widget.space.client).apply(
        widget.space.id,
        widget.level,
        onProgress: (done, total) {
          if (!mounted) return;
          setState(() {
            _done = done;
            _total = total;
          });
        },
      );
    } catch (e) {
      error = e;
      if (kDebugMode) debugPrint('space mute failed: $e');
    }
    if (!mounted) return;
    if (error == null && result != null && result.ok) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _running = false;
      _failed = result?.failed ?? [widget.space.id];
    });
  }

  String _name(String roomId) {
    final room = widget.space.client.getRoomById(RoomId(roomId));
    return room?.getLocalizedDisplayname(MatrixLocals(L10n.of(context))) ??
        roomId;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    return PopScope(
      canPop: !_running,
      child: AlertDialog(
        title: Text(
          _running
              ? l10n.spaceNotificationsUpdating
              : l10n.spaceNotificationsFailed,
        ),
        content: SizedBox(
          width: 360,
          child: _running
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LinearProgressIndicator(
                      value: _total == 0 ? null : _done / _total,
                    ),
                    const SizedBox(height: 12),
                    Text(l10n.spaceNotificationsProgress(_done, _total)),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.spaceNotificationsFailedDescription),
                    const SizedBox(height: 8),
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final id in _failed)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 2,
                                ),
                                child: Text(
                                  _name(id),
                                  style: TextStyle(
                                    color: theme.colorScheme.error,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
        ),
        actions: _running
            ? const []
            : [
                AdaptiveDialogAction(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(l10n.close),
                ),
                AdaptiveDialogAction(
                  onPressed: _run,
                  child: Text(l10n.tryAgain),
                ),
              ],
      ),
    );
  }
}

class SpaceMutedBadge extends StatelessWidget {
  final Room space;
  final Widget child;

  const SpaceMutedBadge({required this.space, required this.child, super.key});

  @override
  Widget build(BuildContext context) {
    final service = SpaceMuteService.of(space.client);
    final theme = Theme.of(context);
    return ValueListenableBuilder<int>(
      valueListenable: service.revision,
      child: child,
      builder: (context, _, child) {
        if (!service.isSpaceSilenced(space.id)) return child!;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            child!,
            Positioned(
              right: -4,
              bottom: -4,
              child: Container(
                key: const ValueKey('space_muted_indicator'),
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  shape: BoxShape.circle,
                  border: Border.all(color: theme.dividerColor),
                ),
                child: Icon(
                  Icons.notifications_off_outlined,
                  size: 14,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
