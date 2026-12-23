// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:collection/collection.dart' show IterableExtension;
import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

class MessageReactions extends StatelessWidget {
  final Event event;
  final Timeline timeline;

  const MessageReactions(this.event, this.timeline, {super.key});

  @override
  Widget build(BuildContext context) {
    final allReactionEvents = event.aggregatedEvents(
      timeline,
      RelationshipTypes.reaction,
    );
    final reactionMap = <String, _ReactionEntry>{};
    final client = Matrix.of(context).client;

    for (final e in allReactionEvents) {
      final key = e.content
          .tryGetMap<String, Object?>('m.relates_to')
          ?.tryGet<String>('key');
      if (key != null) {
        if (!reactionMap.containsKey(key)) {
          reactionMap[key] = _ReactionEntry(
            key: key,
            shortcode: e.content.tryGet<String>(
              'com.beeper.reaction.shortcode',
            ),
            count: 0,
            reacted: false,
            reactors: [],
          );
        }
        reactionMap[key]!.count++;
        reactionMap[key]!.reactors!.add(e.senderFromMemoryOrFallback);
        reactionMap[key]!.reacted |= e.senderId == e.room.client.userID;
        reactionMap[key]!.sending |= e.status.isSending;
      }
    }

    final reactionList = reactionMap.values.toList();
    reactionList.sort((a, b) => b.count - a.count > 0 ? 1 : -1);
    final ownMessage = event.senderId == event.room.client.userID;
    return SelectionContainer.disabled(
      child: Wrap(
        spacing: 4.0,
        runSpacing: 4.0,
        alignment: ownMessage ? WrapAlignment.end : WrapAlignment.start,
        children: [
          ...reactionList.map(
            (r) => _Reaction(
              reactionKey: r.key,
              count: r.count,
              reacted: r.reacted,
              sending: r.sending,
              reactorNames: r.reactors!
                  .map(
                    (u) => u.id == client.userID
                        ? L10n.of(context).you
                        : u.calcDisplayname(),
                  )
                  .toList(),
              onTap: () {
                if (r.reacted) {
                  final evt = allReactionEvents.firstWhereOrNull(
                    (e) =>
                        e.senderId == e.room.client.userID &&
                        e.content.tryGetMap('m.relates_to')?['key'] == r.key,
                  );
                  if (evt != null) {
                    if (evt.status.isSending) return;
                    showFutureLoadingDialog(
                      context: context,
                      future: evt.status.isSent
                          ? evt.redactEvent
                          : evt.cancelSend,
                    );
                  }
                } else {
                  event.room.sendReaction(
                    event.eventId,
                    r.key,
                    shortcode: r.shortcode,
                  );
                }
              },
              onLongPress: () async => await _AdaptableReactorsDialog(
                client: client,
                reactionEntry: r,
              ).show(context),
              onSecondaryTap: () async => await _AdaptableReactorsDialog(
                client: client,
                reactionEntry: r,
              ).show(context),
            ),
          ),
        ],
      ),
    );
  }
}

class _Reaction extends StatelessWidget {
  final String reactionKey;
  final int count;
  final bool? reacted;
  final bool sending;
  final List<String> reactorNames;
  final void Function()? onTap;
  final void Function()? onLongPress;
  final void Function()? onSecondaryTap;

  const _Reaction({
    required this.reactionKey,
    required this.count,
    required this.reacted,
    required this.sending,
    required this.reactorNames,
    required this.onTap,
    required this.onLongPress,
    required this.onSecondaryTap,
  });

  static const _maxTooltipNames = 10;

