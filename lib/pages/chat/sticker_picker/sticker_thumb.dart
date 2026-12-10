// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

class StickerThumb extends StatelessWidget {
  final Client client;
  final Uri url;
  final double size;
  final bool animated;

  const StickerThumb({
    required this.client,
    required this.url,
    this.size = 112,
    this.animated = false,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: MxcImage(
        client: client,
        uri: url,
        width: size,
        height: size,
        fit: BoxFit.contain,
        animated: animated,
        isThumbnail: true,
        cacheName: 'hairy_stickers',
        cacheKey: '$url|${size.round()}|$animated',
        animationDuration: const Duration(milliseconds: 120),
        placeholder: (_) => const SizedBox.shrink(),
      ),
    );
  }
}
