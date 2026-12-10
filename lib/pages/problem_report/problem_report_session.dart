// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/problem_report/device_info.dart';
import 'package:fluffychat/utils/problem_report/lag_recorder.dart';
import 'package:fluffychat/utils/problem_report/log_buffer.dart';
import 'package:fluffychat/utils/problem_report/problem_report.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

class ProblemReportSession extends ChangeNotifier {
  static final ProblemReportSession instance = ProblemReportSession();

  ReportKind kind = ReportKind.lag;
  String description = '';
  ProblemReport? report;
  bool preparing = false;

  void setKind(ReportKind value) {
    kind = value;
    notifyListeners();
  }

  Future<void> prepare(List<Client> clients) async {
    preparing = true;
    notifyListeners();
    try {
      final device = await collectDeviceInfo();
      report = ProblemReportBuilder.build(
        kind: kind,
        clients: clients,
        deviceInfo: device,
        settings: {
          'render_html': AppSettings.renderHtml.value,
          'autoplay_images': AppSettings.autoplayImages.value,
          'navigation_rail': AppSettings.displayNavigationRail.value,
          'font_size_factor': AppSettings.fontSizeFactor.value,
          'message_preview_max_lines': AppSettings.messagePreviewMaxLines.value,
        },
        capture: kind == ReportKind.lag ? LagRecorder.instance.capture : null,
        description: description,
        logs: LogRing.instance.since(ProblemReportBuilder.logWindow),
      );
    } finally {
      preparing = false;
      notifyListeners();
    }
  }

  void clear() {
    report = null;
    description = '';
    LagRecorder.instance.discard();
    notifyListeners();
  }
}
