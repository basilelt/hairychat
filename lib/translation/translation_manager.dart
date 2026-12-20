import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/translation/translation_prefs.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/transcription/transcription_service.dart';
import 'package:flutter/foundation.dart';
import 'package:hairy_translate/hairy_translate.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

enum TranslationPhase { idle, loading, shown, original, skipped, failed }

class EventTranslation {
  const EventTranslation(
    this.phase, {
    this.result,
    this.outcome,
    this.error,
    this.viaServer = false,
  });

  final TranslationPhase phase;
  final TranslationResult? result;
  final TranslationOutcome? outcome;
  final Object? error;

  /// Translated, or attempted, by the account's HairyChat server.
  final bool viaServer;

  static const idle = EventTranslation(TranslationPhase.idle);
}

class WifiRequired implements Exception {
  const WifiRequired();
}

class TranslationSource {
  const TranslationSource(this.content, this.isHtml);
  final String content;
  final bool isHtml;
}

/// The HairyChat server could not translate a message. [reason] is `failed`
/// (after its retries), `not_found` or `no_response`.
class RemoteTranslationFailure implements Exception {
  const RemoteTranslationFailure(this.reason);
  final String reason;
}

/// Translates on a device of the user's own account, such as their HairyChat
/// server, instead of on this device.
abstract class RemoteTranslator implements Listenable {
  ServerStatus statusFor(Event event);
  Future<TranslationResult> translate(
    Event event,
    TranslationSource source,
    String target,
  );
}

class TranslationManager extends ChangeNotifier {
  TranslationManager({
    TranslationService? service,
    ModelStore? store,
    this.prefs = const TranslationPrefs(),
    http.Client? httpClient,
  }) : _service = service,
       _store = store,
       _http = httpClient;

  static final instance = TranslationManager();

  static bool get platformSupported => !kIsWeb && !PlatformInfos.isWindows;

  RemoteTranslator? remote;

  ServerStatus remoteStatus(Event event) =>
      AppSettings.translationOnServer.value
      ? remote?.statusFor(event) ?? ServerStatus.none
      : ServerStatus.none;

  /// While the HairyChat server is online it translates; while it is offline
  /// this device does.
  bool usesRemote(Event event) => remoteStatus(event) == ServerStatus.online;

  final TranslationPrefs prefs;
  final http.Client? _http;
  TranslationService? _service;
  ModelStore? _store;
  ModelCatalog? _catalog;
  final _states = <String, ValueNotifier<EventTranslation>>{};
  final _jobs = <String, TranslationJob>{};
  final downloads = ValueNotifier<Map<String, DownloadProgress>>({});
  final _cancels = <String, CancelToken>{};
  var _installedRevision = 0;
  int get installedRevision => _installedRevision;

  Future<ModelStore> get store async {
    final existing = _store;
    if (existing != null) return existing;
    final dir = Directory(
      p.join((await getApplicationSupportDirectory()).path, 'translation'),
    );
    return _store = ModelStore(dir);
  }

  Future<TranslationService> get service async {
    final existing = _service;
    if (existing != null) return existing;
    return _service = TranslationService(
      store: await store,
      engineFactory: startEngine,
    );
  }

  String _key(Event e) => '${e.room.id}|${e.eventId}';

  ValueNotifier<EventTranslation> stateOf(Event e) =>
      _states.putIfAbsent(_key(e), () => ValueNotifier(EventTranslation.idle));

  static bool canTranslate(Event e) {
    if (e.redacted) return false;
    if (e.type != EventTypes.Message) return false;
    return const {
      MessageTypes.Text,
      MessageTypes.Notice,
      MessageTypes.Emote,
    }.contains(e.messageType);
  }

  static TranslationSource sourceOf(Event e) {
    if (AppSettings.renderHtml.value && e.isRichMessage) {
      return TranslationSource(e.formattedText, true);
    }
    return TranslationSource(e.calcUnlocalizedBody(hideReply: true), false);
  }

  String targetFor(
    String roomId,
    String appLanguageCode, {
    String? script,
    String? country,
  }) =>
      prefs.room(roomId).target ??
      prefs.globalTarget ??
      modelLanguageFromLocale(
        appLanguageCode,
        scriptCode: script,
        countryCode: country,
      );

