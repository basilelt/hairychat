// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/updater/app_version.dart';
import 'package:fluffychat/utils/updater/release_info.dart';
import 'package:fluffychat/utils/updater/update_checker.dart';
import 'package:fluffychat/utils/updater/update_installer.dart';
import 'package:fluffychat/utils/updater/update_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

AppVersion v(String s) => AppVersion.tryParse(s)!;

Map<String, Object?> assetJson(String name, [String? digest, int size = 3]) => {
  'name': name,
  'browser_download_url':
      'https://github.com/basilelt/hairychat/releases/download/v2.11.6-hairy.2/$name',
  'size': size,
  'digest': ?digest,
};

Map<String, Object?> releaseJson({
  String tag = 'v2.11.6-hairy.2',
  bool prerelease = false,
  List<Map<String, Object?>>? assets,
}) {
  final ver = tag.replaceFirst('v', '');
  return {
    'tag_name': tag,
    'prerelease': prerelease,
    'draft': false,
    'body': 'notes',
    'html_url': 'https://github.com/basilelt/hairychat/releases/tag/$tag',
    'assets':
        assets ??
        [
          for (final n in [
            'HairyChat-$ver-universal.apk',
            'HairyChat-$ver-windows-x64-setup.exe',
            'HairyChat-$ver-linux-x64.AppImage',
            'HairyChat-$ver-linux-arm64.AppImage',
            'HairyChat-$ver-linux-x64.tar.gz',
            'HairyChat-$ver-macos.zip',
            'HairyChat-$ver-macos.dmg',
          ])
            assetJson(n, 'sha256:${'a' * 64}'),
        ],
  };
}

class MemoryStore implements UpdateStore {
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
  group('AppVersion', () {
    test('orders hairy suffixes and cores', () {
      expect(v('2.11.6-hairy.2') > v('2.11.6-hairy.1'), isTrue);
      expect(v('2.11.6-hairy.1') > v('2.11.6'), isTrue);
      expect(v('2.12.0') > v('2.11.6-hairy.9'), isTrue);
      expect(v('2.11.10') > v('2.11.9'), isTrue);
      expect(v('2.11.6-hairy.2') == v('2.11.6-hairy.2'), isTrue);
    });

    test('prereleases rank below their release', () {
      expect(v('2.11.6-dev').isPreRelease, isTrue);
      expect(v('2.11.6') > v('2.11.6-rc.1'), isTrue);
    });

    test('rejects garbage and strips v', () {
      expect(AppVersion.tryParse('latest'), isNull);
      expect(AppVersion.tryParse('v1.2'), isNull);
      expect(v('v1.2.3').core, '1.2.3');
    });

    test('never offers a downgrade', () {
      final r = ReleaseInfo.fromJson(releaseJson(tag: 'v2.11.6-hairy.1'))!;
      expect(UpdateService.isNewer(r, v('2.11.6-hairy.2')), isFalse);
      expect(UpdateService.isNewer(r, v('2.11.6-hairy.1')), isFalse);
      expect(UpdateService.isNewer(r, v('2.11.6')), isTrue);
    });
  });

  group('ReleaseInfo', () {
    test('plainNotes strips markdown syntax', () {
      final r = ReleaseInfo.fromJson({
        ...releaseJson(),
        'body':
            "## What's Changed\r\n* **Voice** fixes by @someone in [#12](https://example.com/12)\r\n\r\n\r\n\r\n**Full Changelog**: `v1...v2`",
      })!;
      expect(
        r.plainNotes,
        "What's Changed\n• Voice fixes by @someone in #12\n\nFull Changelog: v1...v2",
      );
    });
    test('drops prereleases, drafts and bad tags', () {
      expect(ReleaseInfo.fromJson(releaseJson(prerelease: true)), isNull);
      expect(
        ReleaseInfo.fromJson(releaseJson(tag: 'v2.11.6-citest.1')),
        isNull,
      );
      expect(ReleaseInfo.fromJson({...releaseJson(), 'draft': true}), isNull);
      expect(ReleaseInfo.fromJson('x'), isNull);
    });

    test('parses digest only when well formed', () {
      expect(
        ReleaseAsset.fromJson(assetJson('a', 'sha256:${'AB' * 32}'))!.sha256,
        'ab' * 32,
      );
      expect(ReleaseAsset.fromJson(assetJson('a', 'sha1:abc'))!.sha256, isNull);
      expect(ReleaseAsset.fromJson(assetJson('a'))!.sha256, isNull);
    });
  });

