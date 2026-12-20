// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/settings_transcription/hairy_server_tile.dart';
import 'package:fluffychat/utils/size_string.dart';
import 'package:fluffychat/utils/transcription/model_manager.dart';
import 'package:fluffychat/utils/transcription/transcription_model.dart';
import 'package:fluffychat/utils/transcription/transcription_provider.dart';
import 'package:fluffychat/utils/transcription/transcription_service.dart';
import 'package:fluffychat/widgets/layouts/max_width_body.dart';
import 'package:fluffychat/widgets/settings_switch_list_tile.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class SettingsTranscription extends StatefulWidget {
  const SettingsTranscription({super.key});

  @override
  State<SettingsTranscription> createState() => _SettingsTranscriptionState();
}

class _SettingsTranscriptionState extends State<SettingsTranscription> {
  TranscriptionService? _service;
  final Map<TranscriptionModel, String> _errors = {};

  @override
  void initState() {
    super.initState();
    TranscriptionProvider.ensure().then((service) {
      if (mounted) setState(() => _service = service);
    });
  }

  String _modelTitle(L10n l10n, TranscriptionModel model) => switch (model) {
    TranscriptionModel.fast => l10n.transcriptionModelFast,
    TranscriptionModel.accurate => l10n.transcriptionModelAccurate,
    TranscriptionModel.best => l10n.transcriptionModelBest,
  };