  String _reactorsText(BuildContext context) {
    final shown = reactorNames.take(_maxTooltipNames).join(', ');
    final more = reactorNames.length - _maxTooltipNames;
    return more > 0 ? '$shown ${L10n.of(context).andCountMore(more)}' : shown;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const textStyle = TextStyle(fontSize: 14);
    Widget content;
    if (reactionKey.startsWith('mxc://')) {
      content = MxcImage(
        uri: Uri.parse(reactionKey),
        width: 20,
        height: 20,
        animated: false,
        isThumbnail: false,
      );
    } else {
      var renderKey = Characters(reactionKey);
      if (renderKey.length > 10) {
        renderKey = renderKey.getRange(0, 9) + Characters('…');
      }
      content = Text(renderKey.toString(), style: textStyle);
      if (PlatformInfos.isCupertinoStyle && renderKey.length == 1) {
        // Apple Color Emoji glyphs end with ~0.27em of empty advance and sit
        // ~0.1em low, which pushes the emoji off the pill's center.
        content = Transform.translate(
          offset: Offset(
            textStyle.fontSize! * 0.135,
            -textStyle.fontSize! * 0.05,
          ),
          child: content,
        );
      }
    }
    final reaction = InkWell(
      onTap: () => onTap != null ? onTap!() : null,
      onLongPress: () => onLongPress != null ? onLongPress!() : null,
      onSecondaryTap: () => onSecondaryTap != null ? onSecondaryTap!() : null,
      borderRadius: BorderRadius.circular(AppConfig.borderRadius / 2),
      child: Container(
        decoration: BoxDecoration(
          color: theme.colorScheme.secondaryContainer,
          border: Border.all(
            color: reacted == true
                ? theme.colorScheme.secondary
                : theme.colorScheme.secondaryContainer,
            width: 1,
          ),
          borderRadius: BorderRadius.circular(AppConfig.borderRadius / 2),
        ),
        height: 24,
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: Row(
          mainAxisSize: .min,
          spacing: 2,
          children: [
            content,
            if (count > 1) Text(count.toString(), style: textStyle),
          ],
        ),
      ),
    );
    if (sending) {
      return Tooltip(message: L10n.of(context).sending, child: reaction);
    }
    return Tooltip(
      triggerMode: TooltipTriggerMode.manual,
      waitDuration: const Duration(milliseconds: 300),
      richMessage: TextSpan(
        children: [
          if (reactionKey.startsWith('mxc://'))
            WidgetSpan(
              child: MxcImage(
                uri: Uri.parse(reactionKey),
                width: 32,
                height: 32,
                animated: false,
                isThumbnail: false,
              ),
            )
          else
            TextSpan(text: reactionKey, style: const TextStyle(fontSize: 24)),
          const TextSpan(text: '\n'),
          TextSpan(text: _reactorsText(context)),
        ],
      ),
      textAlign: TextAlign.center,
      child: reaction,
    );
  }
}

class _ReactionEntry {
  String key;
  String? shortcode;
  int count;
  bool reacted;
  bool sending = false;
  List<User>? reactors;

  _ReactionEntry({
    required this.key,
    required this.shortcode,
    required this.count,
    required this.reacted,
    this.reactors,
  });
}

class _AdaptableReactorsDialog extends StatelessWidget {
  final Client? client;
  final _ReactionEntry? reactionEntry;

  const _AdaptableReactorsDialog({this.client, this.reactionEntry});

  Future<bool?> show(BuildContext context) => showDialog(
    context: context,
    builder: (context) => this,
    barrierDismissible: true,
    useRootNavigator: false,
  );

  @override
  Widget build(BuildContext context) {
    final body = SingleChildScrollView(
      child: Wrap(
        spacing: 8.0,
        runSpacing: 4.0,
        alignment: WrapAlignment.center,
        children: <Widget>[
          for (final reactor in reactionEntry!.reactors!)
            Chip(
              avatar: Avatar(
                mxContent: reactor.avatarUrl,
                name: reactor.displayName,
                client: client,
                presenceUserId: reactor.stateKey,
              ),
              label: Text(reactor.calcDisplayname()),
            ),
        ],
      ),
    );

    final title = Center(child: Text(reactionEntry!.key));

    return AlertDialog(title: title, content: body);
  }
}
