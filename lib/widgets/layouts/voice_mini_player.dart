// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/audio_player.dart';
import 'package:fluffychat/utils/voice/voice_player_controller.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:fluffychat/widgets/play_pause_icon.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

class VoiceMiniPlayerOverlay extends StatelessWidget {
  final Widget child;
  final VoicePlayerController? controller;
  const VoiceMiniPlayerOverlay({
    required this.child,
    this.controller,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final voice = controller ?? VoicePlayerController.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([voice.track, voice.bubbleRevision]),
      builder: (context, _) {
        final event = voice.track.value?.event;
        final show = event != null && !voice.isBubbleMounted(event.eventId);
        final media = MediaQuery.of(context);
        return Column(
          children: [
            if (show) VoiceMiniPlayer(event: event, voice: voice),
            Expanded(
              child: MediaQuery(
                data: show ? media.removePadding(removeTop: true) : media,
                child: child,
              ),
            ),
          ],
        );
      },
    );
  }
}

class VoiceMiniPlayer extends StatelessWidget {
  final Event event;
  final VoicePlayerController voice;
  const VoiceMiniPlayer({required this.event, required this.voice, super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sender = event.senderFromMemoryOrFallback;
    final name = sender.calcDisplayname();
    return Material(
      key: const ValueKey('voice-mini-player'),
      color: theme.colorScheme.surfaceContainerHigh,
      child: SafeArea(
        bottom: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              onTap: () => FluffyChatApp.router.go(
                '/rooms/${event.room.id}?event=${event.eventId}',
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: SizedBox(
                  height: 48,
                  child: Row(
                    children: [
                      Avatar(
                        mxContent: sender.avatarUrl,
                        name: name,
                        size: 32,
                        client: event.room.client,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              event.room.getLocalizedDisplayname(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      ListenableBuilder(
                        listenable: Listenable.merge([
                          voice.track,
                          voice.playing,
                          voice.speed,
                        ]),
                        builder: (context, _) {
                          final loading = voice.track.value?.loading ?? false;
                          return Row(
                            children: [
                              InkWell(
                                key: const ValueKey('voice-mini-speed'),
                                borderRadius: BorderRadius.circular(16),
                                onTap: voice.cycleSpeed,
                                child: Padding(
                                  padding: const EdgeInsets.all(8),
                                  child: Text(
                                    '${formatVoiceSpeed(voice.speed.value)}x',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ),
                              if (loading)
                                const SizedBox(
                                  width: 48,
                                  height: 48,
                                  child: Padding(
                                    padding: EdgeInsets.all(14),
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  ),
                                )
                              else
                                IconButton(
                                  key: const ValueKey('voice-mini-play'),
                                  onPressed: voice.toggle,
                                  icon: PlayPauseIcon(
                                    playing: voice.playing.value,
                                  ),
                                ),
                              IconButton(
                                key: const ValueKey('voice-mini-close'),
                                onPressed: voice.close,
                                icon: Icon(
                                  Icons.close_outlined,
                                  semanticLabel: L10n.of(context).close,
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
            _MiniProgress(voice: voice, color: theme.colorScheme.primary),
          ],
        ),
      ),
    );
  }
}

class _MiniProgress extends StatelessWidget {
  final VoicePlayerController voice;
  final Color color;
  const _MiniProgress({required this.voice, required this.color});

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        size: const Size(double.infinity, 2),
        painter: _ProgressPainter(voice, color),
      ),
    );
  }
}

class _ProgressPainter extends CustomPainter {
  final VoicePlayerController voice;
  final Color color;
  _ProgressPainter(this.voice, this.color)
    : super(repaint: Listenable.merge([voice.position, voice.duration]));

  @override
  void paint(Canvas canvas, Size size) {
    final total = voice.duration.value?.inMilliseconds ?? 0;
    if (total <= 0) return;
    final fraction = (voice.position.value.inMilliseconds / total).clamp(
      0.0,
      1.0,
    );
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width * fraction, size.height),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_ProgressPainter old) =>
      old.voice != voice || old.color != color;
}
