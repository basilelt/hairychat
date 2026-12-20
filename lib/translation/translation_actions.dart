import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/translation/translation_manager.dart';
import 'package:fluffychat/translation/translation_prefs.dart';
import 'package:fluffychat/utils/size_string.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:go_router/go_router.dart';
import 'package:hairy_translate/hairy_translate.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

String translationTargetFor(
  BuildContext context,
  String roomId, {
  TranslationManager? manager,
}) {
  final locale = Localizations.localeOf(context);
  return (manager ?? TranslationManager.instance).targetFor(
    roomId,
    locale.languageCode,
    script: locale.scriptCode,
    country: locale.countryCode,
  );
}

void _snack(BuildContext context, String message) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

Future<void> translateEventFromMenu(
  BuildContext context,
  Event event, {
  TranslationManager? manager,
  bool onDevice = false,
}) async {
  final m = manager ?? TranslationManager.instance;
  final l10n = L10n.of(context);
  if (!TranslationManager.platformSupported) {
    _snack(context, l10n.translationNotAvailable);
    return;
  }
  final target = translationTargetFor(context, event.room.id, manager: m);
  final notifier = m.stateOf(event);
  if (notifier.value.phase == TranslationPhase.shown) {
    m.showOriginal(event);
    return;
  }
  await m.translate(event, target: target, onDevice: onDevice);
  if (!context.mounted) return;
  final state = notifier.value;
  if (state.phase == TranslationPhase.shown) return;
  if (state.phase == TranslationPhase.failed &&
      state.error is RemoteTranslationFailure) {
    return;
  }
  final outcome = state.outcome;
  m.reset(event);
  switch (outcome) {
    case TranslationOutcome.sameLanguage:
      _snack(context, l10n.translationAlreadyInLanguage(languageName(target)));
    case TranslationOutcome.modelsMissing:
      final missing = state.result?.missing ?? const [];
      if (!context.mounted) return;
      final done = await showModelDownloadDialog(
        context,
        missing,
        source: state.result?.source ?? '',
        target: target,
        manager: m,
      );
      if (done && context.mounted) {
        await translateEventFromMenu(
          context,
          event,
          manager: m,
          onDevice: onDevice,
        );
      }
    case TranslationOutcome.unsupportedLanguage:
      _snack(context, l10n.translationUnsupported);
    case TranslationOutcome.nothingToTranslate:
      _snack(context, l10n.translationAlreadyInLanguage(languageName(target)));
    case TranslationOutcome.undetected:
      final hasDetector = await (await m.store).lidPath() != null;
      if (!context.mounted) return;
      if (hasDetector) {
        _snack(context, l10n.translationUndetected);
      } else {
        context.go('/rooms/settings/translation');
      }
    case TranslationOutcome.translated:
    case null:
      _snack(context, l10n.translationFailed);
  }
}

Future<bool> showModelDownloadDialog(
  BuildContext context,
  List<ModelDirection> directions, {
  required String source,
  required String target,
  TranslationManager? manager,
}) async {
  final m = manager ?? TranslationManager.instance;
  final l10n = L10n.of(context);
  ModelCatalog? catalog;
  try {
    catalog = await m.catalog();
  } catch (_) {
    if (context.mounted) _snack(context, l10n.translationCatalogError);
    return false;
  }
  if (!context.mounted || catalog == null) return false;
  if (directions.any((d) => catalog!.package(d) == null)) {
    _snack(context, l10n.translationUnsupported);
    return false;
  }
  final size = directions.fold<int>(0, (s, d) => s + catalog!.package(d)!.size);
  final ok = await showOkCancelAlertDialog(
    context: context,
    title: l10n.translationDownloadTitle,
    message: l10n.translationDownloadQuestion(
      size.sizeString,
      languageName(source),
      languageName(target),
    ),
    okLabel: l10n.download,
  );
  if (ok != OkCancelResult.ok || !context.mounted) return false;
  return runModelDownload(context, directions, manager: m);
}

