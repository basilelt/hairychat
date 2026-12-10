// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/sticker_picker/sticker_thumb.dart';
import 'package:fluffychat/pages/sticker_manager/sticker_manager.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

class StickerManagerView extends StatelessWidget {
  final StickerManagerController c;
  const StickerManagerView(this.c, {super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final keys = c.packKeys;
    final key = c.currentKey;
    final pack = c.currentPack;
    final codes = c.currentCodes;
    final canEdit = c.canEdit;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          c.selectMode && c.selected.isNotEmpty
              ? '${c.selected.length}'
              : l10n.customEmojisAndStickers,
        ),
        actions: [
          if (canEdit && key != null)
            IconButton(
              key: const ValueKey('sticker_select_mode'),
              tooltip: l10n.hairySelectMode,
              isSelected: c.selectMode,
              icon: const Icon(Icons.checklist_outlined),
              onPressed: c.toggleSelectMode,
            ),
          if (canEdit)
            IconButton(
              key: const ValueKey('sticker_new_pack'),
              tooltip: l10n.hairyNewPack,
              icon: const Icon(Icons.create_new_folder_outlined),
              onPressed: c.newPack,
            ),
          PopupMenuButton<String>(
            onSelected: (v) {
              switch (v) {
                case 'reorder':
                  _reorderDialog(context);
                case 'sources':
                  context.go('/rooms/settings/chat/sources');
                case 'legacy':
                  c.openLegacy();
              }
            },
            itemBuilder: (_) => [
              if (c.canReorderPacks && keys.length > 1)
                PopupMenuItem(
                  value: 'reorder',
                  child: Text(l10n.hairyReorderPacks),
                ),
              PopupMenuItem(
                value: 'sources',
                child: Text(l10n.hairyStickerSources),
              ),
              PopupMenuItem(value: 'legacy', child: Text(l10n.exportEmotePack)),
            ],
          ),
        ],
      ),
      floatingActionButton: canEdit && key != null && !c.selectMode
          ? FloatingActionButton.extended(
              key: const ValueKey('sticker_add_files'),
              onPressed: c.uploadProgress == null ? c.addFiles : null,
              icon: const Icon(Icons.add_photo_alternate_outlined),
              label: Text(l10n.hairyAddFiles),
            )
          : null,
      bottomNavigationBar: c.selectMode && c.selected.isNotEmpty
          ? BottomAppBar(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  TextButton.icon(
                    key: const ValueKey('sticker_move_selected'),
                    onPressed: c.moveSelected,
                    icon: const Icon(Icons.drive_file_move_outlined),
                    label: Text(l10n.hairyMoveSelected),
                  ),
                  TextButton.icon(
                    key: const ValueKey('sticker_delete_selected'),
                    onPressed: c.deleteSelected,
                    icon: const Icon(Icons.delete_outlined),
                    label: Text(l10n.delete),
                  ),
                ],
              ),
            )
          : null,
      body: Column(
        children: [
          if (c.uploadProgress != null)
            Column(
              children: [
                LinearProgressIndicator(value: c.uploadProgress),
                Padding(
                  padding: const EdgeInsets.all(4),
                  child: Text(c.uploadLabel ?? ''),
                ),
              ],
            ),
          if (c.widget.otherRooms.length > 1)
            SizedBox(
              height: 48,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                children: [
                  for (final r in c.widget.otherRooms)
                    Padding(
                      padding: const EdgeInsets.all(4),
                      child: ChoiceChip(
                        label: Text(r.getLocalizedDisplayname()),
                        selected: r.id == c.room.id,
                        onSelected: (_) => c.switchRoom(r),
                      ),
                    ),
                ],
              ),
            ),
          if (!canEdit)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(l10n.hairyReadOnlyPacks),
            ),
          SizedBox(
            height: 56,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              children: [
                for (final k in keys)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 8,
                    ),
                    child: ChoiceChip(
                      key: ValueKey('sticker_manage_pack_$k'),
                      avatar: Avatar(
                        mxContent: _avatarOf(c, k),
                        name: c.packName(k),
                        size: 24,
                        client: c.client,
                      ),
                      label: Text(c.packName(k)),
                      selected: k == key,
                      onSelected: (_) => c.selectPack(k),
                    ),
                  ),
              ],
            ),
          ),
          if (key != null && pack != null) ...[
            _Header(c: c, pack: pack, canEdit: canEdit),
            const Divider(height: 1),
            Expanded(
              child: pack.images.isEmpty
                  ? Center(child: Text(l10n.hairyStickersEmpty))
                  : GridView.builder(
                      key: PageStorageKey('manage_grid_$key'),
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
                      itemCount: codes.length,
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 120,
                            childAspectRatio: 0.78,
                            mainAxisSpacing: 6,
                            crossAxisSpacing: 6,
                          ),
                      itemBuilder: (context, i) {
                        final code = codes[i];
                        return _Tile(
                          key: ValueKey('tile_$code'),
                          c: c,
                          code: code,
                          image: pack.images[code]!,
                          theme: theme,
                        );
                      },
                    ),
            ),
          ] else
            Expanded(
              child: Center(
                child: Text(
                  canEdit ? l10n.hairyNewPack : l10n.noEmotesFound,
                  style: theme.textTheme.titleMedium,
                ),
              ),
            ),
        ],
      ),
    );
  }

  static Uri? _avatarOf(StickerManagerController c, String key) {
    final a = (c.content(key)?['pack'] as Map?)?['avatar_url'];
    final u = a is String ? Uri.tryParse(a) : null;
    return u?.scheme == 'mxc' ? u : null;
  }

  Future<void> _reorderDialog(BuildContext context) => showDialog(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final keys = c.packKeys;
        return AlertDialog(
          title: Text(L10n.of(context).hairyReorderPacks),
          content: SizedBox(
            width: 360,
            height: 400,
            child: ReorderableListView(
              onReorderItem: (o, n) async {
                await c.reorderPacks(o, n);
                setState(() {});
              },
              children: [
                for (final k in keys)
                  ListTile(key: ValueKey(k), title: Text(c.packName(k))),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(L10n.of(context).close),
            ),
          ],
        );
      },
    ),
  );
}