  bool autoTranslate(String roomId) => prefs.room(roomId).auto;

  Future<void> setRoomPrefs(String roomId, RoomTranslationPrefs value) async {
    final targetChanged = prefs.room(roomId).target != value.target;
    await prefs.setRoom(roomId, value);
    for (final key in _states.keys.where((k) => k.startsWith('$roomId|'))) {
      final state = _states[key]!;
      final phase = state.value.phase;
      if (targetChanged && phase != TranslationPhase.loading) {
        state.value = EventTranslation.idle;
      } else if (phase == TranslationPhase.skipped ||
          phase == TranslationPhase.failed) {
        state.value = EventTranslation.idle;
      }
    }
    notifyListeners();
  }

  Future<void> setGlobalTarget(String? code) async {
    await prefs.setGlobalTarget(code);
    _resetAll();
  }

  void _resetAll() {
    for (final job in _jobs.values) {
      job.cancel();
    }
    _jobs.clear();
    for (final s in _states.values) {
      s.value = EventTranslation.idle;
    }
    notifyListeners();
  }

  /// [onDevice] skips the HairyChat server, when the user chose to.
  Future<void> translate(
    Event event, {
    required String target,
    bool manual = true,
    bool onDevice = false,
  }) async {
    final key = _key(event);
    final state = stateOf(event);
    final current = state.value;
    if (current.phase == TranslationPhase.loading) return;
    if (current.phase == TranslationPhase.original && current.result != null) {
      state.value = EventTranslation(
        TranslationPhase.shown,
        result: current.result,
      );
      return;
    }
    final source = sourceOf(event);
    state.value = const EventTranslation(TranslationPhase.loading);
    final remote = this.remote;
    if (!onDevice && remote != null && usesRemote(event)) {
      try {
        final result = await remote.translate(event, source, target);
        if (result.outcome != TranslationOutcome.unsupportedLanguage) {
          state.value = result.translated
              ? EventTranslation(
                  TranslationPhase.shown,
                  result: result,
                  viaServer: true,
                )
              : EventTranslation(
                  manual ? TranslationPhase.failed : TranslationPhase.skipped,
                  result: result,
                  outcome: result.outcome,
                  viaServer: true,
                );
          return;
        }
      } catch (e) {
        Logs().w('Server translation failed', e);
        state.value = EventTranslation(
          TranslationPhase.failed,
          error: e is RemoteTranslationFailure
              ? e
              : const RemoteTranslationFailure('failed'),
          viaServer: true,
        );
        return;
      }
    }
    try {
      final svc = await service;
      final known = await cachedCatalog();
      if (!await svc.isAvailable) {
        state.value = const EventTranslation(
          TranslationPhase.failed,
          error: 'unavailable',
        );
        return;
      }
      final cacheKey = '$key|${source.content.hashCode}';
      final job = svc.translate(
        key: cacheKey,
        content: source.content,
        isHtml: source.isHtml,
        target: target,
        manual: manual,
        catalog: known,
      );
      _jobs[key] = job;
      final result = await job.result;
      _jobs.remove(key);
      state.value = result.translated
          ? EventTranslation(TranslationPhase.shown, result: result)
          : EventTranslation(
              manual ? TranslationPhase.failed : TranslationPhase.skipped,
              result: result,
              outcome: result.outcome,
            );
    } on TranslationCancelled {
      _jobs.remove(key);
      state.value = EventTranslation.idle;
    } catch (e) {
      _jobs.remove(key);
      state.value = EventTranslation(TranslationPhase.failed, error: e);
    }
  }

  void cancel(Event event) {
    _jobs.remove(_key(event))?.cancel();
  }

  void showOriginal(Event event) {
    final state = stateOf(event);
    final result = state.value.result;
    if (result == null) return;
    state.value = EventTranslation(TranslationPhase.original, result: result);
  }

  void reset(Event event) {
    cancel(event);
    stateOf(event).value = EventTranslation.idle;
  }

  Future<ModelCatalog?> cachedCatalog() async {
    if (_catalog != null) return _catalog;
    final file = (await store).catalogFile;
    if (!await file.exists()) return null;
    try {
      return _catalog = ModelCatalog.fromSnapshot(await file.readAsString());
    } catch (_) {
      return null;
    }
  }