Future<bool> runModelDownload(
  BuildContext context,
  List<ModelDirection> directions, {
  TranslationManager? manager,
}) async {
  final m = manager ?? TranslationManager.instance;
  final l10n = L10n.of(context);
  var ignoreWifi = false;
  while (true) {
    if (!context.mounted) return false;
    final download = m.download(directions, ignoreWifiOnly: ignoreWifi);
    final dialog = showDialog<void>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder: (_) => _DownloadProgressDialog(m, directions, download),
    );
    Object? error;
    try {
      await download;
    } catch (e) {
      error = e;
    }
    await dialog;
    if (error == null) return true;
    if (error is WifiRequired) {
      if (!context.mounted) return false;
      final again = await showOkCancelAlertDialog(
        context: context,
        title: l10n.translationDownloadTitle,
        message: l10n.translationNotOnWifi,
        okLabel: l10n.translationDownloadAnyway,
      );
      if (again != OkCancelResult.ok) return false;
      ignoreWifi = true;
      continue;
    }
    if (error is DownloadCancelled) return false;
    if (context.mounted) _snack(context, '${l10n.translationFailed} $error');
    return false;
  }
}

class _DownloadProgressDialog extends StatefulWidget {
  const _DownloadProgressDialog(this.manager, this.directions, this.download);

  final TranslationManager manager;
  final List<ModelDirection> directions;
  final Future<void> download;

  @override
  State<_DownloadProgressDialog> createState() =>
      _DownloadProgressDialogState();
}

class _DownloadProgressDialogState extends State<_DownloadProgressDialog> {
  @override
  void initState() {
    super.initState();
    widget.download.then<void>(
      (_) => _close(),
      onError: (Object _) => _close(),
    );
  }

  void _close() {
    if (mounted) Navigator.of(context, rootNavigator: true).pop();
  }

  @override
  Widget build(BuildContext context) {
    final manager = widget.manager;
    final directions = widget.directions;
    return AlertDialog(
      title: Text(L10n.of(context).translationDownloadTitle),
      content: ValueListenableBuilder(
        valueListenable: manager.downloads,
        builder: (context, map, _) {
          final active = directions.where((d) => map.containsKey(d.key));
          final progress = active.isEmpty
              ? null
              : active
                        .map((d) => map[d.key]!.fraction)
                        .reduce((a, b) => a + b) /
                    active.length;
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LinearProgressIndicator(value: progress),
              const SizedBox(height: 8),
              Text(directions.map((d) => d.key).join(', ')),
            ],
          );
        },
      ),
      actions: [
        TextButton(
          onPressed: () {
            for (final d in directions) {
              manager.cancelDownload(d);
            }
          },
          child: Text(L10n.of(context).cancel),
        ),
      ],
    );
  }
}

Future<void> showRoomTranslationSheet(
  BuildContext context,
  Room room, {
  TranslationManager? manager,
}) async {
  final m = manager ?? TranslationManager.instance;
  final catalog = await m
      .catalog()
      .then<ModelCatalog?>((c) => c)
      .catchError((_) => null);
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (context) => _RoomTranslationDialog(room, m, catalog),
  );
}

class _RoomTranslationDialog extends StatefulWidget {
  const _RoomTranslationDialog(this.room, this.manager, this.catalog);

  final Room room;
  final TranslationManager manager;
  final ModelCatalog? catalog;

  @override
  State<_RoomTranslationDialog> createState() => _RoomTranslationDialogState();
}

class _RoomTranslationDialogState extends State<_RoomTranslationDialog> {
  late RoomTranslationPrefs prefs = widget.manager.prefs.room(widget.room.id);

  Future<void> _save(RoomTranslationPrefs next) async {
    setState(() => prefs = next);
    await widget.manager.setRoomPrefs(widget.room.id, next);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final appTarget = widget.manager.targetFor(
      widget.room.id,
      Localizations.localeOf(context).languageCode,
    );
    final codes =
        widget.catalog?.languages.toList() ?? languageNames.keys.toList();
    codes.sort((a, b) => languageName(a).compareTo(languageName(b)));
    return AlertDialog(
      title: Text(l10n.translation),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.autoTranslateMessages),
              subtitle: Text(l10n.autoTranslateMessagesDescription),
              value: prefs.auto,
              onChanged: (v) =>
                  _save(RoomTranslationPrefs(auto: v, target: prefs.target)),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String?>(
              initialValue: prefs.target,
              isExpanded: true,
              decoration: InputDecoration(labelText: l10n.translateInto),
              items: [
                DropdownMenuItem(
                  value: null,
                  child: Text(
                    '${l10n.translationAppLanguage} (${languageName(appTarget)})',
                  ),
                ),
                for (final c in codes)
                  DropdownMenuItem(value: c, child: Text(languageName(c))),
              ],
              onChanged: (v) =>
                  _save(RoomTranslationPrefs(auto: prefs.auto, target: v)),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            Navigator.of(context).pop();
            context.go('/rooms/settings/translation');
          },
          child: Text(l10n.translationLanguages),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.close),
        ),
      ],
    );
  }
}
