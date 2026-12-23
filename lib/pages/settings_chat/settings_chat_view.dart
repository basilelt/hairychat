// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/gif_picker/gif_picker.dart';
import 'package:fluffychat/utils/adaptive_bottom_sheet.dart';
import 'package:fluffychat/utils/media_autoplay.dart';
import 'package:fluffychat/utils/media_fit/fit_math.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_text_input_dialog.dart';
import 'package:fluffychat/widgets/layouts/max_width_body.dart';
import 'package:fluffychat/widgets/settings_switch_list_tile.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'settings_chat.dart';

class SettingsChatView extends StatelessWidget {
  final SettingsChatController controller;
  const SettingsChatView(this.controller, {super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(L10n.of(context).chat),
        automaticallyImplyLeading: !FluffyThemes.isColumnMode(context),
        centerTitle: FluffyThemes.isColumnMode(context),
      ),
      body: ListTileTheme(
        iconColor: theme.textTheme.bodyLarge!.color,
        child: MaxWidthBody(
          child: Column(
            children: [
              SettingsSwitchListTile.adaptive(
                title: L10n.of(context).formattedMessages,
                subtitle: L10n.of(context).formattedMessagesDescription,
                setting: AppSettings.renderHtml,
              ),
              SettingsSwitchListTile.adaptive(
                title: L10n.of(context).hideRedactedMessages,
                subtitle: L10n.of(context).hideRedactedMessagesBody,
                setting: AppSettings.hideRedactedEvents,
              ),
              SettingsSwitchListTile.adaptive(
                title: L10n.of(context).hideRoomsInSpaces,
                setting: AppSettings.hideRoomsInSpaces,
              ),
              SettingsSwitchListTile.adaptive(
                title: L10n.of(context).hideInvalidOrUnknownMessageFormats,
                setting: AppSettings.hideUnknownEvents,
              ),
              if (PlatformInfos.isMobile)
                SettingsSwitchListTile.adaptive(
                  title: L10n.of(context).autoplayImages,
                  setting: AppSettings.autoplayImages,
                ),
              _AutoplayModeTile(
                title: L10n.of(context).autoplayGifs,
                setting: AppSettings.autoplayGifs,
              ),
              _AutoplayModeTile(
                title: L10n.of(context).autoplayVideos,
                setting: AppSettings.autoplayVideos,
              ),
              SettingsSwitchListTile.adaptive(
                title: L10n.of(context).sendOnEnter,
                setting: AppSettings.sendOnEnter,
              ),
              SettingsSwitchListTile.adaptive(
                title: L10n.of(context).swipeRightToLeftToReply,
                setting: AppSettings.swipeRightToLeftToReply,
              ),
              SettingsSwitchListTile.adaptive(
                title: L10n.of(context).showThumbnailsInTimeline,
                setting: AppSettings.showThumbnailsInTimeline,
              ),
              SettingsSwitchListTile.adaptive(
                key: const ValueKey('settings_send_media_in_hd'),
                title: L10n.of(context).sendMediaInHd,
                subtitle: L10n.of(context).sendMediaInHdDescription,
                setting: AppSettings.sendMediaInHd,
              ),
              SettingsSwitchListTile.adaptive(
                key: const ValueKey('settings_fit_discord_limit'),
                title: L10n.of(context).fitDiscordLimit,
                subtitle: L10n.of(context).fitDiscordLimitDescription,
                setting: AppSettings.fitDiscordLimit,
                onChanged: (_) => controller.updateState(),
              ),
              if (AppSettings.fitDiscordLimit.value)
                ListTile(
                  key: const ValueKey('settings_fit_target_size'),
                  title: Text(L10n.of(context).fitTargetSize),
                  trailing: Text(
                    L10n.of(
                      context,
                    ).fitTargetSizeMb(formatMb(AppSettings.fitTargetMb.value)),
                    style: theme.textTheme.titleMedium,
                  ),
                  onTap: () async {
                    final l10n = L10n.of(context);
                    final input = await showTextInputDialog(
                      context: context,
                      title: l10n.fitTargetSize,
                      message: l10n.fitTargetSizeDescription,
                      initialText: formatMb(AppSettings.fitTargetMb.value),
                      suffixText: 'MB',
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      validator: (input) {
                        final v = double.tryParse(input.replaceAll(',', '.'));
                        return v == null || v < 1 || v > 500
                            ? l10n.fitInvalidSize
                            : null;
                      },
                    );
                    final value = double.tryParse(
                      input?.replaceAll(',', '.') ?? '',
                    );
                    if (value == null) return;
                    await AppSettings.fitTargetMb.setItem(value);
                    controller.updateState();
                  },
                ),
              SettingsSwitchListTile.adaptive(
                title: L10n.of(context).doubleTapToReact,
                subtitle: L10n.of(context).doubleTapToReactDescription,
                setting: AppSettings.doubleTapToReact,
                onChanged: (_) => controller.updateState(),
              ),
              if (AppSettings.doubleTapToReact.value)
                ListTile(
                  title: Text(L10n.of(context).doubleTapReaction),
                  trailing: Text(
                    AppSettings.doubleTapReaction.value,
                    style: const TextStyle(fontSize: 24),
                  ),
                  onTap: () async {
                    final emoji = await showAdaptiveBottomSheet<String>(
                      context: context,
                      builder: (context) => Scaffold(
                        appBar: AppBar(
                          title: Text(L10n.of(context).doubleTapReaction),
                          leading: CloseButton(
                            onPressed: () => Navigator.of(context).pop(null),
                          ),
                        ),
                        body: SizedBox(
                          height: double.infinity,
                          child: EmojiPicker(
                            onEmojiSelected: (_, emoji) =>
                                Navigator.of(context).pop(emoji.emoji),
                            config: Config(
                              locale: Localizations.localeOf(context),
                              emojiViewConfig: const EmojiViewConfig(
                                backgroundColor: Colors.transparent,
                              ),
                              bottomActionBarConfig:
                                  const BottomActionBarConfig(enabled: false),
                              categoryViewConfig: CategoryViewConfig(
                                initCategory: Category.SMILEYS,
                                backspaceColor: theme.colorScheme.primary,
                                iconColor: theme.colorScheme.primary.withAlpha(
                                  128,
                                ),
                                iconColorSelected: theme.colorScheme.primary,
                                indicatorColor: theme.colorScheme.primary,
                                backgroundColor: theme.colorScheme.surface,
                              ),
                              skinToneConfig: SkinToneConfig(
                                dialogBackgroundColor: Color.lerp(
                                  theme.colorScheme.surface,
                                  theme.colorScheme.primaryContainer,
                                  0.75,
                                )!,
                                indicatorColor: theme.colorScheme.onSurface,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                    if (emoji != null) {
                      await AppSettings.doubleTapReaction.setItem(emoji);
                      controller.updateState();
                    }
                  },
                ),
              Divider(color: theme.dividerColor),
              ListTile(
                title: Text(
                  L10n.of(context).customEmojisAndStickers,
                  style: TextStyle(
                    color: theme.colorScheme.secondary,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              ListTile(
                title: Text(L10n.of(context).customEmojisAndStickers),
                subtitle: Text(L10n.of(context).customEmojisAndStickersBody),
                onTap: () => context.go('/rooms/settings/chat/emotes'),
                trailing: const Padding(
                  padding: EdgeInsets.all(16.0),
                  child: Icon(Icons.chevron_right_outlined),
                ),
              ),
              ListTile(
                key: const ValueKey('settings_sticker_sources'),
                title: Text(L10n.of(context).hairyStickerSources),
                subtitle: Text(L10n.of(context).hairyStickerSourcesBody),
                onTap: () => context.go('/rooms/settings/chat/sources'),
                trailing: const Padding(
                  padding: EdgeInsets.all(16.0),
                  child: Icon(Icons.chevron_right_outlined),
                ),
              ),
              ListTile(
                key: const ValueKey('settings_klipy_key'),
                title: Text(L10n.of(context).hairyGifKeyTitle),
                subtitle: Text(L10n.of(context).hairyGifKeySubtitle),
                onTap: () => showKlipyKeyDialog(context),
              ),
              SettingsSwitchListTile.adaptive(
                title: L10n.of(context).hairyGifSendTitleTitle,
                subtitle: L10n.of(context).hairyGifSendTitleSubtitle,
                setting: AppSettings.sendGifTitle,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AutoplayModeTile extends StatefulWidget {
  final String title;
  final AppSettings<String> setting;

  const _AutoplayModeTile({required this.title, required this.setting});

  @override
  State<_AutoplayModeTile> createState() => _AutoplayModeTileState();
}

class _AutoplayModeTileState extends State<_AutoplayModeTile> {
  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final labels = {
      AutoplayMode.always: l10n.autoplayAlways,
      AutoplayMode.wifi: l10n.autoplayWifiOnly,
      AutoplayMode.never: l10n.autoplayNever,
    };
    return ListTile(
      key: ValueKey('settings_${widget.setting.name}'),
      title: Text(widget.title),
      trailing: DropdownButton<AutoplayMode>(
        value: AutoplayMode.parse(widget.setting.value),
        underline: const SizedBox.shrink(),
        items: [
          for (final entry in labels.entries)
            DropdownMenuItem(value: entry.key, child: Text(entry.value)),
        ],
        onChanged: (mode) async {
          if (mode == null) return;
          await widget.setting.setItem(mode.name);
          setState(() {});
        },
      ),
    );
  }
}
