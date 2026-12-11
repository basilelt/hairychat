// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/utils/file_description.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';
import 'package:fluffychat/utils/url_launcher.dart';
import 'package:fluffychat/utils/voice/voice_player_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_linkify/flutter_linkify.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../../utils/matrix_sdk_extensions/event_extension.dart';
import '../../../widgets/play_pause_icon.dart';

class AudioPlayerWidget extends StatefulWidget {
  final Color color;
  final Color linkColor;
  final double fontSize;
  final Event event;
  final Widget? footer;

  static const int wavesCount = 40;

  const AudioPlayerWidget(
    this.event, {
    required this.color,
    required this.linkColor,
    required this.fontSize,
    this.footer,
    super.key,
  });

  @override
  AudioPlayerState createState() => AudioPlayerState();
}

class AudioPlayerState extends State<AudioPlayerWidget> {
  static const double buttonSize = 36;

  final VoicePlayerController _voice = VoicePlayerController.instance;
  final ValueNotifier<double> _progress = ValueNotifier(0);
  final ValueNotifier<String> _timeText = ValueNotifier('');
  late final List<int> _waveform;
  late final int _maxWaveForm;
  Duration? _eventDuration;
  bool _isCurrent = false;

  String get _eventId => widget.event.eventId;

  @override
  void initState() {
    super.initState();
    final wave = _readWaveform();
    _waveform = wave.$1;
    _maxWaveForm = wave.$2;
    final ms = widget.event.content
        .tryGetMap<String, Object?>('info')
        ?.tryGet<int>('duration');
    if (ms != null) _eventDuration = Duration(milliseconds: ms);
    _voice.bubbleMounted(_eventId);
    _voice.track.addListener(_onTrack);
    _voice.playedRevision.addListener(_refreshIdle);
    _onTrack();
    _voice.ensureReady();
  }

  @override
  void dispose() {
    _voice.bubbleUnmounted(_eventId);
    _voice.track.removeListener(_onTrack);
    _voice.playedRevision.removeListener(_refreshIdle);
    _detachPosition();
    _progress.dispose();
    _timeText.dispose();
    super.dispose();
  }

  void _onTrack() {
    final current = _voice.currentEventId == _eventId;
    if (current == _isCurrent) return;
    _isCurrent = current;
    if (current) {
      _voice.position.addListener(_onPosition);
      _voice.duration.addListener(_onPosition);
      _onPosition();
    } else {
      _detachPosition();
      _refreshIdle();
    }
  }

  void _detachPosition() {
    _voice.position.removeListener(_onPosition);
    _voice.duration.removeListener(_onPosition);
  }

