// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/hairy_stickers/sticker_catalog.dart';
import 'package:fluffychat/utils/hairy_stickers/sticker_logic.dart';
import 'package:fluffychat/utils/hairy_stickers/sticker_writer.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_text_input_dialog.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

String hairyErrorText(L10n l10n, Object e, {String name = ''}) {
  if (e is PackTooLargeException) {
    return l10n.hairyPackTooLarge(e.bytes.toString(), maxPackBytes.toString());
  }
  if (e is PartialPackWriteException) return l10n.hairyPartialWrite;
  if (e is UploadRejectedException) {
    return switch (e.reason) {
      'animated_too_large' => l10n.hairyUploadAnimatedTooLarge(name),
      'too_large' => l10n.hairyUploadTooLarge(name),
      'not_image' => l10n.hairyUploadNotImage(name),
      _ => l10n.hairyUploadFailed(name, e.reason),
    };
  }
  return e.toString();
}

Future<bool> runPackWrite(
  BuildContext context,
  Future<void> Function() action,
) async {
  final l10n = L10n.of(context);
  final result = await showFutureLoadingDialog<String?>(
    context: context,
    future: () async {
      try {
        await action();
        return null;
      } catch (e) {
        return hairyErrorText(l10n, e);
      }
    },
  );
  final message = result.result;
  if (message != null && context.mounted) {
    await showOkAlertDialog(
      context: context,
      title: message,
      okLabel: l10n.close,
    );
    return false;
  }
  return !result.isError;
}

Map<String, Object?>? _content(Room room, String stateKey) =>
    packContent(room, stateKey);

Future<void> renameSticker(
  BuildContext context,
  Room room,
  String stateKey,
  String code,
) async {
  final l10n = L10n.of(context);
  final input = await showTextInputDialog(
    context: context,
    title: l10n.hairyStickersRename,
    initialText: code,
    okLabel: l10n.ok,
    cancelLabel: l10n.cancel,
  );
  if (input == null || !context.mounted) return;
  final newCode = sanitizeShortcode(input);
  if (newCode.isEmpty || newCode == code) return;
  final content = _content(room, stateKey);
  if (content == null) return;
  final images = (content['images'] as Map?) ?? const {};
  if (images.containsKey(newCode)) {
    await showOkAlertDialog(
      context: context,
      title: l10n.emoteExists,
      okLabel: l10n.ok,
    );
    return;
  }
  await runPackWrite(
    context,
    () => StickerWriter(
      room,
    ).writePack(stateKey, renameImageInContent(content, code, newCode)),
  );
}

typedef AppliedPacks = Map<String, Map<String, Object?>>;

Future<AppliedPacks?> deleteStickers(
  BuildContext context,
  Room room,
  String stateKey,
  Set<String> codes,
) async {
  final l10n = L10n.of(context);
  final ok = await showOkCancelAlertDialog(
    context: context,
    title: l10n.hairyStickersDeleteConfirm(codes.length.toString()),
    okLabel: l10n.delete,
    cancelLabel: l10n.cancel,
    isDestructive: true,
  );
  if (ok != OkCancelResult.ok || !context.mounted) return null;
  final content = _content(room, stateKey);
  if (content == null) return null;
  final next = removeImagesFromContent(content, codes);
  final done = await runPackWrite(
    context,
    () => StickerWriter(room).writePack(stateKey, next),
  );
  return done ? {stateKey: next} : null;
}

Future<AppliedPacks?> moveStickers(
  BuildContext context,
  Room room,
  String fromKey,
  Set<String> codes,
) async {
  final l10n = L10n.of(context);
  final targets = <MapEntry<String, String>>[];
  for (final key in packStateKeys(room)) {
    if (key == fromKey) continue;
    final view = buildPackView(room, key);
    if (view != null) targets.add(MapEntry(key, view.name));
  }
  if (targets.isEmpty) return null;
  final target = await showModalBottomSheet<String>(
    context: context,
    builder: (context) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          ListTile(title: Text(l10n.hairyStickersMove)),
          for (final t in targets)
            ListTile(
              leading: const Icon(Icons.folder_outlined),
              title: Text(t.value),
              onTap: () => Navigator.of(context).pop(t.key),
            ),
        ],
      ),
    ),
  );
  if (target == null || !context.mounted) return null;
  final from = _content(room, fromKey);
  final to = _content(room, target);
  if (from == null || to == null) return null;
  final fromImages = (from['images'] as Map).cast<String, Object?>();
  var newTo = to;
  final taken = ((to['images'] as Map?)?.keys ?? const [])
      .cast<String>()
      .toSet();
  for (final code in codes) {
    final image = fromImages[code];
    if (image is! Map) continue;
    final newCode = uniqueShortcode(code, taken);
    taken.add(newCode);
    newTo = addImageToContent(newTo, newCode, image.cast<String, Object?>());
  }
  final newFrom = removeImagesFromContent(from, codes);
  final done = await runPackWrite(context, () async {
    final w = StickerWriter(room);
    await w.writePack(target, newTo);
    await w.writePack(fromKey, newFrom);
  });
  return done ? {target: newTo, fromKey: newFrom} : null;
}
