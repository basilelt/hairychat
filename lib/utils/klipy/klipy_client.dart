// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:fluffychat/utils/secure_storage.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const klipyPartnerUrl = 'https://partner.klipy.com';
const klipyMaxSendBytes = 4 * 1024 * 1024;
const klipyPerPage = 24;

class KlipyFile {
  final Uri url;
  final String format;
  final int? width;
  final int? height;
  final int? size;
  const KlipyFile(this.url, this.format, {this.width, this.height, this.size});

  String get mimeType => 'image/$format';
}

class KlipyGif {
  final String slug;
  final String title;
  final KlipyFile preview;
  final KlipyFile send;
  const KlipyGif(this.slug, this.title, this.preview, this.send);
}

class KlipyPage {
  final List<KlipyGif> items;
  final bool hasNext;
  const KlipyPage(this.items, this.hasNext);
}

KlipyFile? _file(Map? sizes, String size, List<String> formats) {
  final s = sizes?[size];
  if (s is! Map) return null;
  for (final f in formats) {
    final v = s[f];
    if (v is Map && v['url'] is String) {
      final url = Uri.tryParse(v['url'] as String);
      if (url == null) continue;
      return KlipyFile(
        url,
        f,
        width: (v['width'] as num?)?.toInt(),
        height: (v['height'] as num?)?.toInt(),
        size: (v['size'] as num?)?.toInt(),
      );
    }
  }
  return null;
}

KlipyGif? parseKlipyItem(Object? raw) {
  if (raw is! Map) return null;
  final slug = raw['slug'];
  final file = raw['file'];
  if (slug is! String || file is! Map) return null;
  KlipyFile? preview;
  for (final size in ['sm', 'xs', 'md']) {
    preview ??= _file(file, size, ['webp', 'gif']);
  }
  KlipyFile? send;
  // Bridges convert GIFs to video but fail on animated WebP, so any GIF wins.
  for (final format in ['gif', 'webp']) {
    for (final size in ['md', 'hd', 'sm', 'xs']) {
      final f = _file(file, size, [format]);
      if (f != null && (f.size ?? 0) <= klipyMaxSendBytes) {
        send ??= f;
      }
    }
  }
  if (preview == null || send == null) return null;
  return KlipyGif(slug, (raw['title'] as String?) ?? slug, preview, send);
}

KlipyPage parseKlipyPage(Object? json, {int perPage = klipyPerPage}) {
  final data = json is Map ? json['data'] : null;
  final list = data is Map ? data['data'] : null;
  final items = <KlipyGif>[
    if (list is List)
      for (final e in list) ?parseKlipyItem(e),
  ];
  final hasNext = data is Map && data['has_next'] is bool
      ? data['has_next'] as bool
      : (list is List && list.length >= perPage);
  return KlipyPage(items, hasNext);
}

class KlipyException implements Exception {
  final String message;
  const KlipyException(this.message);
  @override
  String toString() => message;
}

class KlipySettings {
  static const _keyName = 'hairy.klipy.api_key';
  static const _customerName = 'hairy.klipy.customer_id';
  static const _storage = FlutterSecureStorage(mOptions: macOsStorageOptions);

  static String? _key;
  static bool _keyLoaded = false;

  static Future<String?> apiKey() async {
    if (!_keyLoaded) {
      try {
        _key = await _storage.read(key: _keyName);
      } catch (_) {
        _key = null;
      }
      _keyLoaded = true;
    }
    return _key == null || _key!.isEmpty ? null : _key;
  }

  static Future<void> setApiKey(String? value) async {
    final v = value?.trim();
    _key = v == null || v.isEmpty ? null : v;
    _keyLoaded = true;
    if (_key == null) {
      await _storage.delete(key: _keyName);
    } else {
      await _storage.write(key: _keyName, value: _key);
    }
  }

  static Future<String> customerId() async {
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString(_customerName);
    if (id == null) {
      final r = Random.secure();
      id = List.generate(
        16,
        (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      await prefs.setString(_customerName, id);
    }
    return id;
  }
}

class KlipyClient {
  static String baseUrl = 'https://api.klipy.com';
  static http.Client Function() httpClientFactory = http.Client.new;

  final String apiKey;
  final String customerId;
  KlipyClient(this.apiKey, this.customerId);

  static final _trendingCache = <String, (DateTime, KlipyPage)>{};

  Uri _uri(String path, Map<String, String> query) => Uri.parse(
    '$baseUrl/api/v1/$apiKey/$path',
  ).replace(queryParameters: query);

  Future<KlipyPage> _get(Uri uri) async {
    final client = httpClientFactory();
    try {
      final response = await client
          .get(uri)
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        throw KlipyException('HTTP ${response.statusCode}');
      }
      return parseKlipyPage(jsonDecode(utf8.decode(response.bodyBytes)));
    } finally {
      client.close();
    }
  }

  Future<KlipyPage> trending({int page = 1}) async {
    final key = '$apiKey|$page';
    final cached = _trendingCache[key];
    if (cached != null &&
        DateTime.now().difference(cached.$1) < const Duration(minutes: 10)) {
      return cached.$2;
    }
    final result = await _get(
      _uri('gifs/trending', {
        'page': '$page',
        'per_page': '$klipyPerPage',
        'customer_id': customerId,
      }),
    );
    _trendingCache[key] = (DateTime.now(), result);
    return result;
  }

  Future<KlipyPage> search(String query, {int page = 1}) => _get(
    _uri('gifs/search', {
      'q': query,
      'page': '$page',
      'per_page': '$klipyPerPage',
      'customer_id': customerId,
    }),
  );

  Future<Uint8List> download(KlipyFile file) async {
    final client = httpClientFactory();
    try {
      final response = await client
          .get(file.url)
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw KlipyException('HTTP ${response.statusCode}');
      }
      if (response.bodyBytes.length > klipyMaxSendBytes) {
        throw const KlipyException('too_large');
      }
      return response.bodyBytes;
    } finally {
      client.close();
    }
  }

  Future<void> reportShare(String slug, String query) async {
    final client = httpClientFactory();
    try {
      await client
          .post(
            _uri('gifs/share/$slug', const {}),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'customer_id': customerId, 'q': query}),
          )
          .timeout(const Duration(seconds: 10));
    } catch (_) {
    } finally {
      client.close();
    }
  }
}
