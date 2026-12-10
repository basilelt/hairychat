// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver(
  responseDataCallback: (data) async {
    if (data == null) return;
    final dir = Directory(Platform.environment['PERF_OUT'] ?? 'perf_out')
      ..createSync(recursive: true);
    final label = Platform.environment['PERF_LABEL'] ?? 'run';
    File(
      '${dir.path}/$label.json',
    ).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(data));
  },
);
