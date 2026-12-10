// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/sticker_picker/sticker_actions.dart';
import 'package:fluffychat/pages/settings_emotes/settings_emotes.dart';
import 'package:fluffychat/pages/sticker_manager/sticker_manager_view.dart';
import 'package:fluffychat/utils/file_selector.dart';
import 'package:fluffychat/utils/hairy_server_config.dart';
import 'package:fluffychat/utils/hairy_stickers/sticker_catalog.dart';
import 'package:fluffychat/utils/hairy_stickers/sticker_logic.dart';
import 'package:fluffychat/utils/hairy_stickers/sticker_service.dart';
import 'package:fluffychat/utils/hairy_stickers/sticker_writer.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_text_input_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

typedef PickedFile = ({Uint8List bytes, String name});

/// Test seam: replaces the native file dialog.
Future<List<PickedFile>> Function(BuildContext context, bool allowVideo)?
hairyFilePickerOverride;

/// Chooses the editor: the pack manager for rooms (or the first editable
/// sticker room from the server config), the legacy editor for the user pack.
class StickerManagerEntry extends StatelessWidget {
  final String? roomId;
  const StickerManagerEntry({required this.roomId, super.key});

  @override
  Widget build(BuildContext context) {
    final client = Matrix.of(context).client;
    final id = roomId;
    if (id != null) {
      final room = client.getRoomById(RoomId(id));
      return room == null
          ? EmotesSettings(roomId: id)
          : StickerManager(room: room);
    }
    final rooms = HairyStickerService.of(client).stickerRooms;
    final editable = rooms.where(canEditPacks).toList();
    if (editable.isEmpty) return EmotesSettings(roomId: id);
    return StickerManager(room: editable.first, otherRooms: editable);
  }
}

class StickerManager extends StatefulWidget {
  final Room room;
  final List<Room> otherRooms;
  const StickerManager({
    required this.room,
    this.otherRooms = const [],
    super.key,
  });

  @override
  StickerManagerController createState() => StickerManagerController();
}

class StickerManagerController extends State<StickerManager> {
  late Room room = widget.room;
  String? selectedKey;
  bool selectMode = false;
  final Set<String> selected = {};
  final Map<String, Map<String, Object?>> _local = {};
  List<String>? _localOrder;
  StreamSubscription? _syncSub;
  double? uploadProgress;
  String? uploadLabel;

  Client get client => room.client;
  HairyServerConfig get config => HairyServerConfigProvider.of(client).config;
  bool get canEdit => canEditPacks(room);
  bool get canReorderPacks =>
      hairyPackOrderWrites && canEditPacks(room, needOrder: true);

