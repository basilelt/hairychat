// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/sticker_picker/sticker_actions.dart';
import 'package:fluffychat/pages/chat/sticker_picker/sticker_thumb.dart';
import 'package:fluffychat/utils/hairy_stickers/sticker_catalog.dart';
import 'package:fluffychat/utils/hairy_stickers/sticker_service.dart';
import 'package:fluffychat/utils/url_launcher.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

const _recentTab = '__recent__';

class HairyStickerPicker extends StatefulWidget {
  final Room room;
  final ImagePackUsage usage;
  final void Function(ImagePackImageContent sticker, String shortcode)
  onSelected;
  final void Function(StickerItem)? onItemSelected;

  const HairyStickerPicker({
    required this.room,
    required this.usage,
    required this.onSelected,
    this.onItemSelected,
    super.key,
  });

  @override
  State<HairyStickerPicker> createState() => _HairyStickerPickerState();
}

class _HairyStickerPickerState extends State<HairyStickerPicker> {
  final _search = TextEditingController();
  String? _tab;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _select(HairyStickerService service, StickerItem item) {
    if (widget.usage == ImagePackUsage.sticker) service.addRecent(item);
    final cb = widget.onItemSelected;
    cb == null ? widget.onSelected(item.toContent(), item.shortcode) : cb(item);
  }

  Future<void> _preview(
    BuildContext context,
    HairyStickerService service,
    StickerItem item,
  ) async {
    final room = widget.room.client.getRoomById(RoomId(item.roomId));
    final canEdit = room != null && canEditPacks(room);
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 240,
                child: StickerThumb(
                  client: widget.room.client,
                  url: item.url,
                  size: 240,
                  animated: true,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                ':${item.shortcode}:',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (item.body != null && item.body != item.shortcode)
                Text(item.body!),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: () => Navigator.of(context).pop('send'),
                    icon: const Icon(Icons.send_outlined),
                    label: Text(L10n.of(context).send),
                  ),
                  if (canEdit) ...[
                    OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).pop('rename'),
                      icon: const Icon(Icons.edit_outlined),
                      label: Text(L10n.of(context).hairyStickersRename),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).pop('move'),
                      icon: const Icon(Icons.drive_file_move_outlined),
                      label: Text(L10n.of(context).hairyStickersMove),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).pop('delete'),
                      icon: const Icon(Icons.delete_outlined),
                      label: Text(L10n.of(context).delete),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (action == null || !context.mounted) return;
    switch (action) {
      case 'send':
        _select(service, item);
      case 'rename':
        await renameSticker(context, room!, item.stateKey, item.shortcode);
      case 'move':
        await moveStickers(context, room!, item.stateKey, {item.shortcode});
      case 'delete':
        await deleteStickers(context, room!, item.stateKey, {item.shortcode});
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final service = HairyStickerService.of(widget.room.client);
    return Material(
      color: theme.colorScheme.onInverseSurface,
      child: ListenableBuilder(
        listenable: service,
        builder: (context, _) {
          final packs = service.packsFor(widget.room, widget.usage);
          final recents = widget.usage == ImagePackUsage.sticker
              ? service.recents
              : const <StickerItem>[];
          if (packs.isEmpty && recents.isEmpty) return _empty(context);
          final query = _search.text;
          final searching = query.trim().isNotEmpty;
          final validTabs = {
            if (recents.isNotEmpty) _recentTab,
            for (final p in packs) p.id,
          };
          final tab = validTabs.contains(_tab)
              ? _tab!
              : (recents.isNotEmpty ? _recentTab : packs.first.id);
          final List<StickerItem> items;
          if (searching) {
            items = service.searchFor(widget.room, query, widget.usage);
          } else if (tab == _recentTab) {
            items = recents;
          } else {
            items = packs.firstWhere((p) => p.id == tab).itemsFor(widget.usage);
          }
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                child: TextField(
                  controller: _search,
                  decoration: InputDecoration(
                    isDense: true,
                    filled: true,
                    fillColor: theme.colorScheme.secondaryContainer,
                    border: OutlineInputBorder(
                      borderSide: BorderSide.none,
                      borderRadius: BorderRadius.circular(99),
                    ),
                    hintText: L10n.of(context).search,
                    prefixIcon: const Icon(Icons.search_outlined),
                    suffixIcon: searching
                        ? IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () => setState(_search.clear),
                          )
                        : null,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              if (!searching)
                SizedBox(
                  height: 52,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    children: [
                      if (recents.isNotEmpty)
                        _TabButton(
                          key: const ValueKey('sticker_tab_recent'),
                          selected: tab == _recentTab,
                          tooltip: L10n.of(context).hairyStickersRecent,
                          onTap: () => setState(() => _tab = _recentTab),
                          child: const Icon(Icons.history),
                        ),
                      for (final p in packs)
                        _TabButton(
                          key: ValueKey('sticker_tab_${p.id}'),
                          selected: tab == p.id,
                          tooltip: p.name,
                          onTap: () => setState(() => _tab = p.id),
                          child: Avatar(
                            mxContent: p.avatar,
                            name: p.name,
                            size: 32,
                            client: widget.room.client,
                          ),
                        ),
                    ],
                  ),
                ),
              Expanded(
                child: items.isEmpty
                    ? Center(
                        child: Text(
                          searching
                              ? L10n.of(context).hairyStickersNoResults
                              : L10n.of(context).hairyStickersEmpty,
                        ),
                      )
                    : GridView.builder(
                        key: PageStorageKey('sticker_grid_$tab$searching'),
                        padding: const EdgeInsets.all(8),
                        itemCount: items.length,
                        gridDelegate:
                            const SliverGridDelegateWithMaxCrossAxisExtent(
                              maxCrossAxisExtent: 112,
                              mainAxisSpacing: 6,
                              crossAxisSpacing: 6,
                            ),
                        itemBuilder: (context, i) {
                          final item = items[i];
                          return Semantics(
                            label: item.body ?? item.shortcode,
                            button: true,
                            child: InkWell(
                              key: ValueKey('sticker_${item.url}'),
                              borderRadius: BorderRadius.circular(
                                AppConfig.borderRadius / 2,
                              ),
                              onTap: () => _select(service, item),
                              onLongPress: () =>
                                  _preview(context, service, item),
                              child: FittedBox(
                                child: StickerThumb(
                                  client: widget.room.client,
                                  url: item.url,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _empty(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(L10n.of(context).noEmotesFound),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () => UrlLauncher(
            context,
            AppConfig.howDoIGetStickersTutorial,
          ).launchUrl(),
          icon: const Icon(Icons.explore_outlined),
          label: Text(L10n.of(context).discover),
        ),
      ],
    ),
  );
}

class _TabButton extends StatelessWidget {
  final bool selected;
  final String tooltip;
  final VoidCallback onTap;
  final Widget child;

  const _TabButton({
    required this.selected,
    required this.tooltip,
    required this.onTap,
    required this.child,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          width: 48,
          margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: selected ? theme.colorScheme.primaryContainer : null,
          ),
          alignment: Alignment.center,
          child: child,
        ),
      ),
    );
  }
}
