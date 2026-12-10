import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hairy_translate/hairy_translate.dart';

Map<String, Object?> rec(
  String from,
  String to,
  String type,
  String version, {
  String filter = '',
  int size = 10,
}) => {
  'fromLang': from,
  'toLang': to,
  'fileType': type,
  'version': version,
  'filter_expression': filter,
  'attachment': {
    'hash': 'a' * 64,
    'size': size,
    'filename': '$type.$from$to.bin',
    'location': 'main-workspace/x/$from$to-$type-$version.bin',
  },
};

String models(List<Map<String, Object?>> records) =>
    jsonEncode({'data': records});

List<Map<String, Object?>> full(
  String from,
  String to,
  String version, {
  bool split = false,
}) => [
  rec(from, to, 'model', version, size: 30),
  rec(from, to, 'lex', version, size: 5),
  if (split) ...[
    rec(from, to, 'srcvocab', version),
    rec(from, to, 'trgvocab', version),
  ] else
    rec(from, to, 'vocab', version, size: 1),
];

void main() {
  test('compareModelVersions ranks numerically and puts alphas first', () {
    expect(compareModelVersions('2.0', '1.0'), greaterThan(0));
    expect(compareModelVersions('1.0a1', '1.0'), lessThan(0));
    expect(compareModelVersions('2.1a1', '2.0'), greaterThan(0));
    expect(compareModelVersions('1.10', '1.9'), greaterThan(0));
  });

  test('picks the newest complete version and never mixes versions', () {
    final catalog = ModelCatalog.parse(
      models([
        ...full('fr', 'en', '1.0'),
        ...full('fr', 'en', '2.0'),
        rec('fr', 'en', 'model', '3.0'),
      ]),
    );
    final pkg = catalog.package(const ModelDirection('fr', 'en'))!;
    expect(pkg.version, '2.0');
    expect(pkg.files.map((f) => f.role), ['model', 'lex', 'vocab']);
    expect(pkg.size, 36);
    expect(pkg.files.every((f) => f.url.contains('-2.0.bin')), isTrue);
  });

  test('supports split vocabularies and skips filtered records', () {
    final catalog = ModelCatalog.parse(
      models([
        ...full('en', 'ja', '2.3', split: true),
        rec('en', 'de', 'model', '1.0', filter: 'env.channel == "nightly"'),
        rec('en', 'de', 'lex', '1.0'),
        rec('en', 'de', 'vocab', '1.0'),
      ]),
    );
    expect(
      catalog.package(const ModelDirection('en', 'ja'))!.hasSplitVocab,
      isTrue,
    );
    expect(catalog.package(const ModelDirection('en', 'de')), isNull);
  });

  test('chains through English', () {
    final catalog = ModelCatalog.parse(
      models([
        ...full('es', 'en', '2.0'),
        ...full('en', 'fr', '2.0'),
        ...full('fr', 'en', '2.0'),
      ]),
    );
    expect(catalog.chainFor('es', 'fr'), [
      const ModelDirection('es', 'en'),
      const ModelDirection('en', 'fr'),
    ]);
    expect(catalog.chainFor('fr', 'en'), [const ModelDirection('fr', 'en')]);
    expect(catalog.chainFor('fr', 'es'), isEmpty);
    expect(catalog.chainFor('fr', 'fr'), isEmpty);
    expect(catalog.targetsFor('es'), containsAll(['en', 'fr']));
  });

  test('snapshot round trip', () {
    final catalog = ModelCatalog.parse(
      models(full('de', 'en', '2.0')),
      lidJson: jsonEncode({
        'data': [
          {
            'name': 'lid.176.ftz',
            'attachment': {
              'hash': 'b' * 64,
              'size': 938013,
              'filename': 'lid.176.ftz',
              'location': 'main-workspace/lid/lid.ftz',
            },
          },
        ],
      }),
    );
    final again = ModelCatalog.fromSnapshot(catalog.toJsonString());
    expect(again.package(const ModelDirection('de', 'en'))!.size, 36);
    expect(again.lid!.size, 938013);
  });

  test('language mapping', () {
    expect(modelLanguageFromLocale('zh', scriptCode: 'Hant'), 'zh-Hant');
    expect(modelLanguageFromLocale('zh', countryCode: 'TW'), 'zh-Hant');
    expect(modelLanguageFromLocale('zh'), 'zh-Hans');
    expect(modelLanguageFromLocale('no'), 'nb');
    expect(modelLanguageFromIdentifier('iw'), 'he');
    expect(languageName('fr'), 'Français');
  });
}
