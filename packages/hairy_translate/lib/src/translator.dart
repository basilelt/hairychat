import 'dart:async';
import 'dart:collection';

import 'catalog.dart';
import 'engine.dart';
import 'html_protect.dart';
import 'languages.dart';
import 'model_store.dart';

enum TranslationOutcome {
  translated,
  sameLanguage,
  undetected,
  nothingToTranslate,
  unsupportedLanguage,
  modelsMissing,
}

class TranslationResult {
  const TranslationResult(
    this.outcome, {
    this.html,
    this.source,
    this.target,
    this.missing = const [],
  });

  final TranslationOutcome outcome;
  final String? html;
  final String? source;
  final String? target;
  final List<ModelDirection> missing;

  bool get translated => outcome == TranslationOutcome.translated;
}

class DetectedLanguage {
  const DetectedLanguage(this.code, this.probability, this.runnerUp);
  final String code;
  final double probability;
  final LanguageGuess? runnerUp;
}

class TranslationCancelled implements Exception {
  const TranslationCancelled();
}

class TranslationJob {
  TranslationJob._(this._cancel, this.result);

  final void Function() _cancel;
  final Future<TranslationResult> result;

  void cancel() => _cancel();
}

class _Queued {
  _Queued(this.run, this.completer);
  final Future<TranslationResult> Function() run;
  final Completer<TranslationResult> completer;
  var cancelled = false;
}

typedef EngineFactory = Future<TranslationEngine?> Function();

class TranslationService {
  TranslationService({
    required this.store,
    required EngineFactory engineFactory,
    this.idleUnload = const Duration(seconds: 90),
    this.cacheSize = 400,
  }) : _engineFactory = engineFactory;

  final ModelStore store;
  final EngineFactory _engineFactory;
  final Duration idleUnload;
  final int cacheSize;

  TranslationEngine? _engine;
  Future<TranslationEngine?>? _starting;
  var _lidLoaded = false;
  final _queue = Queue<_Queued>();
  var _running = false;
  Timer? _idle;
  final _cache = <String, TranslationResult>{};
  final _engineModels = <String, EngineModel>{};

  Future<TranslationEngine?> _ensureEngine() {
    final engine = _engine;
    if (engine != null) return Future.value(engine);
    return _starting ??= _engineFactory().then((e) {
      _engine = e;
      if (e == null) _starting = null;
      return e;
    });
  }

  Future<bool> get isAvailable async => await _ensureEngine() != null;

  Future<String?> engineVersion() async => (await _ensureEngine())?.version();

  Future<bool> _ensureLid(TranslationEngine engine) async {
    if (_lidLoaded) return true;
    final path = await store.lidPath();
    if (path == null) return false;
    await engine.loadLanguageIdentifier(path);
    return _lidLoaded = true;
  }

  void _touch() {
    _idle?.cancel();
    _idle = Timer(idleUnload, () async {
      if (_running || _queue.isNotEmpty) return;
      await _engine?.unloadModels();
    });
  }

  Future<DetectedLanguage?> detect(
    String text, {
    bool manual = false,
    Set<String> known = const {},
  }) async {
    final cleaned = cleanForDetection(text);
    if (cleaned.letters < 4) return null;
    final engine = await _ensureEngine();
    if (engine == null || !await _ensureLid(engine)) return null;
    final guesses = await engine.detect(cleaned.text, k: 3);
    if (guesses.isEmpty) return null;
    final top = guesses.first;
    final code = modelLanguageFromIdentifier(top.code)!;
    final short = cleaned.letters < 25;
    final isKnown = known.contains(code);
    final threshold = manual
        ? 0.25
        : isKnown
        ? (short ? 0.45 : 0.5)
        : (short ? 0.75 : 0.6);
    if (top.probability < threshold) return null;
    if (!manual &&
        isKnown &&
        short &&
        guesses.length > 1 &&
        top.probability - guesses[1].probability < 0.15) {
      return null;
    }
    return DetectedLanguage(
      code,
      top.probability,
      guesses.length > 1 ? guesses[1] : null,
    );
  }

  Future<Set<String>> installedSources() async {
    final installed = {
      for (final m in await store.listInstalled()) m.direction,
    };
    return {
      for (final d in installed)
        if (d.to == 'en') d.from,
      if (installed.any((d) => d.from == 'en')) 'en',
    };
  }

  Future<List<ModelDirection>> missingFor(String from, String to) async {
    if (from == to) return const [];
    final needed = from == 'en' || to == 'en'
        ? [ModelDirection(from, to)]
        : [ModelDirection(from, 'en'), ModelDirection('en', to)];
    final missing = <ModelDirection>[];
    for (final d in needed) {
      if (await store.installed(d) == null) missing.add(d);
    }
    return missing;
  }

  String _cacheKey(String key, String target) => '$key\u0000$target';

  TranslationResult? cached(String key, String target) =>
      _cache[_cacheKey(key, target)];

  void clearCache() => _cache.clear();

