// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

const hairyWellKnownKey = 'io.github.basilelt.hairychat';

/// Debug/test override for the URL the config is fetched from.
const _configUrlOverride = String.fromEnvironment('HAIRY_CONFIG_URL');

/// Non-spec extensions (custom well-known key, pack order event, opt-out data).
/// Reading is inert if the server publishes nothing. Writing a custom pack
/// order is off until approved.
const hairyPackOrderWrites = bool.fromEnvironment('HAIRY_PACK_ORDER');

class HairyServerConfig {
  final List<String> stickerRooms;
  final String? pushGatewayUrl;
  final String? mediaImportUrl;

  const HairyServerConfig({
    this.stickerRooms = const [],
    this.pushGatewayUrl,
    this.mediaImportUrl,
  });

  factory HairyServerConfig.fromWellKnown(Map<String, Object?>? wellKnown) {
    final raw = wellKnown?[hairyWellKnownKey];
    if (raw is! Map) return const HairyServerConfig();
    String? str(String key) {
      final v = raw[key];
      return v is String && v.isNotEmpty ? v : null;
    }

    final rooms = raw['sticker_rooms'];
    return HairyServerConfig(
      stickerRooms: rooms is List
          ? rooms.whereType<String>().toList()
          : const [],
      pushGatewayUrl: str('push_gateway_url'),
      mediaImportUrl: str('media_import_url'),
    );
  }

  Map<String, Object?> toJson() => {
    'sticker_rooms': stickerRooms,
    if (pushGatewayUrl != null) 'push_gateway_url': pushGatewayUrl,
    if (mediaImportUrl != null) 'media_import_url': mediaImportUrl,
  };

  @override
  bool operator ==(Object other) =>
      other is HairyServerConfig &&
      listEquals(other.stickerRooms, stickerRooms) &&
      other.pushGatewayUrl == pushGatewayUrl &&
      other.mediaImportUrl == mediaImportUrl;

  @override
  int get hashCode =>
      Object.hash(Object.hashAll(stickerRooms), pushGatewayUrl, mediaImportUrl);
}

/// Per-account config loaded from the homeserver's well-known. `loaded` stays
/// false until a cached or fetched value exists, so consumers never act on a
/// failed fetch.
class HairyServerConfigProvider extends ChangeNotifier {
  final Client client;
  HairyServerConfig _config = const HairyServerConfig();
  bool _loaded = false;
  bool _fetching = false;

  HairyServerConfigProvider(this.client);

  static final _instances = <Client, HairyServerConfigProvider>{};

  static HairyServerConfigProvider of(Client client) =>
      _instances.putIfAbsent(client, () => HairyServerConfigProvider(client));

  static HairyServerConfig? peek(Client client) {
    final p = _instances[client];
    return p != null && p._loaded ? p._config : null;
  }

  HairyServerConfig get config => _config;
  bool get loaded => _loaded;

  String get _cacheKey => 'hairy.config.${client.userID}';

  Uri? get _url {
    if (_configUrlOverride.isNotEmpty) return Uri.parse(_configUrlOverride);
    final domain = client.userID?.domain;
    if (domain == null || domain.isEmpty) return null;
    return Uri.https(domain, '/.well-known/matrix/client');
  }

  Future<HairyServerConfig?> ensureLoaded() async {
    if (!_loaded) await _loadCache();
    if (!_loaded) await refresh();
    return _loaded ? _config : null;
  }

  Future<void> start() async {
    await _loadCache();
    await refresh();
  }

  Future<void> _loadCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_cacheKey);
      if (cached == null) return;
      _set(
        HairyServerConfig.fromWellKnown({
          hairyWellKnownKey: jsonDecode(cached),
        }),
      );
    } catch (e, s) {
      Logs().w('[Hairy] cannot read cached config', e, s);
    }
  }

  Future<void> refresh() async {
    final url = _url;
    if (url == null || _fetching) return;
    _fetching = true;
    try {
      final response = await http.get(url).timeout(const Duration(seconds: 10));
      if (response.statusCode == 404) {
        _set(const HairyServerConfig());
      } else if (response.statusCode == 200) {
        final json = jsonDecode(utf8.decode(response.bodyBytes));
        if (json is Map<String, Object?>) {
          _set(HairyServerConfig.fromWellKnown(json));
        }
      } else {
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKey, jsonEncode(_config.toJson()));
    } catch (e) {
      Logs().w('[Hairy] cannot fetch server config: $e');
    } finally {
      _fetching = false;
    }
  }

  void _set(HairyServerConfig value) {
    final changed = !_loaded || value != _config;
    _config = value;
    _loaded = true;
    if (changed) notifyListeners();
  }
}
