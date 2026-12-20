import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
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
  Future<ModelCatalog?>? _catalog;
  Future<List<InstalledModel>>? _installed;
  Future<int>? _usage;
  Object? _catalogError;

  @override
  void initState() {
    super.initState();
    _reload();
    m.addListener(_reload);
  }

  @override
  void dispose() {
    m.removeListener(_reload);
    super.dispose();
  }

  void _reload({bool refresh = false}) {
    if (!mounted) return;
    setState(() {
      _catalogError = null;
      _catalog = m.catalog(refresh: refresh).catchError((Object e) {
        _catalogError = e;
        return null as ModelCatalog?;
      });
      _installed = m.installed();
      _usage = m.diskUsage();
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
          future: Future.wait<Object?>([_catalog!, _installed!, _usage!]),
          builder: (context, snapshot) {
            final catalog = snapshot.data?[0] as ModelCatalog?;
            final installed =
                (snapshot.data?[1] as List<InstalledModel>?) ?? const [];
            final usage = (snapshot.data?[2] as int?) ?? 0;
            final have = {for (final i in installed) i.direction};
            final codes = (catalog?.languages.toList() ?? <String>[])
              ..sort((a, b) => languageName(a).compareTo(languageName(b)));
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
                  builder: (context, _) =>
                      TranscriptionProvider.syncHub.translatesOnServer
                      ? SettingsSwitchListTile.adaptive(
                          title: l10n.translationOnServer,
                          subtitle: l10n.translationOnServerDescription,
                          setting: AppSettings.translationOnServer,
                          onChanged: (_) => setState(() {}),
                        )
                      : const SizedBox.shrink(),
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
                      for (final c in codes)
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
                ListTile(title: Text(l10n.translationAvailable)),
                if (snapshot.connectionState != ConnectionState.done)
                  const Center(child: CircularProgressIndicator())
                else if (catalog == null)
                  ListTile(
                    title: Text(l10n.translationCatalogError),
                    subtitle: _catalogError == null
                        ? null
                        : Text('$_catalogError'),
                  ),
                for (final code in codes.where((c) => c != 'en'))
                  _LanguageTile(
                    manager: m,
                    catalog: catalog!,
                    code: code,
                    installed: have,
                  ),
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
    required this.manager,
    required this.catalog,
    required this.code,
    required this.installed,
  });

  final TranslationManager manager;
  final ModelCatalog catalog;
  final String code;
  final Set<ModelDirection> installed;

  Widget _chip(BuildContext context, String label, ModelDirection d) {
    final pkg = catalog.package(d);
    if (pkg == null) return const SizedBox.shrink();
    return ValueListenableBuilder(
      valueListenable: manager.downloads,
      builder: (context, downloads, _) {
        final progress = downloads[d.key];
        final have = installed.contains(d);
        return Padding(
          padding: const EdgeInsets.only(right: 8, top: 4),
          child: FilterChip(
            selected: have,
            showCheckmark: true,
            label: Text(
              progress != null
                  ? '$label ${(progress.fraction * 100).round()}%'
                  : '$label · ${pkg.size.sizeString}',
            ),
            onSelected: (_) async {
              if (progress != null) {
                manager.cancelDownload(d);
              } else if (have) {
                await manager.delete(d);
              } else {
                await runModelDownload(context, [d], manager: manager);
              }
            },
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final name = languageName(code);
    return ListTile(
      title: Text(name),
      subtitle: Wrap(
        children: [
          _chip(
            context,
            l10n.translationFrom(name),
            ModelDirection(code, 'en'),
          ),
          _chip(
            context,
            l10n.translationInto(name),
            ModelDirection('en', code),
          ),
        ],
      ),
    );
  }
}