  group('planUpdate', () {
    final release = ReleaseInfo.fromJson(releaseJson())!;
    UpdatePlan plan(UpdateEnvironment env) => planUpdate(release, env);

    test('android and windows', () {
      expect(
        plan(const UpdateEnvironment(os: UpdateOs.android)).asset!.name,
        'HairyChat-2.11.6-hairy.2-universal.apk',
      );
      expect(
        plan(const UpdateEnvironment(os: UpdateOs.windows)).asset!.name,
        'HairyChat-2.11.6-hairy.2-windows-x64-setup.exe',
      );
    });

    test('linux appimage per arch, else release page', () {
      for (final arch in [UpdateArch.x64, UpdateArch.arm64]) {
        final p = plan(
          UpdateEnvironment(
            os: UpdateOs.linux,
            arch: arch,
            appImagePath: '/x/H.AppImage',
          ),
        );
        expect(p.kind, UpdateKind.appImage);
        expect(p.asset!.name, endsWith('linux-${arch.name}.AppImage'));
      }
      expect(
        plan(
          const UpdateEnvironment(os: UpdateOs.linux, arch: UpdateArch.x64),
        ).kind,
        UpdateKind.releasePage,
      );
    });

    test('macos zip when writable, dmg otherwise', () {
      expect(
        plan(
          const UpdateEnvironment(
            os: UpdateOs.macos,
            macosBundlePath: '/Applications/HairyChat.app',
            macosBundleWritable: true,
          ),
        ).kind,
        UpdateKind.macosZip,
      );
      expect(
        plan(
          const UpdateEnvironment(
            os: UpdateOs.macos,
            macosBundlePath: '/Applications/HairyChat.app',
          ),
        ).kind,
        UpdateKind.macosDmg,
      );
    });

    test('missing asset falls back to the release page', () {
      final bare = ReleaseInfo.fromJson(releaseJson(assets: []))!;
      expect(
        planUpdate(bare, const UpdateEnvironment(os: UpdateOs.android)).kind,
        UpdateKind.releasePage,
      );
    });
  });

  group('macosBundlePath', () {
    bool exists(String p) => p == '/Applications/HairyChat.app';
    test('uses the running bundle', () {
      expect(
        UpdateInstaller.macosBundlePath(
          '/Users/me/Apps/HairyChat.app/Contents/MacOS/fluffychat',
          '/Users/me',
          exists,
        ),
        '/Users/me/Apps/HairyChat.app',
      );
    });
    test('maps Caskroom and translocation to Applications', () {
      for (final exe in [
        '/opt/homebrew/Caskroom/hairychat/2.11.6/HairyChat.app/Contents/MacOS/fluffychat',
        '/private/var/AppTranslocation/X/d/HairyChat.app/Contents/MacOS/fluffychat',
      ]) {
        expect(
          UpdateInstaller.macosBundlePath(exe, '/Users/me', exists),
          '/Applications/HairyChat.app',
        );
      }
      expect(
        UpdateInstaller.macosBundlePath(
          '/opt/homebrew/Caskroom/hairychat/1/HairyChat.app/Contents/MacOS/f',
          null,
          (_) => false,
        ),
        isNull,
      );
    });
  });

