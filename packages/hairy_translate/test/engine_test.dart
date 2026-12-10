import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hairy_translate/hairy_translate.dart';

void main() {
  final storeRoot = Platform.environment['HAIRY_TRANSLATE_TEST_STORE'];

  group('native engine', () {
    late TranslationEngine engine;
    late ModelStore store;

    setUpAll(() async {
      store = ModelStore(Directory(storeRoot!));
      engine = (await startEngine())!;
    });
    tearDownAll(() => engine.dispose());

    Future<EngineModel> model(String from, String to) async =>
        store.engineModel((await store.installed(ModelDirection(from, to)))!);

    test('loads, reports its version and identifies languages', () async {
      expect(await engine.version(), contains('bergamot'));
      await engine.loadLanguageIdentifier((await store.lidPath())!);
      final fr = await engine.detect('Je ne sais pas ce que tu veux dire.');
      expect(fr.first.code, 'fr');
      expect(fr.first.probability, greaterThan(0.8));
      final es = await engine.detect('No sé lo que quieres decir con eso.');
      expect(es.first.code, 'es');
    });

    test('translates plain text', () async {
      final out = await engine.translate(
        [await model('fr', 'en')],
        ['Bonjour tout le monde.'],
      );
      expect(out.single, 'Hello everyone.');
    });

    test('translates html and keeps protected nodes through a pivot', () async {
      final prepared = prepareHtml(
        'Salut <a href="https://matrix.to/#/@bob:example.org">Bob</a>, '
        'lance <code>flutter run</code> demain matin, '
        '<strong>merci beaucoup</strong> !',
      );
      final chain = [await model('fr', 'en'), await model('en', 'es')];
      final out = await engine.translate(chain, [
        prepared.engineHtml,
      ], html: true);
      final spans = await engine.translate(chain, [
        for (final s in prepared.spans) s.text,
      ]);
      final html = restoreHtml(
        refineSpans(out.single, prepared.spans, spans),
        prepared.fragments,
      );
      expect(
        html,
        contains('<a href="https://matrix.to/#/@bob:example.org">Bob</a>'),
      );
      expect(html, contains('<code>flutter run</code>'));
      expect(html, matches(RegExp(r'<strong>[^<]*gracias[^<]*</strong>')));
      expect(html, isNot(contains('data-hs')));
      expect(html.toLowerCase(), contains('mañana'));
    });

    test('reports a corrupted model instead of crashing', () async {
      final bad = Directory.systemTemp.createTempSync('bad_model');
      File('${bad.path}/model.bin').writeAsBytesSync([1, 2, 3]);
      File('${bad.path}/vocab.spm').writeAsBytesSync([1, 2, 3]);
      File('${bad.path}/lex.bin').writeAsBytesSync([1, 2, 3]);
      await expectLater(
        engine.translate(
          [
            EngineModel(
              key: 'bad',
              directory: bad.path,
              configYaml: ModelStore.modelConfig(
                model: 'model.bin',
                vocabs: ['vocab.spm', 'vocab.spm'],
                lex: 'lex.bin',
              ),
            ),
          ],
          ['x'],
        ),
        throwsA(isA<EngineException>()),
      );
      bad.deleteSync(recursive: true);
      expect(await engine.translate([await model('fr', 'en')], ['Merci.']), [
        'Thank you.',
      ]);
    });
  }, skip: storeRoot == null ? 'HAIRY_TRANSLATE_TEST_STORE not set' : null);
}
