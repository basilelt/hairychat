// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/utils/updater/app_version.dart';
import 'package:fluffychat/utils/updater/release_info.dart';
import 'package:http/http.dart' as http;

class UpdateException implements Exception {
  final String message;
  const UpdateException(this.message);

  @override
  String toString() => 'UpdateException: $message';
}

class UpdateCancelled implements Exception {
  const UpdateCancelled();
}

class CancelToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;
}

class UpdateService {
  static const _defaultHosts = {
    'github.com',
    'objects.githubusercontent.com',
    'release-assets.githubusercontent.com',
  };

  final Uri releaseUrl;
  final Set<String> allowedHosts;
  final bool allowInsecure;
  final String userAgent;
  final http.Client _client;

  UpdateService({
    required String appVersion,
    http.Client? client,
    Uri? releaseUrl,
    Set<String>? allowedHosts,
    this.allowInsecure = false,
  }) : _client = client ?? http.Client(),
       releaseUrl = releaseUrl ?? Uri.parse(AppConfig.latestReleaseApiUrl),
       allowedHosts = allowedHosts ?? _defaultHosts,
       userAgent = 'HairyChat/$appVersion';

  void close() => _client.close();

  bool isAllowed(Uri url) =>
      (url.scheme == 'https' || (allowInsecure && url.scheme == 'http')) &&
      allowedHosts.contains(url.host);

  /// Returns null on any failure, update checks must never bother the user.
  Future<ReleaseInfo?> fetchLatest() async {
    try {
      final response = await _client
          .get(
            releaseUrl,
            headers: {
              'Accept': 'application/vnd.github+json',
              'User-Agent': userAgent,
            },
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return null;
      return ReleaseInfo.fromJson(jsonDecode(utf8.decode(response.bodyBytes)));
    } catch (_) {
      return null;
    }
  }

  static bool isNewer(ReleaseInfo release, AppVersion current) =>
      release.version > current;

  Future<File> download(
    ReleaseAsset asset,
    File destination, {
    void Function(int received, int? total)? onProgress,
    CancelToken? cancel,
  }) async {
    final expected = asset.sha256;
    if (expected == null) {
      throw const UpdateException('The release asset has no SHA-256 digest');
    }
    var url = asset.url;
    http.StreamedResponse? response;
    for (var hop = 0; hop < 6; hop++) {
      if (!isAllowed(url)) {
        throw UpdateException('Refusing to download from ${url.host}');
      }
      final request = http.Request('GET', url)
        ..followRedirects = false
        ..headers['User-Agent'] = userAgent;
      response = await _client
          .send(request)
          .timeout(const Duration(seconds: 30));
      final location = response.headers['location'];
      if (response.statusCode >= 300 &&
          response.statusCode < 400 &&
          location != null) {
        await response.stream.drain<void>();
        url = url.resolve(location);
        response = null;
        continue;
      }
      break;
    }
    if (response == null || response.statusCode != 200) {
      throw UpdateException('Download failed (${response?.statusCode})');
    }

    await destination.parent.create(recursive: true);
    if (await destination.exists()) await destination.delete();
    final sink = destination.openWrite();
    var received = 0;
    final total = response.contentLength ?? asset.size;
    try {
      await for (final chunk in response.stream) {
        if (cancel?.isCancelled ?? false) throw const UpdateCancelled();
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
      await sink.flush();
      await sink.close();
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {}
      if (await destination.exists()) await destination.delete();
      rethrow;
    }
    if (!await verifySha256(destination, expected)) {
      await destination.delete();
      throw const UpdateException('SHA-256 mismatch, download discarded');
    }
    return destination;
  }

  static Future<bool> verifySha256(File file, String expectedHex) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString() == expectedHex.toLowerCase();
  }
}