  group('UpdateChecker', () {
    late MemoryStore store;
    late HttpServer server;
    late UpdateService service;
    var body = releaseJson();
    var status = 200;
    var hits = 0;

    setUp(() async {
      store = MemoryStore();
      hits = 0;
      status = 200;
      body = releaseJson();
      server = await HttpServer.bind('127.0.0.1', 0);
      server.listen((req) {
        hits++;
        req.response.statusCode = status;
        req.response.write(jsonEncode(body));
        req.response.close();
      });
      service = UpdateService(
        appVersion: '2.11.6-hairy.1',
        releaseUrl: Uri.parse('http://127.0.0.1:${server.port}/latest'),
        allowedHosts: {'127.0.0.1'},
        allowInsecure: true,
      );
    });
    tearDown(() => server.close(force: true));

    UpdateChecker checker({
      String version = '2.11.6-hairy.1',
      bool release = true,
      bool supported = true,
      DateTime? now,
    }) => UpdateChecker(
      service: service,
      store: store,
      current: v(version),
      isReleaseBuild: release,
      platformSupported: supported,
      now: () => now ?? DateTime(2026, 12, 11),
    );

    test('offers a newer release once per day', () async {
      final c = checker();
      final first = await c.check(manual: false);
      expect(first.status, UpdateStatus.available);
      expect(store.lastCheckDate, '2026-12-11');
      expect((await c.check(manual: false)).status, UpdateStatus.skipped);
      expect(hits, 1);
      final next = checker(now: DateTime(2026, 12, 12));
      expect((await next.check(manual: false)).status, UpdateStatus.available);
    });

    test('manual check ignores the daily limit and skip', () async {
      final c = checker();
      await c.check(manual: false);
      await c.skip((await c.check(manual: true)).release!);
      expect((await c.check(manual: false)).status, UpdateStatus.skipped);
      expect((await c.check(manual: true)).status, UpdateStatus.available);
    });

    test('toggle off disables auto check but not manual', () async {
      store.autoCheckEnabled = false;
      final c = checker();
      expect((await c.check(manual: false)).status, UpdateStatus.skipped);
      expect(hits, 0);
      expect((await c.check(manual: true)).status, UpdateStatus.available);
    });

    test('dev, debug and unsupported builds never check', () async {
      for (final c in [
        checker(version: '2.11.6-dev'),
        checker(release: false),
        checker(supported: false),
      ]) {
        expect((await c.check(manual: false)).status, UpdateStatus.unsupported);
        expect((await c.check(manual: true)).status, UpdateStatus.unsupported);
      }
      expect(hits, 0);
    });

    test('up to date, newer-installed and prerelease', () async {
      expect(
        (await checker(version: '2.11.6-hairy.2').check(manual: true)).status,
        UpdateStatus.upToDate,
      );
      expect(
        (await checker(version: '2.12.0').check(manual: true)).status,
        UpdateStatus.upToDate,
      );
      body = releaseJson(tag: 'v2.12.0-beta.1', prerelease: true);
      expect((await checker().check(manual: true)).status, UpdateStatus.failed);
    });

    test('errors fail silently', () async {
      status = 403;
      expect((await checker().check(manual: true)).status, UpdateStatus.failed);
      await server.close(force: true);
      expect((await checker().check(manual: true)).status, UpdateStatus.failed);
    });
  });

  group('skip persistence', () {
    test('survives a new store instance', () async {
      SharedPreferences.setMockInitialValues({});
      await AppSettings.init(loadWebConfigFile: false);
      const store = AppSettingsUpdateStore();
      expect(store.skippedVersion, '');
      expect(store.autoCheckEnabled, isTrue);
      await store.setSkippedVersion('v2.11.6-hairy.2');
      expect(const AppSettingsUpdateStore().skippedVersion, 'v2.11.6-hairy.2');
      expect(
        AppSettings.store.getString('chat.hairy.skipped_update_version'),
        'v2.11.6-hairy.2',
      );
    });
  });

  group('download and replace', () {
    late Directory tmp;
    late HttpServer server;
    final payload = utf8.encode('new appimage bytes' * 1000);
    final good = sha256.convert(payload).toString();
    var redirectToEvil = false;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('hairy-updater');
      redirectToEvil = false;
      server = await HttpServer.bind('127.0.0.1', 0);
      server.listen((req) {
        if (req.uri.path == '/redirect') {
          req.response.statusCode = 302;
          req.response.headers.set(
            'location',
            redirectToEvil
                ? 'http://evil.example/x'
                : 'http://127.0.0.1:${server.port}/file',
          );
        } else {
          req.response.add(payload);
        }
        req.response.close();
      });
    });
    tearDown(() async {
      await server.close(force: true);
      await tmp.delete(recursive: true);
    });

    UpdateService service() => UpdateService(
      appVersion: '1',
      allowedHosts: {'127.0.0.1'},
      allowInsecure: true,
    );

    ReleaseAsset asset(String path, String? sum) => ReleaseAsset(
      name: 'a.AppImage',
      url: Uri.parse('http://127.0.0.1:${server.port}$path'),
      sha256: sum,
    );

    test(
      'verifies digest, follows allowed redirects, reports progress',
      () async {
        var last = 0;
        final f = await service().download(
          asset('/redirect', good),
          File('${tmp.path}/out'),
          onProgress: (r, t) => last = r,
        );
        expect(await f.readAsBytes(), payload);
        expect(last, payload.length);
      },
    );

