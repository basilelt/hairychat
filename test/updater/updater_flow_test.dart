// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fluffychat/utils/updater/app_version.dart';
import 'package:fluffychat/utils/updater/release_info.dart';
import 'package:fluffychat/utils/updater/update_checker.dart';
import 'package:fluffychat/utils/updater/update_installer.dart';
import 'package:fluffychat/utils/updater/update_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _Store implements UpdateStore {
  @override
  bool autoCheckEnabled = true;
  @override
  String lastCheckDate = '';
  @override
  String skippedVersion = '';
  @override
  Future<void> setLastCheckDate(String value) async => lastCheckDate = value;
  @override
  Future<void> setSkippedVersion(String value) async => skippedVersion = value;
}

void main() {
  test('check, download, verify and replace an AppImage end to end', () async {
    final dir = await Directory.systemTemp.createTemp('hairy-flow');
    addTearDown(() => dir.delete(recursive: true));
    final target = File('${dir.path}/HairyChat.AppImage')
      ..writeAsStringSync('old image');
    final payload = utf8.encode('#!/bin/sh\necho new image\n' * 200);
    final server = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) {
      final base = 'http://127.0.0.1:${server.port}';
      if (req.uri.path == '/latest') {
        req.response.write(
          jsonEncode({
            'tag_name': 'v2.11.6-hairy.2',
            'prerelease': false,
            'draft': false,
            'body': 'notes',
            'html_url': '$base/release',
            'assets': [
              {
                'name': 'HairyChat-2.11.6-hairy.2-linux-x64.AppImage',
                'browser_download_url': '$base/dl',
                'size': payload.length,
                'digest': 'sha256:${sha256.convert(payload)}',
              },
            ],
          }),
        );
      } else {
        req.response.add(payload);
      }
      req.response.close();
    });

    final service = UpdateService(
      appVersion: '2.11.6-hairy.1',
      releaseUrl: Uri.parse('http://127.0.0.1:${server.port}/latest'),
      allowedHosts: {'127.0.0.1'},
      allowInsecure: true,
    );
    final checker = UpdateChecker(
      service: service,
      store: _Store(),
      current: AppVersion.tryParse('2.11.6-hairy.1'),
      isReleaseBuild: true,
      platformSupported: true,
    );
    final outcome = await checker.check(manual: false);
    expect(outcome.status, UpdateStatus.available);

    final env = UpdateEnvironment(
      os: UpdateOs.linux,
      arch: UpdateArch.x64,
      appImagePath: target.path,
    );
    final plan = planUpdate(outcome.release!, env);
    expect(plan.kind, UpdateKind.appImage);
    var progressed = 0;
    final result = await UpdateInstaller(service, env).install(
      outcome.release!,
      plan,
      onProgress: (received, total) => progressed = received,
    );
    expect(result, InstallResult.appImageReplaced);
    expect(progressed, payload.length);
    expect(await target.readAsBytes(), payload);
    expect(target.statSync().mode & 0x49, 0x49);
    expect(dir.listSync().map((e) => e.path.split('/').last), [
      'HairyChat.AppImage',
    ]);
    final again = await checker.check(manual: false);
    expect(again.status, UpdateStatus.skipped);
  }, skip: Platform.isWindows);
}