  Future<void> _download(TranscriptionModel model) async {
    final l10n = L10n.of(context);
    final models = _service!.models;
    setState(() => _errors.remove(model));
    try {
      await models.download(
        model,
        wifiOnly: AppSettings.transcriptionWifiOnly.value,
      );
    } on WifiRequiredException {
      _errors[model] = l10n.transcriptionWifiRequired;
    } on ModelDownloadCancelled {
      // resumable
    } catch (_) {
      _errors[model] = l10n.transcriptionDownloadFailed;
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final service = _service;
    final selected = TranscriptionModel.fromName(
      AppSettings.transcriptionModel.value,
    );
    final language = AppSettings.transcriptionLanguage.value;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.transcriptionSettings),
        automaticallyImplyLeading: !FluffyThemes.isColumnMode(context),
        centerTitle: FluffyThemes.isColumnMode(context),
      ),
      body: ListTileTheme(
        iconColor: theme.textTheme.bodyLarge!.color,
        child: MaxWidthBody(
          child: service == null
              ? const Center(child: CircularProgressIndicator.adaptive())
              : ListenableBuilder(
                  listenable: Listenable.merge([
                    service,
                    service.models,
                    TranscriptionProvider.syncHub,
                  ]),
                  builder: (context, _) => Column(
                    children: [
                      ListTile(
                        leading: const Icon(Icons.shield_outlined),
                        subtitle: Text(
                          AppSettings.transcriptionSync.value
                              ? l10n.transcriptionSettingsDescriptionSynced
                              : l10n.transcriptionSettingsDescription,
                        ),
                      ),
                      const Divider(),
                      ..._queue(context, service),
                      const Divider(),
                      ListTile(
                        title: Text(
                          l10n.transcriptionModel,
                          style: TextStyle(
                            color: theme.colorScheme.secondary,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      RadioGroup<TranscriptionModel>(
                        groupValue: selected,
                        onChanged: (value) async {
                          if (value == null) return;
                          await AppSettings.transcriptionModel.setItem(
                            value.name,
                          );
                          setState(() {});
                        },
                        child: Column(
                          children: [
                            for (final model in TranscriptionModel.values)
                              _modelTile(context, service.models, model),
                          ],
                        ),
                      ),
                      const Divider(),
                      ListTile(
                        leading: const Icon(Icons.translate_outlined),
                        title: Text(l10n.transcriptionLanguageSetting),
                        trailing: DropdownButton<String>(
                          value:
                              language == 'auto' ||
                                  transcriptionLanguages.containsKey(language)
                              ? language
                              : 'auto',
                          underline: const SizedBox.shrink(),
                          items: [
                            DropdownMenuItem(
                              value: 'auto',
                              child: Text(l10n.transcriptionLanguageAuto),
                            ),
                            for (final entry in transcriptionLanguages.entries)
                              DropdownMenuItem(
                                value: entry.key,
                                child: Text(entry.value),
                              ),
                          ],
                          onChanged: (value) async {
                            if (value == null) return;
                            await AppSettings.transcriptionLanguage.setItem(
                              value,
                            );
                            setState(() {});
                          },
                        ),
                      ),
                      SettingsSwitchListTile.adaptive(
                        title: l10n.transcriptionWifiOnly,
                        setting: AppSettings.transcriptionWifiOnly,
                      ),
                      SettingsSwitchListTile.adaptive(
                        title: l10n.transcriptionAuto,
                        subtitle: l10n.transcriptionAutoDescription,
                        setting: AppSettings.transcriptionAuto,
                      ),
                      SettingsSwitchListTile.adaptive(
                        key: const Key('transcription_sync'),
                        title: l10n.transcriptionSync,
                        subtitle: l10n.transcriptionSyncDescription,
                        setting: AppSettings.transcriptionSync,
                        onChanged: (enabled) async {
                          await TranscriptionProvider.setSyncEnabled(enabled);
                          if (mounted) setState(() {});
                        },
                      ),
                      if (TranscriptionProvider.syncHub.transcriptionSync
                          case final sync?)
                        HairyServerTile(
                          description: l10n.transcriptionServerActive(
                            sync.serverName ?? '',
                          ),
                          status: sync.transcriptionStatus,
                          aliveAt: sync.serverAliveAt,
                        ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  List<Widget> _queue(BuildContext context, TranscriptionService service) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final jobs = service.jobs;
    final remote = service.coordinator?.remoteClaims ?? const [];
    void open(TranscriptionTarget? target) {
      if (target == null) return;
      context.go('/rooms/${target.roomId}?event=${target.eventId}');
    }

    return [
      ListTile(
        title: Text(
          l10n.transcriptionQueue,
          style: TextStyle(
            color: theme.colorScheme.secondary,
            fontWeight: FontWeight.bold,
          ),
        ),
        trailing: jobs.length > 1
            ? TextButton(
                key: const Key('transcription_cancel_all'),
                onPressed: service.cancelAll,
                child: Text(l10n.transcriptionCancelAll),
              )
            : null,
      ),
      if (jobs.isEmpty && remote.isEmpty)
        ListTile(
          key: const Key('transcription_queue_empty'),
          leading: const Icon(Icons.check_circle_outline),
          subtitle: Text(l10n.transcriptionQueueEmpty),
        ),
      for (final job in jobs) ...[
        ListTile(
          key: Key('transcription_job_${job.key}'),
          leading: Icon(switch (job.state.phase) {
            TranscriptionPhase.downloading => Icons.download_outlined,
            TranscriptionPhase.queued => Icons.schedule_outlined,
            _ => Icons.graphic_eq_outlined,
          }),
          title: Text(
            job.target?.roomName ?? l10n.voiceMessage,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            [
              ?job.target?.senderName,
              if (job.target?.duration case final d?) _duration(d),
              _phaseLabel(l10n, job.state),
            ].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => open(job.target),
          trailing: IconButton(
            tooltip: l10n.cancel,
            icon: const Icon(Icons.close),
            onPressed: () => service.cancel(job.key),
          ),
        ),
        if (job.state.phase != TranscriptionPhase.queued)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: LinearProgressIndicator(
              value: job.state.progress > 0 ? job.state.progress : null,
            ),
          ),
      ],
      for (final claim in remote)
        ListTile(
          key: Key('transcription_remote_${claim.key}'),
          leading: const Icon(Icons.devices_outlined),
          title: Text(
            claim.target.roomName ?? l10n.voiceMessage,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(l10n.transcribingOnDevice(claim.deviceName)),
          onTap: () => open(claim.target),
        ),
    ];
  }

  String _duration(Duration d) =>
      '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  String _phaseLabel(L10n l10n, TranscriptionJobState state) =>
      switch (state.phase) {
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

  Widget _modelTile(
    BuildContext context,
    TranscriptionModelManager models,
    TranscriptionModel model,
  ) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final download = models.downloadState(model);
    final ready = models.isReady(model);
    final error = _errors[model];
    final size = model.sizeBytes.sizeString;
    final subtitle = download != null
        ? l10n.transcriptionDownloading((download.fraction * 100).round())
        : error ??
              (ready
                  ? l10n.transcriptionModelInstalled(size)
                  : l10n.transcriptionModelNotInstalled(size));
    return Column(
      children: [
        ListTile(
          key: Key('model_${model.name}'),
          leading: Radio<TranscriptionModel>(value: model),
          title: Text(_modelTitle(l10n, model)),
          subtitle: Text(
            subtitle,
            style: error == null
                ? null
                : TextStyle(color: theme.colorScheme.error),
          ),
          onTap: () async {
            await AppSettings.transcriptionModel.setItem(model.name);
            setState(() {});
          },
          trailing: download != null
              ? IconButton(
                  tooltip: l10n.cancel,
                  icon: const Icon(Icons.close),
                  onPressed: () => models.cancelDownload(model),
                )
              : ready
              ? IconButton(
                  tooltip: l10n.transcriptionDeleteModel,
                  icon: const Icon(Icons.delete_outlined),
                  onPressed: () => models.delete(model),
                )
              : IconButton(
                  tooltip: l10n.transcriptionDownloadModel,
                  icon: const Icon(Icons.download_outlined),
                  onPressed: () => _download(model),
                ),
        ),
        if (download != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: LinearProgressIndicator(value: download.fraction),
          ),
      ],
    );
  }
}