  void _onPosition() {
    final total = _voice.duration.value ?? _eventDuration;
    final pos = _voice.position.value;
    _progress.value = total == null || total.inMilliseconds == 0
        ? 0
        : (pos.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
    _timeText.value = pos.minuteSecondString;
  }

  void _refreshIdle() {
    if (_isCurrent) return;
    final saved = _voice.savedPosition(widget.event);
    final total = _eventDuration;
    _progress.value = total == null || total.inMilliseconds == 0
        ? 0
        : (saved.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
    _timeText.value = saved > Duration.zero
        ? saved.minuteSecondString
        : (total ?? Duration.zero).minuteSecondString;
  }

  void _onError(Object e, StackTrace s) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(e.toLocalizedString(context))));
  }

  Future<void> _onButtonTap() => _voice.play(widget.event, onError: _onError);

  Future<void> _onSeek(double fraction) async {
    if (_isCurrent) {
      await _voice.seekFraction(fraction);
      return;
    }
    final total = _eventDuration;
    if (total == null) return;
    await _voice.saveScrubPosition(widget.event, total * fraction);
  }

  (List<int>, int) _readWaveform() {
    var max = 1024;
    final eventWaveForm = widget.event.content
        .tryGetMap<String, Object?>('org.matrix.msc1767.audio')
        ?.tryGetList<int>('waveform');
    if (eventWaveForm == null || eventWaveForm.isEmpty) {
      return (List.filled(AudioPlayerWidget.wavesCount, 96), 256);
    }
    // Newer versions of this MSC define 256 as the maximum instead of 1024.
    // Hard to determine which version we should follow. At the time of writing
    // this, Element X still sends 1024 while Mautrix WhatsApp uses 256.
    // https://github.com/matrix-org/matrix-spec-proposals/blob/travis/msc/audio-waveform/proposals/3246-audio-waveform.md#unstable-prefix
    if (!eventWaveForm.any((value) => value > 256)) max = 256;

    while (eventWaveForm.length < AudioPlayerWidget.wavesCount) {
      for (var i = 0; i < eventWaveForm.length; i = i + 2) {
        eventWaveForm.insert(i, eventWaveForm[i]);
      }
    }
    var i = 0;
    final step = (eventWaveForm.length / AudioPlayerWidget.wavesCount).round();
    while (eventWaveForm.length > AudioPlayerWidget.wavesCount) {
      eventWaveForm.removeAt(i);
      i = (i + step) % AudioPlayerWidget.wavesCount;
    }
    return (eventWaveForm.map((i) => i > max ? max : i).toList(), max);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fileDescription = widget.event.fileDescription;
    final isOwn = widget.event.senderId == widget.event.room.client.userID;

    return Padding(
      padding: EdgeInsets.all(FluffyThemes.compact ? 8.0 : 12.0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: FluffyThemes.columnWidth,
            ),
            child: ListenableBuilder(
              listenable: Listenable.merge([
                _voice.track,
                _voice.playing,
                _voice.speed,
                _voice.playedRevision,
                _voice.downloadProgress,
              ]),
              builder: (context, _) {
                final track = _voice.track.value;
                final current = track?.event.eventId == _eventId;
                final loading = current && track!.loading;
                final playing = current && !loading && _voice.playing.value;
                final unplayed = !_voice.isPlayed(widget.event);
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    SizedBox(
                      width: buttonSize,
                      height: buttonSize,
                      child: loading
                          ? CircularProgressIndicator(
                              strokeWidth: 2,
                              color: widget.color,
                              value: _voice.downloadProgress.value,
                            )
                          : InkWell(
                              borderRadius: BorderRadius.circular(64),
                              onLongPress: () => widget.event.saveFile(context),
                              onTap: _onButtonTap,
                              child: Material(
                                color: widget.color.withAlpha(64),
                                borderRadius: BorderRadius.circular(64),
                                child: Center(
                                  child: PlayPauseIcon(
                                    playing: playing,
                                    color: widget.color,
                                  ),
                                ),
                              ),
                            ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: VoiceWaveformScrubber(
                        waveform: _waveform,
                        maxValue: _maxWaveForm,
                        color: widget.color,
                        thumbColor: isOwn
                            ? theme.colorScheme.onPrimary
                            : theme.colorScheme.primary,
                        progress: _progress,
                        onSeek: _onSeek,
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 36,
                      child: ValueListenableBuilder<String>(
                        valueListenable: _timeText,
                        builder: (context, text, _) => Text(
                          text,
                          style: TextStyle(color: widget.color, fontSize: 12),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    AnimatedCrossFade(
                      firstChild: Padding(
                        padding: const EdgeInsets.only(right: 8.0),
                        child: Stack(
                          children: [
                            Icon(Icons.mic_none_outlined, color: widget.color),
                            if (unplayed)
                              Positioned(
                                right: 0,
                                top: 0,
                                child: Container(
                                  key: const ValueKey('voice-unplayed-dot'),
                                  width: 9,
                                  height: 9,
                                  decoration: const BoxDecoration(
                                    color: Colors.green,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      secondChild: Material(
                        color: widget.color.withAlpha(64),
                        borderRadius: BorderRadius.circular(
                          AppConfig.borderRadius,
                        ),
                        child: InkWell(
                          key: const ValueKey('voice-speed-button'),
                          borderRadius: BorderRadius.circular(
                            AppConfig.borderRadius,
                          ),
                          onTap: _voice.cycleSpeed,
                          child: SizedBox(
                            width: 32,
                            height: 20,
                            child: Center(
                              child: Text(
                                '${formatVoiceSpeed(_voice.speed.value)}x',
                                style: TextStyle(
                                  color: widget.color,
                                  fontSize: 9,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      alignment: Alignment.center,
                      crossFadeState: current
                          ? CrossFadeState.showSecond
                          : CrossFadeState.showFirst,
                      duration: FluffyThemes.animationDuration,
                    ),
                  ],
                );
              },
            ),
          ),
          if (widget.footer != null) widget.footer!,
          if (fileDescription != null) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Linkify(
                text: fileDescription,
                textScaleFactor: MediaQuery.textScalerOf(context).scale(1),
                style: TextStyle(
                  color: widget.color,
                  fontSize: widget.fontSize,
                ),
                options: const LinkifyOptions(humanize: false),
                linkStyle: TextStyle(
                  color: widget.linkColor,
                  fontSize: widget.fontSize,
                  decoration: TextDecoration.underline,
                  decorationColor: widget.linkColor,
                ),
                onOpen: (url) => UrlLauncher(context, url.url).launchUrl(),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

String formatVoiceSpeed(double speed) =>
    speed == speed.roundToDouble() ? '${speed.round()}' : '$speed';

class VoiceWaveformScrubber extends StatefulWidget {
  final List<int> waveform;
  final int maxValue;
  final Color color;
  final Color thumbColor;
  final ValueListenable<double> progress;
  final void Function(double fraction) onSeek;

  const VoiceWaveformScrubber({
    required this.waveform,
    required this.maxValue,
    required this.color,
    required this.thumbColor,
    required this.progress,
    required this.onSeek,
    super.key,
  });

  @override
  State<VoiceWaveformScrubber> createState() => _VoiceWaveformScrubberState();
}

class _VoiceWaveformScrubberState extends State<VoiceWaveformScrubber> {
  final ValueNotifier<double?> _drag = ValueNotifier(null);

  @override
  void dispose() {
    _drag.dispose();
    super.dispose();
  }

  double _fraction(double dx, double width) =>
      width <= 0 ? 0 : (dx / width).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          key: const ValueKey('voice-waveform'),
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => widget.onSeek(_fraction(d.localPosition.dx, width)),
          onHorizontalDragStart: (d) =>
              _drag.value = _fraction(d.localPosition.dx, width),
          onHorizontalDragUpdate: (d) =>
              _drag.value = _fraction(d.localPosition.dx, width),
          onHorizontalDragEnd: (_) {
            final value = _drag.value;
            _drag.value = null;
            if (value != null) widget.onSeek(value);
          },
          onHorizontalDragCancel: () => _drag.value = null,
          child: RepaintBoundary(
            child: CustomPaint(
              size: Size(width, 32),
              painter: _WaveformPainter(
                waveform: widget.waveform,
                maxValue: widget.maxValue,
                color: widget.color,
                thumbColor: widget.thumbColor,
                progress: widget.progress,
                drag: _drag,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _WaveformPainter extends CustomPainter {
  final List<int> waveform;
  final int maxValue;
  final Color color;
  final Color thumbColor;
  final ValueListenable<double> progress;
  final ValueListenable<double?> drag;

  _WaveformPainter({
    required this.waveform,
    required this.maxValue,
    required this.color,
    required this.thumbColor,
    required this.progress,
    required this.drag,
  }) : super(repaint: Listenable.merge([progress, drag]));

  @override
  void paint(Canvas canvas, Size size) {
    final fraction = drag.value ?? progress.value;
    const inset = 8.0;
    final usable = size.width - inset * 2;
    final slot = usable / waveform.length;
    final played = Paint()..color = color;
    final rest = Paint()..color = color.withAlpha(128);
    final barWidth = (slot - 2).clamp(1.0, 6.0);
    for (var i = 0; i < waveform.length; i++) {
      final h = (size.height * (waveform[i] / maxValue)).clamp(
        3.0,
        size.height,
      );
      final x = inset + slot * i + (slot - barWidth) / 2;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, (size.height - h) / 2, barWidth, h),
          Radius.circular(barWidth),
        ),
        (i + 0.5) / waveform.length <= fraction ? played : rest,
      );
    }
    if (progress.value > 0 || drag.value != null) {
      canvas.drawCircle(
        Offset(inset + usable * fraction, size.height / 2),
        5,
        Paint()..color = thumbColor,
      );
    }
  }

  @override
  bool shouldRepaint(_WaveformPainter old) =>
      old.waveform != waveform ||
      old.color != color ||
      old.thumbColor != thumbColor ||
      old.maxValue != maxValue;
}

extension VoiceDurationFormat on Duration {
  String get minuteSecondString =>
      '${inMinutes.toString().padLeft(2, '0')}:${(inSeconds % 60).toString().padLeft(2, '0')}';
}