    test('refuses missing or wrong digest and deletes the file', () async {
      final out = File('${tmp.path}/out');
      await expectLater(
        service().download(asset('/file', null), out),
        throwsA(isA<UpdateException>()),
      );
      await expectLater(
        service().download(asset('/file', 'b' * 64), out),
        throwsA(isA<UpdateException>()),
      );
      expect(out.existsSync(), isFalse);
    });

    test('refuses redirects and urls to other hosts', () async {
      redirectToEvil = true;
      await expectLater(
        service().download(asset('/redirect', good), File('${tmp.path}/o')),
        throwsA(isA<UpdateException>()),
      );
      final strict = UpdateService(appVersion: '1');
      await expectLater(
        strict.download(asset('/file', good), File('${tmp.path}/o')),
        throwsA(isA<UpdateException>()),
      );
      expect(strict.isAllowed(Uri.parse('https://github.com/x')), isTrue);
      expect(
        strict.isAllowed(
          Uri.parse('https://release-assets.githubusercontent.com/x'),
        ),
        isTrue,
      );
      expect(strict.isAllowed(Uri.parse('http://github.com/x')), isFalse);
      expect(
        strict.isAllowed(Uri.parse('https://github.com.evil.io/x')),
        isFalse,
      );
    });

    test('cancel leaves no file', () async {
      final cancel = CancelToken()..cancel();
      final out = File('${tmp.path}/out');
      await expectLater(
        service().download(asset('/file', good), out, cancel: cancel),
        throwsA(isA<UpdateCancelled>()),
      );
      expect(out.existsSync(), isFalse);
    });

    test('appimage replace is atomic and executable', () async {
      final target = File('${tmp.path}/HairyChat.AppImage')
        ..writeAsStringSync('old');
      final part = File('${tmp.path}/.part');
      await service().download(asset('/file', good), part);
      await UpdateInstaller.finishAppImageReplace(part, target.path);
      expect(part.existsSync(), isFalse);
      expect(await target.readAsBytes(), payload);
      expect(target.statSync().mode & 0x49, 0x49);
    });
  }, skip: Platform.isWindows);

  group('macos updater helper', () {
    test('replaces the bundle, strips quarantine and relaunches', () async {
      final tmp = await Directory.systemTemp.createTemp('hairy-swap');
      addTearDown(() => tmp.delete(recursive: true));
      final bin = Directory('${tmp.path}/bin')..createSync();
      for (final (name, body) in [
        ('plutil', 'echo io.example.app'),
        ('xattr', 'echo "xattr \$*" >> "${tmp.path}/log"'),
        ('open', 'echo "open \$*" >> "${tmp.path}/log"'),
      ]) {
        File('${bin.path}/$name').writeAsStringSync('#!/bin/sh\n$body\n');
        await Process.run('chmod', ['+x', '${bin.path}/$name']);
      }
      final helper = File(
        '${tmp.path}/Run.app/Contents/Helpers/HairyUpdater.app/Contents/MacOS/HairyUpdater',
      )..createSync(recursive: true);
      File('macos/HairyUpdater/HairyUpdater').copySync(helper.path);
      final data = Directory(
        '${tmp.path}/home/Library/Containers/io.example.app/Data',
      )..createSync(recursive: true);
      Directory('${data.path}/new/Contents').createSync(recursive: true);
      File('${data.path}/new/Contents/v').writeAsStringSync('new');
      Directory('${tmp.path}/Apps/H.app/Contents').createSync(recursive: true);
      File('${tmp.path}/Apps/H.app/Contents/v').writeAsStringSync('old');
      final job = File('${data.path}/hairychat-update.job')
        ..writeAsStringSync(
          '99999999\n${data.path}/new\n${tmp.path}/Apps/H.app\n',
        );
      final r = await Process.run(
        '/bin/sh',
        [helper.path],
        environment: {
          'HOME': '${tmp.path}/home',
          'PATH': '${bin.path}:${Platform.environment['PATH']}',
        },
      );
      final updateLog = File('${data.path}/hairychat-update.log');
      expect(r.exitCode, 0, reason: updateLog.readAsStringSync());
      expect(
        File('${tmp.path}/Apps/H.app/Contents/v').readAsStringSync(),
        'new',
      );
      expect(Directory('${tmp.path}/Apps').listSync().length, 1);
      expect(job.existsSync(), isFalse);
      final log = File('${tmp.path}/log').readAsStringSync();
      expect(log, contains('xattr -dr com.apple.quarantine ${data.path}/new'));
      expect(log, contains('open ${tmp.path}/Apps/H.app'));
    });
  }, skip: Platform.isWindows);
}
