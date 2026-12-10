// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/utils/problem_report/issue_url.dart';
import 'package:flutter_test/flutter_test.dart';

Uri build(Map<String, String> fields, {int limit = IssueUrl.maxLength}) =>
    IssueUrl.build(
      base: AppConfig.newIssueUrl,
      template: AppConfig.problemReportTemplate,
      title: 'Lag report',
      fields: fields,
      limit: limit,
    );

void main() {
  test('points at the configured repository and template', () {
    final url = build({'summary': 'hi'});
    expect(url.host, 'github.com');
    expect(url.path, AppConfig.newIssueUrl.path);
    expect(url.queryParameters['template'], 'problem_report.yml');
    expect(url.queryParameters['title'], 'Lag report');
    expect(url.queryParameters['summary'], 'hi');
  });

  test('short reports are untouched', () {
    final url = build({'summary': 'a & b = c\nline 2 é 🙂'});
    expect(url.queryParameters['summary'], 'a & b = c\nline 2 é 🙂');
    expect(url.toString(), isNot(contains('+')));
  });

  test('long reports are cut to the limit, longest field first', () {
    final url = build({
      'kind': 'Lag',
      'environment': '2.11.6 / Android 15',
      'summary': List.generate(2000, (i) => 'frame $i is slow').join('\n'),
    });
    expect(url.toString().length, lessThanOrEqualTo(IssueUrl.maxLength));
    expect(url.queryParameters['kind'], 'Lag');
    expect(url.queryParameters['environment'], '2.11.6 / Android 15');
    expect(url.queryParameters['summary'], endsWith(IssueUrl.truncationNote));
  });

  test('multi-byte text is measured after encoding', () {
    final url = build({'summary': '🙂é' * 3000});
    expect(url.toString().length, lessThanOrEqualTo(IssueUrl.maxLength));
    expect(url.queryParameters['summary'], isNotEmpty);
  });

  test('tiny limits drop fields and shorten the title instead of looping', () {
    final url = build({'summary': 'x' * 500}, limit: 120);
    expect(url.toString().length, lessThanOrEqualTo(120));
  });
}
