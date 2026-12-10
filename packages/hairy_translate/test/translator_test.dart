import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hairy_translate/hairy_translate.dart';
import 'package:http/http.dart' as http;

class FakeEngine implements TranslationEngine {
  final translations = <List<String>>[];
  final detections = <String>[];
  List<LanguageGuess> Function(String text) guess = (_) => const [
    LanguageGuess('fr', 0.95),
    LanguageGuess('en', 0.02),
  ];
  Completer<void>? gate;
  var unloaded = 0;
  var disposed = false;

  @override
  Future<String> version() async => 'fake';

  @override
  Future<void> loadLanguageIdentifier(String path) async {}

  @override
  Future<List<LanguageGuess>> detect(String text, {int k = 3}) async {
    detections.add(text);
    return guess(text);
  }

  @override
  Future<List<String>> translate(
    List<EngineModel> chain,
    List<String> texts, {
    bool html = false,
  }) async {
    await gate?.future;
    translations.add([for (final m in chain) m.key]);
    return [
      for (final t in texts)
        t.replaceAll('Bonjour', 'Hello').replaceAll('Hola', 'Hello'),
    ];
  }

  @override
  Future<void> unloadModels() async => unloaded++;

  @override
  Future<void> dispose() async => disposed = true;
}

class _Cdn extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      http.StreamedResponse(Stream.value(Uint8List(0)), 200);
}

Future<void> install(ModelStore store, ModelDirection d) async {
  final dir = Directory('${store.root.path}/models/${d.key}')
    ..createSync(recursive: true);
  for (final n in [
    'model.${d.from}${d.to}.bin',
    'lex.${d.from}${d.to}.bin',
    'vocab.${d.from}${d.to}.spm',
  ]) {
    File('${dir.path}/$n').writeAsBytesSync([1, 2, 3]);
  }
  File('${dir.path}/meta.json').writeAsStringSync(
    '{"version":"2.0","files":['
    '{"role":"model","name":"model.${d.from}${d.to}.bin","size":3},'
    '{"role":"lex","name":"lex.${d.from}${d.to}.bin","size":3},'
    '{"role":"vocab","name":"vocab.${d.from}${d.to}.spm","size":3}]}',
  );
}

