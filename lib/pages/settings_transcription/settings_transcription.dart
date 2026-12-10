// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/size_string.dart';
import 'package:fluffychat/utils/transcription/model_manager.dart';
import 'package:fluffychat/utils/transcription/transcription_model.dart';
import 'package:fluffychat/utils/transcription/transcription_provider.dart';
import 'package:fluffychat/utils/transcription/transcription_service.dart';
import 'package:fluffychat/widgets/layouts/max_width_body.dart';
import 'package:fluffychat/widgets/settings_switch_list_tile.dart';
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
                  listenable: service.models,
                  builder: (context, _) => Column(
                    children: [
                      ListTile(
                        leading: const Icon(Icons.shield_outlined),
                        subtitle: Text(l10n.transcriptionSettingsDescription),
                      ),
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
                    ],
                  ),
                ),
        ),
      ),
    );
  }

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
