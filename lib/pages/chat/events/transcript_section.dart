// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/size_string.dart';
import 'package:fluffychat/utils/transcription/transcript_store.dart';
import 'package:fluffychat/utils/transcription/transcription_provider.dart';
import 'package:fluffychat/utils/transcription/transcription_service.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

const _autoMaxAge = Duration(hours: 48);
const _autoMaxDuration = Duration(minutes: 10);

extension TranscribableEvent on Event {
  bool get isTranscribable =>
      type == EventTypes.Message &&
      messageType == MessageTypes.Audio &&
      !redacted &&
      status.isSent;

  Duration? get audioDuration {
    final ms = content
        .tryGetMap<String, Object?>('info')
        ?.tryGet<int>('duration');
    return ms == null ? null : Duration(milliseconds: ms);
  }

  TranscriptionTarget get transcriptionTarget => TranscriptionTarget(
    roomId: room.id,
    eventId: eventId,
    roomName: room.getLocalizedDisplayname(),
    senderName: senderFromMemoryOrFallback.calcDisplayname(),
    duration: audioDuration,
  );
}

/// Transcribes [event] on the HairyChat server while it is online, on this
/// device otherwise or when [onDevice] is set.
Future<void> startTranscription(
  BuildContext context,
  Event event, {
  bool again = false,
  bool onDevice = false,
}) async {
  final l10n = L10n.of(context);
  final service = await TranscriptionProvider.ensure();
  if (service == null) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.transcriptionUnsupported)));
    }
    return;
  }
  final key = TranscriptionProvider.keyFor(event);
  if (!again && !onDevice) {
    switch (service.serverStatus(key)) {
      case ServerStatus.online:
        if (await service.sendToServer(key, event.transcriptionTarget)) return;
      case ServerStatus.offline:
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(l10n.transcriptionServerOffline)),
          );
        }
      case ServerStatus.none:
        break;
    }
  }
  final config = TranscriptionProvider.config;
  if (!context.mounted) return;
  if (!service.models.isReady(config.model)) {
    if (!context.mounted) return;
    final result = await showOkCancelAlertDialog(
      context: context,
      title: l10n.transcriptionDownloadTitle,
      message: l10n.transcriptionDownloadBody(
        config.model.sizeBytes.sizeString,
      ),
      okLabel: l10n.transcriptionDownloadAndTranscribe,
    );
    if (result != OkCancelResult.ok) return;
  }
  if (again) await service.delete(key);
  await service.downloadAndEnqueue(
    key: key,
    loadAudio: () async => (await event.downloadAndDecryptAttachment()).bytes,
    config: config,
    wifiOnly: AppSettings.transcriptionWifiOnly.value,
    target: event.transcriptionTarget,
  );
}

class TranscriptSection extends StatefulWidget {
  const TranscriptSection(
    this.event, {
    required this.color,
    required this.fontSize,
    super.key,
  });

  final Event event;
  final Color color;
  final double fontSize;

  @override
  State<TranscriptSection> createState() => _TranscriptSectionState();
}

class _TranscriptSectionState extends State<TranscriptSection> {
  TranscriptionService? _service;
  bool _expanded = true;

  String get _key => TranscriptionProvider.keyFor(widget.event);

  @override
  void initState() {
    super.initState();
    _attach();
  }

  Future<void> _attach() async {
    final service =
        TranscriptionProvider.current ?? await TranscriptionProvider.ensure();
    if (service == null || !mounted) return;
    setState(() => _service = service);
    await service.load(_key);
    if (mounted) _maybeAutoTranscribe(service);
  }

  void _maybeAutoTranscribe(TranscriptionService service) {
    final event = widget.event;
    if (!AppSettings.transcriptionAuto.value) return;
    if (event.senderId == event.room.client.userID) return;
    if (DateTime.now().difference(event.originServerTs) > _autoMaxAge) return;
    final duration = event.audioDuration;
    if (duration != null && duration > _autoMaxDuration) return;
    final config = TranscriptionProvider.config;
    if (!service.models.isReady(config.model) &&
        service.serverStatus(_key) != ServerStatus.online) {
      return;
    }
    service.enqueueAutomatically(
      key: _key,
      loadAudio: () async => (await event.downloadAndDecryptAttachment()).bytes,
      config: config,
      target: event.transcriptionTarget,
    );
  }

