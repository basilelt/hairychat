// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/hairy_stickers/sticker_service.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class StickerSources extends StatelessWidget {
  const StickerSources({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final service = HairyStickerService.of(Matrix.of(context).client);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.hairyStickerSources)),
      body: ListenableBuilder(
        listenable: service,
        builder: (context, _) {
          final sources = service.sources;
          if (sources.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  l10n.hairyStickerSourcesEmpty,
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: ListView(
                key: const ValueKey('sticker_sources_list'),
                children: [
                  for (final s in sources) ...[
                    SwitchListTile.adaptive(
                      key: ValueKey('source_room_${s.room.id}'),
                      value: s.enabled,
                      onChanged: (v) => service.setRoomEnabled(s.room.id, v),
                      secondary: Avatar(
                        mxContent: s.room.avatar,
                        name: s.room.getLocalizedDisplayname(),
                        size: 40,
                      ),
                      title: Text(
                        s.room.getLocalizedDisplayname(),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Text(
                        '${l10n.hairyUseRoomEverywhere} - ${s.packs.length}',
                      ),
                    ),
                    for (final p in s.packs)
                      SwitchListTile.adaptive(
                        key: ValueKey('source_pack_${p.id}'),
                        contentPadding: const EdgeInsets.only(
                          left: 72,
                          right: 16,
                        ),
                        dense: true,
                        value:
                            s.enabled &&
                            !service.isOptedOut(s.room.id, p.stateKey),
                        onChanged: s.enabled
                            ? (v) => service.setPackEnabled(
                                s.room.id,
                                p.stateKey,
                                v,
                              )
                            : null,
                        title: Text(p.name),
                        subtitle: Text('${p.items.length}'),
                      ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        key: ValueKey('source_manage_${s.room.id}'),
                        onPressed: () =>
                            context.go('/rooms/${s.room.id}/details/emotes'),
                        child: Text(l10n.hairyManagePacks),
                      ),
                    ),
                    const Divider(height: 1),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
