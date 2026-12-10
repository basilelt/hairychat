// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/problem_report/problem_report_session.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_file_extension.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/problem_report/issue_url.dart';
import 'package:fluffychat/utils/problem_report/problem_report.dart';
import 'package:fluffychat/widgets/layouts/max_width_body.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

Uri problemReportIssueUrl(ProblemReport report) {
  final app = report.section(SectionId.app)?.data ?? {};
  final environment = [
    app['app_version'],
    app['os_version'],
    app['model'],
  ].where((e) => e != null).join(' / ');
  return IssueUrl.build(
    base: AppConfig.newIssueUrl,
    template: AppConfig.problemReportTemplate,
    title: report.redactor.redactLeaf(report.title),
    fields: {
      'kind': report.kind == ReportKind.lag ? 'Lag' : 'Bug',
      'what_happened': report.redactor.redactLeaf(
        report.section(SectionId.description)?.text ?? '',
      ),
      'environment': report.redactor.redactLeaf(environment),
      'summary': report.summaryMarkdown(),
    },
  );
}

class ProblemReportPreview extends StatefulWidget {
  const ProblemReportPreview({super.key});

  @override
  State<ProblemReportPreview> createState() => _ProblemReportPreviewState();
}

class _ProblemReportPreviewState extends State<ProblemReportPreview> {
  final session = ProblemReportSession.instance;
  final _controllers = <SectionId, TextEditingController>{};
  TextEditingController? _title;

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    _title?.dispose();
    super.dispose();
  }

  TextEditingController _controllerFor(ReportSection s) =>
      _controllers.putIfAbsent(s.id, () => TextEditingController(text: s.text));

  List<XFile> _files(ProblemReport report) => [
    XFile.fromData(
      utf8.encode(report.exportJson()),
      name: 'hairychat-report.json',
      mimeType: 'application/json',
    ),
    XFile.fromData(
      utf8.encode(report.exportMarkdown()),
      name: 'hairychat-report.md',
      mimeType: 'text/markdown',
    ),
  ];

  Future<void> _share(ProblemReport report) async {
    if (!PlatformInfos.isMobile) {
      for (final file in [
        MatrixFile(
          bytes: utf8.encode(report.exportJson()),
          name: 'hairychat-report.json',
          mimeType: 'application/json',
        ),
        MatrixFile(
          bytes: utf8.encode(report.exportMarkdown()),
          name: 'hairychat-report.md',
          mimeType: 'text/markdown',
        ),
      ]) {
        if (!mounted) return;
        await file.save(context);
      }
      return;
    }
    final box = context.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(
      ShareParams(
        files: _files(report),
        sharePositionOrigin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  }

  Future<void> _copy(ProblemReport report) async {
    final l10n = L10n.of(context);
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(
      ClipboardData(
        text:
            '${report.exportMarkdown()}\n\n```json\n${report.exportJson()}\n```',
      ),
    );
    messenger.showSnackBar(
      SnackBar(showCloseIcon: true, content: Text(l10n.copiedToClipboard)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.hairyReportPreview),
        leading: BackButton(
          onPressed: () => context.go('/rooms/settings/report'),
        ),
        centerTitle: FluffyThemes.isColumnMode(context),
      ),
      body: ListenableBuilder(
        listenable: session,
        builder: (context, _) {
          final report = session.report;
          if (report == null) {
            return Center(child: Text(l10n.hairyReportPreparing));
          }
          _title ??= TextEditingController(text: report.title);
          return MaxWidthBody(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Card(
                  key: const ValueKey('report-privacy-note'),
                  color: theme.colorScheme.secondaryContainer,
                  margin: const EdgeInsets.all(16),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.privacy_tip_outlined),
                        const SizedBox(width: 12),
                        Expanded(child: Text(l10n.hairyReportPrivacy)),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    controller: _title,
                    onChanged: (v) => report.title = v,
                    decoration: InputDecoration(
                      labelText: l10n.hairyReportTitle,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
                for (final s in report.sections)
                  Card(
                    margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SwitchListTile.adaptive(
                          key: ValueKey('section-${s.id.name}'),
                          title: Text(s.title),
                          value: s.included,
                          onChanged: (v) => setState(() => s.included = v),
                        ),
                        if (s.included)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                            child: s.editable
                                ? TextField(
                                    controller: _controllerFor(s),
                                    onChanged: (v) => s.text = v,
                                    minLines: 2,
                                    maxLines: s.id == SectionId.logs ? 14 : 6,
                                    style: const TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 11,
                                    ),
                                    decoration: const InputDecoration(
                                      border: OutlineInputBorder(),
                                    ),
                                  )
                                : SelectableText(
                                    report.sectionMarkdown(s),
                                    style: const TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 11,
                                    ),
                                  ),
                          ),
                      ],
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    l10n.hairyReportAttachHint,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: () => launchUrl(
                          problemReportIssueUrl(report),
                          mode: LaunchMode.externalApplication,
                        ),
                        icon: const Icon(Icons.open_in_new_outlined),
                        label: Text(l10n.hairyReportOpenIssue),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _share(report),
                        icon: const Icon(Icons.share_outlined),
                        label: Text(l10n.hairyReportShareFile),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _copy(report),
                        icon: const Icon(Icons.copy_outlined),
                        label: Text(l10n.hairyReportCopy),
                      ),
                      TextButton(
                        onPressed: () {
                          session.clear();
                          context.go('/rooms/settings');
                        },
                        child: Text(l10n.hairyReportDiscard),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
              ],
            ),
          );
        },
      ),
    );
  }
}