  Future<ModelCatalog?> catalog({bool refresh = false}) async {
    if (!refresh && _catalog != null) return _catalog;
    final st = await store;
    if (!refresh && await st.catalogFile.exists()) {
      try {
        return _catalog = ModelCatalog.fromSnapshot(
          await st.catalogFile.readAsString(),
        );
      } catch (_) {}
    }
    final client = _http ?? http.Client();
    try {
      final models = await client.get(Uri.parse(catalogRecordsUrl));
      final lid = await client.get(Uri.parse(lidRecordsUrl));
      if (models.statusCode != 200 || lid.statusCode != 200) {
        throw HttpException(
          'catalog HTTP ${models.statusCode}/${lid.statusCode}',
        );
      }
      final parsed = ModelCatalog.parse(models.body, lidJson: lid.body);
      await st.catalogFile.parent.create(recursive: true);
      await st.catalogFile.writeAsString(parsed.toJsonString());
      return _catalog = parsed;
    } catch (e, s) {
      Logs().w('Unable to refresh translation catalog', e, s);
      if (await st.catalogFile.exists()) {
        return _catalog = ModelCatalog.fromSnapshot(
          await st.catalogFile.readAsString(),
        );
      }
      rethrow;
    } finally {
      if (_http == null) client.close();
    }
  }

  Future<bool> _onUnmeteredNetwork() async {
    if (!PlatformInfos.isMobile) return true;
    final result = await Connectivity().checkConnectivity();
    return result.contains(ConnectivityResult.wifi) ||
        result.contains(ConnectivityResult.ethernet);
  }

  Future<void> download(
    List<ModelDirection> directions, {
    bool ignoreWifiOnly = false,
  }) async {
    final cat = await catalog() ?? (throw StateError('no catalog'));
    if (prefs.wifiOnly && !ignoreWifiOnly && !await _onUnmeteredNetwork()) {
      throw const WifiRequired();
    }
    final st = await store;
    if (await st.lidPath() == null && cat.lid != null) {
      await st.downloadLid(cat.lid!);
    }
    for (final d in directions) {
      if (_cancels.containsKey(d.key)) continue;
      final pkg = cat.package(d);
      if (pkg == null) throw StateError('no model for ${d.key}');
      final token = _cancels[d.key] = CancelToken();
      void publish(DownloadProgress? pr) {
        final next = Map<String, DownloadProgress>.of(downloads.value);
        if (pr == null) {
          next.remove(d.key);
        } else {
          next[d.key] = pr;
        }
        downloads.value = next;
      }

      publish(DownloadProgress(0, pkg.size));
      try {
        try {
          await st.download(pkg, cancel: token, onProgress: publish);
        } on DownloadFailed catch (e) {
          if (!e.message.contains('HTTP 404')) rethrow;
          final fresh = await catalog(refresh: true);
          final again = fresh?.package(d);
          if (again == null) rethrow;
          await st.download(again, cancel: token, onProgress: publish);
        }
      } finally {
        _cancels.remove(d.key);
        publish(null);
        _installedRevision++;
      }
    }
    _resetUnavailable();
    notifyListeners();
  }

  void _resetUnavailable() {
    for (final state in _states.values) {
      final phase = state.value.phase;
      if (phase == TranslationPhase.skipped ||
          phase == TranslationPhase.failed) {
        state.value = EventTranslation.idle;
      }
    }
  }

  void cancelDownload(ModelDirection d) => _cancels[d.key]?.cancel();

  Future<void> delete(ModelDirection d) async {
    await (await store).delete(d);
    _installedRevision++;
    final svc = _service;
    if (svc != null) {
      svc.clearCache();
      await svc.unloadModels();
    }
    _resetAll();
  }

  Future<void> deleteAll() async {
    final st = await store;
    await st.deleteAll();
    final svc = _service;
    if (svc != null) {
      await svc.dispose();
      _service = null;
    }
    _installedRevision++;
    _resetAll();
  }

  Future<List<InstalledModel>> installed() async =>
      (await store).listInstalled();

  Future<int> diskUsage() async => (await store).diskUsage();
}
