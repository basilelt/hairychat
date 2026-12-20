import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/settings_transcription/hairy_server_tile.dart';
import 'package:fluffychat/translation/translation_actions.dart';
import 'package:fluffychat/translation/translation_manager.dart';
import 'package:fluffychat/utils/size_string.dart';
import 'package:fluffychat/utils/transcription/transcription_provider.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/layouts/max_width_body.dart';
import 'package:fluffychat/widgets/settings_switch_list_tile.dart';
import 'package:hairy_translate/hairy_translate.dart';
import 'package:material_ui/material_ui.dart';

class TranslationSettingsPage extends StatefulWidget {
  const TranslationSettingsPage({super.key, this.manager});

  final TranslationManager? manager;

  @override
  State<TranslationSettingsPage> createState() =>
      _TranslationSettingsPageState();
}

class _TranslationSettingsPageState extends State<TranslationSettingsPage> {
  TranslationManager get m => widget.manager ?? TranslationManager.instance;
  Future<List<Object?>>? _data;
  Object? _catalogError;
  final _search = TextEditingController();

  bool _matches(String code) {
    final q = _search.text.trim().toLowerCase();
    return q.isEmpty ||
        code.toLowerCase().startsWith(q) ||
        languageName(code).toLowerCase().contains(q);
  }

  @override
  void initState() {
    super.initState();
    _reload();
    m.addListener(_reload);
  }

  @override
  void dispose() {
    m.removeListener(_reload);
    _search.dispose();
    super.dispose();
  }