  @override
  void initState() {
    super.initState();
    _syncSub = client.onSync.stream.listen((_) {
      _local.removeWhere(
        (k, v) =>
            jsonEncode(packContent(room, k) ?? {}) == jsonEncode(v) ||
            (v.isEmpty && packContent(room, k) == null),
      );
      if (_localOrder != null && listEquals(_localOrder, readPackOrder(room))) {
        _localOrder = null;
      }
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _syncSub?.cancel();
    super.dispose();
  }

  void switchRoom(Room r) => setState(() {
    room = r;
    selectedKey = null;
    selected.clear();
  });

  Map<String, Object?>? content(String key) {
    final local = _local[key];
    if (local != null) return local.isEmpty ? null : local;
    return packContent(room, key);
  }

  List<String> get packKeys {
    final keys = {
      ...packStateKeys(room),
      ..._local.entries.where((e) => e.value.isNotEmpty).map((e) => e.key),
    }.where((k) => content(k) != null).toList();
    final order = _localOrder ?? readPackOrder(room);
    return mergePackOrder<String>(
      keys,
      order,
      (k) => k,
      fallback: (a, b) => (_name(a)).compareTo(_name(b)),
    );
  }

  String _name(String key) {
    final c = content(key);
    final n = (c?['pack'] as Map?)?['display_name'];
    return normalizeSearch(n is String ? n : key);
  }

  String packName(String key) {
    final n = (content(key)?['pack'] as Map?)?['display_name'];
    return n is String && n.isNotEmpty ? n : key;
  }

  String? get currentKey {
    final keys = packKeys;
    if (keys.isEmpty) return null;
    return keys.contains(selectedKey) ? selectedKey : keys.first;
  }

  ImagePackContent? get currentPack {
    final key = currentKey;
    final c = key == null ? null : content(key);
    return c == null
        ? null
        : BasicEvent(type: 'x', content: c).parsedImagePackContent;
  }

  List<String> get currentCodes =>
      ((content(currentKey ?? '')?['images'] as Map?)?.keys ?? const [])
          .cast<String>()
          .toList();

  Future<void> _write(String key, Map<String, Object?> next) async {
    try {
      ensurePackFits(next);
    } catch (e) {
      await _error(e);
      return;
    }
    setState(() => _local[key] = next);
    try {
      await StickerWriter(room).writePack(key, next);
    } catch (e) {
      if (mounted) setState(() => _local.remove(key));
      await _error(e);
    }
  }

  Future<void> _error(Object e, {String name = ''}) async {
    if (!mounted) return;
    final l10n = L10n.of(context);
    await showOkAlertDialog(
      context: context,
      title: hairyErrorText(l10n, e, name: name),
      okLabel: l10n.ok,
    );
  }

  void selectPack(String key) => setState(() {
    selectedKey = key;
    selected.clear();
  });

  void toggleSelectMode() => setState(() {
    selectMode = !selectMode;
    selected.clear();
  });

  void toggleSelected(String code) => setState(() {
    if (!selected.remove(code)) selected.add(code);
  });

  Future<void> renameCode(String code, String input) async {
    final key = currentKey;
    final c = key == null ? null : content(key);
    if (key == null || c == null) return;
    final newCode = sanitizeShortcode(input);
    if (newCode.isEmpty || newCode == code) return;
    if ((c['images'] as Map).containsKey(newCode)) {
      await showOkAlertDialog(
        context: context,
        title: L10n.of(context).emoteExists,
        okLabel: L10n.of(context).ok,
      );
      return;
    }
    await _write(key, renameImageInContent(c, code, newCode));
  }

  Future<void> reorderCode(String code, String before) async {
    final key = currentKey;
    final c = key == null ? null : content(key);
    if (key == null || c == null || code == before) return;
    await _write(key, moveImageWithinContent(c, code, before));
  }

  Future<void> deleteSelected() async {
    final key = currentKey;
    if (key == null || selected.isEmpty) return;
    final codes = {...selected};
    final ok = await deleteStickers(context, room, key, codes);
    if (ok) setState(selected.clear);
  }

  Future<void> moveSelected() async {
    final key = currentKey;
    if (key == null || selected.isEmpty) return;
    final ok = await moveStickers(context, room, key, {...selected});
    if (ok) setState(selected.clear);
  }

  Future<void> newPack() async {
    final l10n = L10n.of(context);
    final name = await showTextInputDialog(
      context: context,
      title: l10n.hairyNewPack,
      hintText: l10n.name,
      okLabel: l10n.create,
      cancelLabel: l10n.cancel,
    );
    if (name == null || name.trim().isEmpty) return;
    final key = uniqueShortcode(name.trim().toLowerCase(), packStateKeys(room));
    await _write(key, {
      'pack': {'display_name': name.trim()},
      'images': <String, Object?>{},
    });
    if (mounted) selectPack(key);
  }

  Future<void> renamePack() async {
    final key = currentKey;
    final c = key == null ? null : content(key);
    if (key == null || c == null) return;
    final l10n = L10n.of(context);
    final name = await showTextInputDialog(
      context: context,
      title: l10n.hairyRenamePack,
      initialText: packName(key),
      okLabel: l10n.ok,
      cancelLabel: l10n.cancel,
    );
    if (name == null || name.trim().isEmpty) return;
    await _write(key, setPackMeta(c, displayName: name.trim()));
  }

  Future<void> deletePack() async {
    final key = currentKey;
    if (key == null) return;
    final l10n = L10n.of(context);
    final ok = await showOkCancelAlertDialog(
      context: context,
      title: l10n.hairyDeletePackConfirm(packName(key)),
      okLabel: l10n.delete,
      cancelLabel: l10n.cancel,
      isDestructive: true,
    );
    if (ok != OkCancelResult.ok || !mounted) return;
    setState(() {
      _local[key] = {};
      selectedKey = null;
    });
    try {
      await StickerWriter(room).deletePack(key);
    } catch (e) {
      if (mounted) setState(() => _local.remove(key));
      await _error(e);
    }
  }

  Future<void> setUsage(String usage) async {
    final key = currentKey;
    final c = key == null ? null : content(key);
    if (key == null || c == null) return;
    await _write(
      key,
      usage == 'both'
          ? setPackMeta(c, clearUsage: true)
          : setPackMeta(c, usage: [usage]),
    );
  }

  Future<void> reorderPacks(int oldIndex, int newIndex) async {
    final keys = packKeys;
    keys.insert(newIndex, keys.removeAt(oldIndex));
    setState(() => _localOrder = keys);
    try {
      await StickerWriter(room).writeOrder(keys);
    } catch (e) {
      if (mounted) setState(() => _localOrder = null);
      await _error(e);
    }
  }

  Future<List<PickedFile>> _pick({bool allowVideo = false}) async {
    final override = hairyFilePickerOverride;
    if (override != null) return override(context, allowVideo);
    final files = await selectFiles(
      context,
      type: allowVideo ? FileType.any : FileType.image,
      allowMultiple: true,
    );
    return [
      for (final f in files) (bytes: await f.readAsBytes(), name: f.name),
    ];
  }

  Future<void> addFiles() async {
    final key = currentKey;
    if (key == null) return;
    final importUrl = config.mediaImportUrl;
    final files = await _pick(allowVideo: importUrl != null);
    if (files.isEmpty || !mounted) return;
    final l10n = L10n.of(context);
    final failures = <String>[];
    var pending = 0;
    setState(() {
      uploadProgress = 0;
      uploadLabel = l10n.hairyUploadingProgress('0', files.length.toString());
    });
    for (final (i, f) in files.indexed) {
      try {
        final ImagePackImageContent image;
        if (importUrl != null && isVideoName(f.name)) {
          image = await importVideo(client, importUrl, f.bytes, f.name);
        } else {
          final prepared = await prepareImage(f.bytes, f.name);
          image = await uploadPreparedImage(client, prepared);
        }
        final c = content(key);
        if (c == null) break;
        final taken = ((c['images'] as Map?)?.keys ?? const []).cast<String>();
        final base = f.name.contains('.')
            ? f.name.substring(0, f.name.lastIndexOf('.'))
            : f.name;
        final code = uniqueShortcode(base, taken);
        final json = image.toJson();
        json['body'] ??= code;
        final next = addImageToContent(c, code, json);
        ensurePackFits(next);
        setState(() => _local[key] = next);
        pending++;
        if (pending >= 10) {
          pending = 0;
          await StickerWriter(room).writePack(key, next);
        }
      } catch (e) {
        failures.add(hairyErrorText(l10n, e, name: f.name));
      }
      if (!mounted) return;
      setState(() {
        uploadProgress = (i + 1) / files.length;
        uploadLabel = l10n.hairyUploadingProgress(
          '${i + 1}',
          files.length.toString(),
        );
      });
    }
    final latest = _local[key];
    if (pending > 0 && latest != null) {
      try {
        await StickerWriter(room).writePack(key, latest);
      } catch (e) {
        failures.add(hairyErrorText(l10n, e));
      }
    }
    if (!mounted) return;
    setState(() {
      uploadProgress = null;
      uploadLabel = null;
    });
    if (failures.isNotEmpty) {
      await showOkAlertDialog(
        context: context,
        title: failures.join('\n'),
        okLabel: l10n.ok,
      );
    }
  }

  Future<void> setAvatar() async {
    final key = currentKey;
    final c = key == null ? null : content(key);
    if (key == null || c == null) return;
    final files = await _pick();
    if (files.isEmpty || !mounted) return;
    try {
      final prepared = await prepareImage(files.first.bytes, files.first.name);
      final image = await uploadPreparedImage(client, prepared);
      await _write(key, setPackMeta(c, avatarUrl: image.url.toString()));
    } catch (e) {
      await _error(e, name: files.first.name);
    }
  }

  bool get packEnabled {
    final key = currentKey;
    return key == null ||
        !HairyStickerService.of(client).isOptedOut(room.id, key);
  }

  Future<void> setPackEnabled(bool value) async {
    final key = currentKey;
    if (key == null) return;
    await HairyStickerService.of(client).setPackEnabled(room.id, key, value);
    if (mounted) setState(() {});
  }

  void openLegacy() => Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => EmotesSettings(roomId: room.id)));

  @override
  Widget build(BuildContext context) => StickerManagerView(this);
}