class _Header extends StatelessWidget {
  final StickerManagerController c;
  final ImagePackContent pack;
  final bool canEdit;
  const _Header({required this.c, required this.pack, required this.canEdit});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final usage = pack.pack.usage;
    final current = usage == null || usage.length != 1
        ? 'both'
        : usage.first.name;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (canEdit) ...[
            IconButton(
              key: const ValueKey('sticker_rename_pack'),
              tooltip: l10n.hairyRenamePack,
              icon: const Icon(Icons.edit_outlined),
              onPressed: c.renamePack,
            ),
            IconButton(
              tooltip: l10n.hairySetPackAvatar,
              icon: const Icon(Icons.account_circle_outlined),
              onPressed: c.setAvatar,
            ),
            IconButton(
              tooltip: l10n.hairyDeletePack,
              icon: const Icon(Icons.delete_outline),
              onPressed: c.deletePack,
            ),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: 'emoticon',
                  label: Text(l10n.hairyUsageEmoticon),
                ),
                ButtonSegment(
                  value: 'sticker',
                  label: Text(l10n.hairyUsageSticker),
                ),
                ButtonSegment(value: 'both', label: Text(l10n.hairyUsageBoth)),
              ],
              selected: {current},
              onSelectionChanged: (v) => c.setUsage(v.first),
            ),
          ],
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Switch(value: c.packEnabled, onChanged: c.setPackEnabled),
              Text(l10n.hairyPackEnabled),
            ],
          ),
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  final StickerManagerController c;
  final String code;
  final ImagePackImageContent image;
  final ThemeData theme;
  const _Tile({
    required this.c,
    required this.code,
    required this.image,
    required this.theme,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final isSelected = c.selected.contains(code);
    Widget body(bool hover) => Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: isSelected
            ? theme.colorScheme.primaryContainer
            : theme.colorScheme.surfaceContainer,
        border: hover
            ? Border.all(color: theme.colorScheme.primary, width: 2)
            : null,
      ),
      padding: const EdgeInsets.all(4),
      child: Column(
        children: [
          Expanded(
            child: Stack(
              alignment: Alignment.topLeft,
              children: [
                Positioned.fill(
                  child: FittedBox(
                    child: StickerThumb(
                      client: c.client,
                      url: image.url,
                      size: 96,
                    ),
                  ),
                ),
                if (c.selectMode)
                  Icon(
                    isSelected
                        ? Icons.check_circle
                        : Icons.radio_button_unchecked,
                    size: 20,
                    color: theme.colorScheme.primary,
                  ),
              ],
            ),
          ),
          _Caption(
            code: code,
            editable: c.canEdit && !c.selectMode,
            onSubmit: (v) => c.renameCode(code, v),
          ),
        ],
      ),
    );
    final tile = GestureDetector(
      onTap: c.selectMode ? () => c.toggleSelected(code) : null,
      child: body(false),
    );
    if (!c.canEdit || c.selectMode) return tile;
    return DragTarget<String>(
      onWillAcceptWithDetails: (d) => d.data != code,
      onAcceptWithDetails: (d) => c.reorderCode(d.data, code),
      builder: (context, candidates, _) => LongPressDraggable<String>(
        data: code,
        feedback: Material(
          color: Colors.transparent,
          child: StickerThumb(client: c.client, url: image.url, size: 72),
        ),
        childWhenDragging: Opacity(opacity: 0.3, child: body(false)),
        child: body(candidates.isNotEmpty),
      ),
    );
  }
}

class _Caption extends StatefulWidget {
  final String code;
  final bool editable;
  final void Function(String) onSubmit;
  const _Caption({
    required this.code,
    required this.editable,
    required this.onSubmit,
  });

  @override
  State<_Caption> createState() => _CaptionState();
}

class _CaptionState extends State<_Caption> {
  bool _editing = false;
  late final _controller = TextEditingController(text: widget.code);
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus && _editing) _submit();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _submit() {
    final v = _controller.text;
    setState(() => _editing = false);
    if (v != widget.code) widget.onSubmit(v);
  }

  @override
  Widget build(BuildContext context) {
    if (_editing) {
      return SizedBox(
        height: 28,
        child: TextField(
          controller: _controller,
          focusNode: _focus,
          autofocus: true,
          style: Theme.of(context).textTheme.bodySmall,
          decoration: const InputDecoration(
            isDense: true,
            contentPadding: EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          ),
          onSubmitted: (_) => _submit(),
        ),
      );
    }
    return InkWell(
      onTap: widget.editable
          ? () {
              _controller.text = widget.code;
              setState(() => _editing = true);
            }
          : null,
      child: SizedBox(
        height: 24,
        child: Center(
          child: Text(
            widget.code,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ),
    );
  }
}