void main() {
  late Directory tmp;
  late ModelStore store;
  late FakeEngine engine;
  late TranslationService service;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('hairy_svc');
    store = ModelStore(tmp, client: _Cdn());
    engine = FakeEngine();
    service = TranslationService(
      store: store,
      engineFactory: () async => engine,
      idleUnload: const Duration(milliseconds: 50),
    );
    Directory('${tmp.path}/lid').createSync(recursive: true);
    File('${tmp.path}/lid/lid.176.ftz').writeAsBytesSync([1]);
    File(
      '${tmp.path}/lid/meta.json',
    ).writeAsStringSync('{"name":"lid.176.ftz","size":1}');
    await install(store, const ModelDirection('fr', 'en'));
    await install(store, const ModelDirection('es', 'en'));
    await install(store, const ModelDirection('en', 'de'));
  });
  tearDown(() async {
    await service.dispose();
    tmp.deleteSync(recursive: true);
  });

  Future<TranslationResult> run(
    String content, {
    String target = 'en',
    String key = 'k1',
    bool isHtml = false,
    bool manual = false,
    String? source,
  }) => service
      .translate(
        key: key,
        content: content,
        isHtml: isHtml,
        target: target,
        manual: manual,
        source: source,
      )
      .result;

  test('detects the language and translates through one model', () async {
    final r = await run('Bonjour tout le monde, comment allez-vous ?');
    expect(r.translated, isTrue);
    expect(r.source, 'fr');
    expect(r.html, contains('Hello'));
    expect(engine.translations.single, ['fr-en@2.0']);
  });

  test('pivots through English when neither side is English', () async {
    final r = await run('Bonjour à tous mes amis', target: 'de');
    expect(r.translated, isTrue);
    expect(engine.translations.single, ['fr-en@2.0', 'en-de@2.0']);
  });

  test('skips messages already in the target language', () async {
    final r = await run('Bonjour tout le monde', target: 'fr');
    expect(r.outcome, TranslationOutcome.sameLanguage);
    expect(engine.translations, isEmpty);
  });

  test(
    'skips mixed text where the target language is a close runner-up',
    () async {
      engine.guess = (_) => const [
        LanguageGuess('es', 0.7),
        LanguageGuess('fr', 0.25),
      ];
      final r = await run(
        'Voilà el plan para mañana por la tarde',
        target: 'fr',
      );
      expect(r.outcome, TranslationOutcome.sameLanguage);
    },
  );

  test('does not guess on short or low-confidence text', () async {
    expect((await run('ok')).outcome, TranslationOutcome.undetected);
    engine.guess = (_) => const [LanguageGuess('fr', 0.3)];
    expect(
      (await run('merci beaucoup de ton aide', key: 'k2')).outcome,
      TranslationOutcome.undetected,
    );
    expect(
      (await run(
        'merci beaucoup de ton aide',
        key: 'k3',
        manual: true,
      )).outcome,
      TranslationOutcome.translated,
    );
  });

  test('ignores urls, emoji and ids when detecting', () async {
    await run('😂 https://example.com @bob:example.org Bonjour tous');
    expect(engine.detections.single, 'Bonjour tous');
  });

  test('reports missing models without translating', () async {
    final r = await run('Bonjour à tous', target: 'it');
    expect(r.outcome, TranslationOutcome.modelsMissing);
    expect(r.missing, [const ModelDirection('en', 'it')]);
    expect(engine.translations, isEmpty);
  });

  test('nothing to translate for emoji only', () async {
    final r = await run('😂😂 12:30');
    expect(r.outcome, TranslationOutcome.nothingToTranslate);
  });

  test('caches per key and target', () async {
    await run('Bonjour tout le monde', key: 'e1');
    await run('Bonjour tout le monde', key: 'e1');
    expect(engine.translations, hasLength(1));
    await run('Bonjour tout le monde', key: 'e1', target: 'de');
    expect(engine.translations, hasLength(2));
    await run('Bonjour tout le monde', key: 'e2');
    expect(engine.translations, hasLength(3));
    service.clearCache();
    await run('Bonjour tout le monde', key: 'e1');
    expect(engine.translations, hasLength(4));
  });

  test('cache evicts the oldest entries', () async {
    final small = TranslationService(
      store: store,
      engineFactory: () async => engine,
      cacheSize: 2,
    );
    for (final k in ['a', 'b', 'c']) {
      await small
          .translate(
            key: k,
            content: 'Bonjour tout le monde',
            isHtml: false,
            target: 'en',
          )
          .result;
    }
    expect(small.cached('a', 'en'), isNull);
    expect(small.cached('c', 'en'), isNotNull);
    await small.dispose();
  });

  test('queues jobs in order and cancels queued ones', () async {
    engine.gate = Completer<void>();
    final first = service.translate(
      key: 'q1',
      content: 'Bonjour premier message',
      isHtml: false,
      target: 'en',
    );
    final second = service.translate(
      key: 'q2',
      content: 'Bonjour deuxième message',
      isHtml: false,
      target: 'en',
    );
    final third = service.translate(
      key: 'q3',
      content: 'Bonjour troisième message',
      isHtml: false,
      target: 'en',
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    second.cancel();
    final secondOutcome = second.result.then<Object>(
      (_) => 'ok',
      onError: (e) => e,
    );
    engine.gate!.complete();
    expect((await first.result).translated, isTrue);
    expect((await third.result).translated, isTrue);
    expect(await secondOutcome, isA<TranslationCancelled>());
    expect(engine.translations, hasLength(2));
  });

  test('cancelling a running job discards its result', () async {
    engine.gate = Completer<void>();
    final job = service.translate(
      key: 'r1',
      content: 'Bonjour premier message',
      isHtml: false,
      target: 'en',
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    job.cancel();
    final outcome = job.result.then<Object>((_) => 'ok', onError: (e) => e);
    engine.gate!.complete();
    expect(await outcome, isA<TranslationCancelled>());
    expect(service.cached('r1', 'en'), isNull);
  });

  test('manual requests jump the queue', () async {
    engine.gate = Completer<void>();
    final order = <String>[];
    Future<void> add(String key, {bool manual = false}) => service
        .translate(
          key: key,
          content: 'Bonjour $key message',
          isHtml: false,
          target: 'en',
          manual: manual,
        )
        .result
        .then((_) => order.add(key));
    final a = add('a');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final b = add('b');
    final c = add('c', manual: true);
    engine.gate!.complete();
    await Future.wait([a, b, c]);
    expect(order, ['a', 'c', 'b']);
  });

  test('unloads models after the idle delay', () async {
    await run('Bonjour tout le monde');
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(engine.unloaded, greaterThan(0));
  });

  test('html input keeps markup and protected nodes', () async {
    final r = await run(
      'Bonjour <a href="https://matrix.to/#/@bob:example.org">Bob</a> voir <code>x</code>',
      isHtml: true,
    );
    expect(
      r.html,
      contains('<a href="https://matrix.to/#/@bob:example.org">Bob</a>'),
    );
    expect(r.html, contains('<code>x</code>'));
    expect(r.html, contains('Hello'));
  });

  test('is unavailable without an engine', () async {
    final none = TranslationService(
      store: store,
      engineFactory: () async => null,
    );
    expect(await none.isAvailable, isFalse);
    await expectLater(
      none
          .translate(key: 'x', content: 'Bonjour', isHtml: false, target: 'en')
          .result,
      throwsA(isA<EngineException>()),
    );
  });
}
