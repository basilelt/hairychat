// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/problem_report/problem_report_session.dart';
import 'package:fluffychat/utils/problem_report/lag_recorder.dart';
import 'package:fluffychat/utils/problem_report/problem_report.dart';
import 'package:fluffychat/widgets/layouts/max_width_body.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/settings_switch_list_tile.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class ProblemReportPage extends StatefulWidget {
  const ProblemReportPage({super.key});

  @override
  State<ProblemReportPage> createState() => _ProblemReportPageState();
}

class _ProblemReportPageState extends State<ProblemReportPage> {
  final session = ProblemReportSession.instance;
  late final TextEditingController _description = TextEditingController(
    text: session.description,
  );

  @override
  void dispose() {
    _description.dispose();
    super.dispose();
  }

  Future<void> _primary() async {
    session.description = _description.text;
    if (session.kind == ReportKind.lag) {
      LagRecorder.instance.start();
      context.go('/rooms');
      return;
    }
    final clients = Matrix.of(context).widget.clients;
    await session.prepare(clients);
    if (!mounted) return;
    context.go('/rooms/settings/report/preview');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.hairyReportProblem),
        automaticallyImplyLeading: !FluffyThemes.isColumnMode(context),
        centerTitle: FluffyThemes.isColumnMode(context),
      ),
      body: MaxWidthBody(
        child: ListenableBuilder(
          listenable: session,
          builder: (context, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(l10n.hairyReportIntro),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: SegmentedButton<ReportKind>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: ReportKind.bug,
                      label: Text(l10n.hairyReportBug),
                    ),
                    ButtonSegment(
                      value: ReportKind.lag,
                      label: Text(l10n.hairyReportLag),
                    ),
                  ],
                  selected: {session.kind},
                  onSelectionChanged: (v) => session.setKind(v.first),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: TextField(
                  controller: _description,
                  minLines: 3,
                  maxLines: 6,
                  decoration: InputDecoration(
                    labelText: l10n.hairyReportDescribe,
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              if (session.kind == ReportKind.lag)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    l10n.hairyReportRecordingHint,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: FilledButton.icon(
                  onPressed: session.preparing ? null : _primary,
                  icon: Icon(
                    session.kind == ReportKind.lag
                        ? Icons.fiber_manual_record
                        : Icons.visibility_outlined,
                  ),
                  label: Text(
                    session.kind == ReportKind.lag
                        ? l10n.hairyReportStart
                        : l10n.hairyReportPreview,
                  ),
                ),
              ),
              SettingsSwitchListTile.adaptive(
                title: l10n.hairyReportLongPress,
                subtitle: l10n.hairyReportLongPressDescription,
                setting: AppSettings.reportLongPress,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