  TranslationJob translate({
    required String key,
    required String content,
    required bool isHtml,
    required String target,
    String? source,
    bool manual = false,
    ModelCatalog? catalog,
  }) {
    final hit = _cache[_cacheKey(key, target)];
    if (hit != null) {
      return TranslationJob._(() {}, Future.value(hit));
    }
    final completer = Completer<TranslationResult>();
    late final _Queued job;
    job = _Queued(() async {
      final result = await _translateNow(
        content: content,
        isHtml: isHtml,
        target: target,
        source: source,
        manual: manual,
        catalog: catalog,
      );
      if (result.translated && !job.cancelled) {
        _cache[_cacheKey(key, target)] = result;
        while (_cache.length > cacheSize) {
          _cache.remove(_cache.keys.first);
        }
      }
      return result;
    }, completer);
    if (manual) {
      final rest = _queue.toList();
      _queue
        ..clear()
        ..add(job)
        ..addAll(rest);
    } else {
      _queue.add(job);
    }
    unawaited(_pump());
    return TranslationJob._(() {
      job.cancelled = true;
      if (_queue.remove(job) && !completer.isCompleted) {
        completer.completeError(const TranslationCancelled());
      }
    }, completer.future);
  }

  void cancelAll() {
    for (final job in _queue.toList()) {
      job.cancelled = true;
      if (!job.completer.isCompleted) {
        job.completer.completeError(const TranslationCancelled());
      }
    }
    _queue.clear();
  }

  Future<void> _pump() async {
    if (_running) return;
    _running = true;
    try {
      while (_queue.isNotEmpty) {
        final job = _queue.removeFirst();
        if (job.cancelled) continue;
        try {
          final result = await job.run();
          if (job.cancelled) {
            if (!job.completer.isCompleted) {
              job.completer.completeError(const TranslationCancelled());
            }
          } else {
            job.completer.complete(result);
          }
        } catch (e, s) {
          if (!job.completer.isCompleted) job.completer.completeError(e, s);
        }
      }
    } finally {
      _running = false;
      _touch();
    }
  }

  Future<TranslationResult> _translateNow({
    required String content,
    required bool isHtml,
    required String target,
    String? source,
    required bool manual,
    ModelCatalog? catalog,
  }) async {
    final engine = await _ensureEngine();
    if (engine == null) {
      throw EngineException('on-device translation is not available');
    }
    final prepared = prepareHtml(isHtml ? content : plainToHtml(content));
    if (!prepared.isTranslatable) {
      return const TranslationResult(TranslationOutcome.nothingToTranslate);
    }
    var from = source;
    if (from == null) {
      final plain = isHtml ? _stripTags(content) : content;
      final detected = await detect(
        plain,
        manual: manual,
        known: await installedSources(),
      );
      if (detected == null) {
        return const TranslationResult(TranslationOutcome.undetected);
      }
      from = detected.code;
      if (!manual && from != target) {
        final r = detected.runnerUp;
        if (r != null &&
            modelLanguageFromIdentifier(r.code) == target &&
            detected.probability < 0.8 &&
            r.probability > 0.2) {
          return TranslationResult(
            TranslationOutcome.sameLanguage,
            source: target,
            target: target,
          );
        }
      }
    }
    if (identifierLanguage(from) == identifierLanguage(target)) {
      return TranslationResult(
        TranslationOutcome.sameLanguage,
        source: from,
        target: target,
      );
    }
    final missing = await missingFor(from, target);
    if (missing.isNotEmpty) {
      final known = catalog;
      if (known != null && missing.any((d) => known.package(d) == null)) {
        return TranslationResult(
          TranslationOutcome.unsupportedLanguage,
          source: from,
          target: target,
        );
      }
      return TranslationResult(
        TranslationOutcome.modelsMissing,
        source: from,
        target: target,
        missing: missing,
      );
    }
    final chain = <EngineModel>[];
    final directions = from == 'en' || target == 'en'
        ? [ModelDirection(from, target)]
        : [ModelDirection(from, 'en'), ModelDirection('en', target)];
    for (final d in directions) {
      final installed = (await store.installed(d))!;
      chain.add(
        _engineModels['${d.key}@${installed.version}'] ??= store.engineModel(
          installed,
        ),
      );
    }
    final out = await engine.translate(chain, [
      prepared.engineHtml,
    ], html: true);
    var body = out.single;
    if (prepared.spans.isNotEmpty) {
      final spanTexts = await engine.translate(chain, [
        for (final s in prepared.spans) s.text,
      ]);
      body = refineSpans(body, prepared.spans, spanTexts);
    }
    final html = restoreHtml(body, prepared.fragments);
    return TranslationResult(
      TranslationOutcome.translated,
      html: html,
      source: from,
      target: target,
    );
  }

  Future<void> unloadModels() async => _engine?.unloadModels();

  Future<void> dispose() async {
    _idle?.cancel();
    cancelAll();
    await _engine?.dispose();
    _engine = null;
    _starting = null;
    _lidLoaded = false;
  }
}

String _stripTags(String html) =>
    html.replaceAll(RegExp(r'<[^>]*>'), ' ').replaceAll('&nbsp;', ' ');

class CleanedText {
  const CleanedText(this.text, this.letters);
  final String text;
  final int letters;
}

// The analyzer rejects \p{Extended_Pictographic}, which the VM supports.
final _noise = RegExp(
  // ignore: valid_regexps
  r'https?://\S+|www\.\S+|[@#!+][A-Za-z0-9._=/+-]+:[A-Za-z0-9.-]+|[\w.+-]+@[\w-]+(?:\.[\w-]+)+|`[^`]*`|\p{Extended_Pictographic}|&[a-z]+;',
  unicode: true,
);

CleanedText cleanForDetection(String text) {
  final t = text.replaceAll(_noise, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  return CleanedText(t, RegExp(r'\p{L}', unicode: true).allMatches(t).length);
}
