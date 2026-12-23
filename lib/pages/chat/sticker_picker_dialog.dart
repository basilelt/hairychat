// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/pages/chat/sticker_picker/sticker_picker.dart';
import 'package:fluffychat/utils/hairy_stickers/sticker_catalog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

class StickerPickerDialog extends StatelessWidget {
  final Room room;
  final ImagePackUsage usage;
  final void Function(ImagePackImageContent sticker, String shortcode)
  onSelected;
  final void Function(StickerItem)? onItemSelected;

  const StickerPickerDialog({
    required this.onSelected,
    required this.room,
    this.onItemSelected,
    this.usage = ImagePackUsage.sticker,
    super.key,
  });

  @override
  Widget build(BuildContext context) => HairyStickerPicker(
    room: room,
    usage: usage,
    onSelected: onSelected,
    onItemSelected: onItemSelected,
  );
}