  void _reload({bool refresh = false}) {
    if (!mounted) return;
    setState(() {
      _catalogError = null;
      _data = Future.wait<Object?>([
        m.catalog(refresh: refresh).catchError((Object e) {
          _catalogError = e;
          return null as ModelCatalog?;
        }),
        m.installed(),
        m.diskUsage(),
      ]);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context);
    final appTarget = m.targetFor(
      '',
      locale.languageCode,
      script: locale.scriptCode,
      country: locale.countryCode,
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.translation),
        automaticallyImplyLeading: !FluffyThemes.isColumnMode(context),
        centerTitle: FluffyThemes.isColumnMode(context),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_outlined),
            onPressed: () => _reload(refresh: true),
          ),
        ],
      ),
      body: MaxWidthBody(
        child: FutureBuilder<List<Object?>>(
          future: _data,
          builder: (context, snapshot) {
            final catalog = snapshot.data?[0] as ModelCatalog?;
            final installed =
                (snapshot.data?[1] as List<InstalledModel>?) ?? const [];
            final usage = (snapshot.data?[2] as int?) ?? 0;
            final have = {for (final i in installed) i.direction};
            final codes = (catalog?.languages.toList() ?? <String>[])
              ..sort((a, b) => languageName(a).compareTo(languageName(b)));
            final target = m.prefs.globalTarget ?? appTarget;
            bool ready(String code) =>
                catalog!.chainFor(code, target).every(have.contains);
            final available = [
              for (final c in codes)
                if (c != target && catalog!.chainFor(c, target).isNotEmpty) c,
            ];
            final languages = [
              ...available.where(ready),
              ...available.where((c) => !ready(c)),
            ];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    l10n.translationDescription,
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
                if (!TranslationManager.platformSupported)
                  ListTile(title: Text(l10n.translationNotAvailable)),
                ListenableBuilder(
                  listenable: TranscriptionProvider.syncHub,
                  builder: (context, _) {
                    final sync = TranscriptionProvider.syncHub.translationSync;
                    if (sync == null) return const SizedBox.shrink();
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SettingsSwitchListTile.adaptive(
                          title: l10n.translationOnServer,
                          subtitle: l10n.translationOnServerDescription,
                          setting: AppSettings.translationOnServer,
                          onChanged: (_) => setState(() {}),
                        ),
                        if (AppSettings.translationOnServer.value)
                          HairyServerTile(
                            description: sync.serverName ?? '',
                            status: sync.translationStatus,
                            aliveAt: sync.serverAliveAt,
                          ),
                      ],
                    );
                  },
                ),
                SettingsSwitchListTile.adaptive(
                  title: l10n.translationWifiOnly,
                  setting: AppSettings.translationWifiOnly,
                ),
                ListTile(
                  title: Text(l10n.translateInto),
                  trailing: DropdownButton<String?>(
                    value: m.prefs.globalTarget,
                    onChanged: (v) async {
                      await m.setGlobalTarget(v);
                      setState(() {});
                    },
                    items: [
                      DropdownMenuItem(
                        value: null,
                        child: Text(
                          '${l10n.translationAppLanguage} (${languageName(appTarget)})',
                        ),
                      ),
                      for (final c in {...codes, ?m.prefs.globalTarget})
                        DropdownMenuItem(
                          value: c,
                          child: Text(languageName(c)),
                        ),
                    ],
                  ),
                ),
                const Divider(),
                ListTile(
                  title: Text(l10n.translationInstalled),
                  subtitle: Text(l10n.translationStorageUsed(usage.sizeString)),
                  trailing: installed.isEmpty
                      ? null
                      : IconButton(
                          tooltip: l10n.translationDeleteAll,
                          icon: const Icon(Icons.delete_sweep_outlined),
                          onPressed: () async {
                            final ok = await showOkCancelAlertDialog(
                              context: context,
                              title: l10n.translationDeleteAll,
                              okLabel: l10n.delete,
                              isDestructive: true,
                            );
                            if (ok == OkCancelResult.ok) await m.deleteAll();
                          },
                        ),
                ),
                if (installed.isEmpty)
                  ListTile(title: Text(l10n.translationNoModels)),
                for (final model in installed)
                  ListTile(
                    leading: const Icon(Icons.translate_outlined),
                    title: Text(
                      '${languageName(model.direction.from)} → ${languageName(model.direction.to)}',
                    ),
                    subtitle: Text(model.size.sizeString),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outlined),
                      onPressed: () => m.delete(model.direction),
                    ),
                  ),
                const Divider(),
                ListTile(
                  title: Text(l10n.translationAvailable),
                  subtitle: Text(
                    l10n.translationAvailableDescription(languageName(target)),
                  ),
                ),
                if (!snapshot.hasData)
                  const Center(child: CircularProgressIndicator())
                else if (catalog == null)
                  ListTile(
                    title: Text(l10n.translationCatalogError),
                    subtitle: _catalogError == null
                        ? null
                        : Text('$_catalogError'),
                  )
                else if (languages.isEmpty)
                  ListTile(title: Text(l10n.translationUnsupported))
                else ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: TextField(
                      controller: _search,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search_outlined),
                        hintText: l10n.translationSearchLanguages,
                        suffixIcon: _search.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: l10n.clear,
                                icon: const Icon(Icons.clear_outlined),
                                onPressed: () => setState(_search.clear),
                              ),
                      ),
                    ),
                  ),
                  for (final code in languages.where(_matches))
                    _LanguageTile(
                      key: ValueKey('translation-language-$code'),
                      manager: m,
                      catalog: catalog,
                      code: code,
                      chain: catalog.chainFor(code, target),
                      installed: have,
                    ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _LanguageTile extends StatelessWidget {
  const _LanguageTile({
    super.key,
    required this.manager,
    required this.catalog,
    required this.code,
    required this.chain,
    required this.installed,
  });

  final TranslationManager manager;
  final ModelCatalog catalog;
  final String code;
  final List<ModelDirection> chain;
  final Set<ModelDirection> installed;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final missing = chain.where((d) => !installed.contains(d)).toList();
    final size = missing.fold<int>(
      0,
      (s, d) => s + (catalog.package(d)?.size ?? 0),
    );
    return ValueListenableBuilder(
      valueListenable: manager.downloads,
      builder: (context, downloads, _) {
        final active = missing.where((d) => downloads.containsKey(d.key));
        final downloading = active.isNotEmpty;
        final done = active.fold<int>(0, (s, d) => s + downloads[d.key]!.done);
        final title = Text(languageName(code));
        if (missing.isEmpty) {
          return ListTile(
            title: title,
            subtitle: Text(l10n.translationReady),
            trailing: Icon(
              Icons.check_circle,
              color: theme.colorScheme.primary,
            ),
          );
        }
        if (downloading) {
          return ListTile(
            title: title,
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: LinearProgressIndicator(
                value: size == 0 ? null : done / size,
              ),
            ),
            trailing: IconButton(
              tooltip: l10n.cancel,
              icon: const Icon(Icons.close_outlined),
              onPressed: () {
                for (final d in missing) {
                  manager.cancelDownload(d);
                }
              },
            ),
          );
        }
        void download() => runModelDownload(context, missing, manager: manager);
        return ListTile(
          title: title,
          subtitle: Text(l10n.translationDownloadSize(size.sizeString)),
          onTap: download,
          trailing: IconButton(
            tooltip: l10n.download,
            icon: const Icon(Icons.download_outlined),
            onPressed: download,
          ),
        );
      },
    );
  }
}
