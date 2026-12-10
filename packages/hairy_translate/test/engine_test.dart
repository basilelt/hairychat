import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hairy_translate/hairy_translate.dart';
import 'package:path/path.dart' as p;

void main() {
  final modelsRoot = Platform.environment['HAIRY_TRANSLATE_TEST_MODELS'];
  final lidFile = Platform.environment['HAIRY_TRANSLATE_TEST_LID'];

  test(
    'engine starts and translates through the native library',
    () async {
      final engine = await startEngine();
      expect(engine, isNotNull);
      expect(await engine!.version(), contains('bergamot'));
      final dir = p.join(modelsRoot!, 'fren');
      final model = EngineModel(
        key: 'fren',
        directory: dir,
        configYaml: ModelStore.modelConfig(
          model: 'model.fren.intgemm.alphas.bin',
          vocabs: ['vocab.fren.spm', 'vocab.fren.spm'],
          lex: 'lex.50.50.fren.s2t.bin',
        ),
      );
      final out = await engine.translate([model], ['Bonjour tout le monde.']);
      expect(out.single, 'Hello everyone.');
      await engine.loadLanguageIdentifier(lidFile!);
      final guesses = await engine.detect(
        'Je ne sais pas ce que tu veux dire.',
      );
      expect(guesses.first.code, 'fr');
      await engine.dispose();
    },
    skip: modelsRoot == null || lidFile == null ? 'models not provided' : null,
  );
}