  @override
  Widget build(BuildContext context) {
    final service = _service;
    if (service == null || !service.isSupported) {
      return const SizedBox.shrink();
    }
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final key = _key;
        final state = service.stateFor(key);
        final transcript = service.transcriptFor(key);
        final failure = service.failureFor(key);
        final remote = service.remoteClaimFor(key);
        final remoteFailure = service.remoteFailureFor(key);
        final Widget child;
        if (state != null) {
          child = _progress(context, service, state);
        } else if (transcript != null) {
          child = _transcript(context, service, transcript);
        } else if (remote != null) {
          child = _remote(
            context,
            L10n.of(context).transcribingOnDevice(remote.deviceName),
          );
        } else if (service.isWaitingForServer(key)) {
          child = _remote(context, L10n.of(context).transcriptionSentToServer);
        } else if (remoteFailure != null) {
          child = _serverFailure(context, service, remoteFailure);
        } else {
          child = _action(context, failure);
        }
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: child,
        );
      },
    );
  }

  Widget _action(BuildContext context, TranscriptionFailure? failure) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final message = switch (failure) {
      null => null,
      TranscriptionFailure.wifiRequired => l10n.transcriptionWifiRequired,
      TranscriptionFailure.download => l10n.transcriptionDownloadFailed,
      TranscriptionFailure.audio => l10n.transcriptionAudioFailed,
      _ => l10n.transcriptionFailed,
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (message != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              message,
              style: TextStyle(
                color: theme.colorScheme.error,
                fontSize: widget.fontSize * 0.8,
              ),
            ),
          ),
        InkWell(
          key: const Key('transcribe_button'),
          borderRadius: BorderRadius.circular(16),
          onTap: () => startTranscription(context, widget.event),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.subtitles_outlined, size: 18, color: widget.color),
                const SizedBox(width: 6),
                Text(
                  message == null ? l10n.transcribe : l10n.tryAgain,
                  style: TextStyle(
                    color: widget.color,
                    fontSize: widget.fontSize * 0.85,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _progress(
    BuildContext context,
    TranscriptionService service,
    TranscriptionJobState state,
  ) {
    final l10n = L10n.of(context);
    final label = switch (state.phase) {
      TranscriptionPhase.downloading => l10n.transcriptionDownloading(
        (state.progress * 100).round(),
      ),
      TranscriptionPhase.queued => l10n.transcriptionWaiting,
      TranscriptionPhase.loading => l10n.transcribing,
      TranscriptionPhase.running =>
        state.progress > 0
            ? '${l10n.transcribing} ${(state.progress * 100).round()}%'
            : l10n.transcribing,
    };
    final determinate =
        state.phase == TranscriptionPhase.downloading ||
        (state.phase == TranscriptionPhase.running && state.progress > 0);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: widget.color,
                  fontSize: widget.fontSize * 0.85,
                ),
              ),
            ),
            IconButton(
              key: const Key('transcribe_cancel'),
              visualDensity: VisualDensity.compact,
              iconSize: 18,
              color: widget.color,
              tooltip: l10n.cancel,
              icon: const Icon(Icons.close),
              onPressed: () => service.cancel(_key),
            ),
          ],
        ),
        LinearProgressIndicator(
          value: determinate ? state.progress : null,
          color: widget.color,
          backgroundColor: widget.color.withAlpha(48),
          borderRadius: BorderRadius.circular(4),
        ),
      ],
    );
  }

  Widget _serverFailure(
    BuildContext context,
    TranscriptionService service,
    RemoteTranscriptionFailure failure,
  ) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final message = switch (failure.reason) {
      'too_long' => l10n.transcriptionServerTooLong,
      'unreadable_audio' => l10n.transcriptionServerUnreadable,
      'not_found' => l10n.hairyServerNoAccess,
      'stopped' => l10n.hairyServerStopped,
      'no_response' => l10n.hairyServerNoResponse,
      _ => l10n.transcriptionServerFailed,
    };
    final canRetry =
        failure.reason != 'too_long' &&
        service.serverStatus(_key) == ServerStatus.online;
    return Column(
      key: const Key('transcript_server_failure'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: Text(
            message,
            style: TextStyle(
              color: theme.colorScheme.error,
              fontSize: widget.fontSize * 0.8,
            ),
          ),
        ),
        Wrap(
          spacing: 4,
          children: [
            if (canRetry)
              _link(
                Icons.refresh,
                l10n.tryAgain,
                () => startTranscription(context, widget.event),
              ),
            _link(
              Icons.smartphone_outlined,
              l10n.transcribeOnThisDevice,
              () => startTranscription(context, widget.event, onDevice: true),
            ),
          ],
        ),
      ],
    );
  }

  Widget _link(IconData icon, String label, VoidCallback onTap) => InkWell(
    borderRadius: BorderRadius.circular(16),
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: widget.color),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              color: widget.color,
              fontSize: widget.fontSize * 0.85,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _remote(BuildContext context, String label) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text(
            label,
            key: const Key('transcript_remote'),
            style: TextStyle(
              color: widget.color,
              fontSize: widget.fontSize * 0.85,
            ),
          ),
        ),
        LinearProgressIndicator(
          color: widget.color,
          backgroundColor: widget.color.withAlpha(48),
          borderRadius: BorderRadius.circular(4),
        ),
      ],
    );
  }

  Widget _transcript(
    BuildContext context,
    TranscriptionService service,
    Transcript transcript,
  ) {
    final l10n = L10n.of(context);
    final empty = transcript.text.isEmpty;
    final small = widget.fontSize * 0.75;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          key: const Key('transcript_toggle'),
          borderRadius: BorderRadius.circular(8),
          onTap: () => setState(() => _expanded = !_expanded),
          child: Row(
            children: [
              Icon(
                _expanded ? Icons.expand_less : Icons.expand_more,
                size: 18,
                color: widget.color,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  _expanded ? l10n.transcript : l10n.showTranscript,
                  style: TextStyle(
                    color: widget.color,
                    fontSize: widget.fontSize * 0.85,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (transcript.language.isNotEmpty)
                Text(
                  transcript.language.toUpperCase(),
                  style: TextStyle(
                    color: widget.color.withAlpha(180),
                    fontSize: small,
                  ),
                ),
              PopupMenuButton<String>(
                padding: EdgeInsets.zero,
                iconSize: 18,
                icon: Icon(Icons.more_vert, color: widget.color),
                onSelected: (value) {
                  switch (value) {
                    case 'copy':
                      Clipboard.setData(ClipboardData(text: transcript.text));
                    case 'again':
                      startTranscription(context, widget.event, again: true);
                    case 'delete':
                      service.delete(_key, tombstone: true);
                  }
                },
                itemBuilder: (context) => [
                  if (!empty)
                    PopupMenuItem(
                      value: 'copy',
                      child: Text(l10n.copyToClipboard),
                    ),
                  PopupMenuItem(
                    value: 'again',
                    child: Text(l10n.transcribeAgain),
                  ),
                  PopupMenuItem(value: 'delete', child: Text(l10n.delete)),
                ],
              ),
            ],
          ),
        ),
        if (_expanded) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: SelectableText(
              empty ? l10n.transcriptNoSpeech : transcript.text,
              key: const Key('transcript_text'),
              style: TextStyle(
                color: widget.color,
                fontSize: widget.fontSize,
                fontStyle: empty ? FontStyle.italic : null,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 4, top: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  transcript.device == null
                      ? Icons.smartphone_outlined
                      : Icons.devices_outlined,
                  size: small + 2,
                  color: widget.color.withAlpha(150),
                ),
                const SizedBox(width: 4),
                Text(
                  transcript.device == null
                      ? l10n.transcribedOnDevice
                      : l10n.transcribedOnOtherDevice(transcript.device!),
                  style: TextStyle(
                    color: widget.color.withAlpha(150),
                    fontSize: small,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
