// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/problem_report/problem_report_session.dart';
import 'package:fluffychat/utils/problem_report/lag_recorder.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:material_ui/material_ui.dart';

class ReportRecordingOverlay extends StatelessWidget {
  final Widget child;
  final LagRecorder? recorder;

  const ReportRecordingOverlay({required this.child, this.recorder, super.key});

  @override
  Widget build(BuildContext context) {
    final rec = recorder ?? LagRecorder.instance;
    return ListenableBuilder(
      listenable: rec,
      builder: (context, _) {
        if (!rec.isRecording) return child;
        return Stack(
          children: [
            child,
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Center(child: RecordingPill(recorder: rec)),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class RecordingPill extends StatefulWidget {
  final LagRecorder recorder;

  const RecordingPill({required this.recorder, super.key});

  @override
  State<RecordingPill> createState() => _RecordingPillState();
}

class _RecordingPillState extends State<RecordingPill> {
  Timer? _tick;
  bool _stopping = false;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _stop() async {
    if (_stopping) return;
    setState(() => _stopping = true);
    final session = ProblemReportSession.instance;
    final clients = Matrix.of(context).widget.clients;
    await widget.recorder.stop();
    await session.prepare(clients);
    FluffyChatApp.router.go('/rooms/settings/report/preview');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final seconds = widget.recorder.elapsedMs ~/ 1000;
    return Material(
      key: const ValueKey('report-recording-pill'),
      color: theme.colorScheme.errorContainer,
      elevation: 4,
      shape: const StadiumBorder(),
      child: Padding(
        padding: const EdgeInsets.only(left: 14, right: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.fiber_manual_record,
              size: 14,
              color: theme.colorScheme.error,
            ),
            const SizedBox(width: 8),
            Text(
              _stopping
                  ? l10n.hairyReportPreparing
                  : '${l10n.hairyReportRecording} '
                        '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
              style: TextStyle(color: theme.colorScheme.onErrorContainer),
            ),
            TextButton(
              onPressed: _stopping ? null : _stop,
              child: Text(l10n.hairyReportStop),
            ),
          ],
        ),
      ),
    );
  }
}
