import 'dart:async';
import 'dart:io';

import 'package:fluffychat/translation/translation_manager.dart';
import 'package:hairy_translate/hairy_translate.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

class FakeEngine implements TranslationEngine {
  final translations = <String>[];
  Completer<void>? gate;

  @override
  Future<String> version() async => 'fake';

  @override
  Future<void> loadLanguageIdentifier(String path) async {}

  @override
  Future<List<LanguageGuess>> detect(String text, {int k = 3}) async {
    final lower = text.toLowerCase();
    if (lower.contains('bonjour') || lower.contains('merci')) {
      return const [LanguageGuess('fr', 0.97)];
    }
    if (lower.contains('hello')) return const [LanguageGuess('en', 0.97)];
    return const [LanguageGuess('de', 0.9)];
  }

  @override
  Future<List<String>> translate(
    List<EngineModel> chain,
    List<String> texts, {
    bool html = false,
  }) async {
    await gate?.future;
    translations.addAll(texts);
    return [
      for (final t in texts)
        t.replaceAll('Bonjour', 'Hello').replaceAll('merci', 'thanks'),
    ];
  }

  @override
  Future<void> unloadModels() async {}

  @override
  Future<void> dispose() async {}
}

class NoNetwork extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      throw const SocketException('offline');
}

Future<void> installModel(ModelStore store, ModelDirection d) async {
  final dir = Directory('${store.root.path}/models/${d.key}')
    ..createSync(recursive: true);
  final names = [
    'model.${d.from}${d.to}.bin',
    'lex.${d.from}${d.to}.bin',
    'vocab.${d.from}${d.to}.spm',
  ];
  for (final n in names) {
    File('${dir.path}/$n').writeAsBytesSync([1, 2, 3]);
  }
  File('${dir.path}/meta.json').writeAsStringSync(
    '{"version":"2.0","files":['
    '{"role":"model","name":"${names[0]}","size":3},'
    '{"role":"lex","name":"${names[1]}","size":3},'
    '{"role":"vocab","name":"${names[2]}","size":3}]}',
  );
}

Future<(TranslationManager, FakeEngine, Directory)> fakeManager() async {
  final tmp = Directory.systemTemp.createTempSync('hairy_translation');
  final store = ModelStore(tmp, client: NoNetwork());
  Directory('${tmp.path}/lid').createSync(recursive: true);
  File('${tmp.path}/lid/lid.176.ftz').writeAsBytesSync([1]);
  File(
    '${tmp.path}/lid/meta.json',
  ).writeAsStringSync('{"name":"lid.176.ftz","size":1}');
  await installModel(store, const ModelDirection('fr', 'en'));
  final engine = FakeEngine();
  final manager = TranslationManager(
    store: store,
    service: TranslationService(
      store: store,
      engineFactory: () async => engine,
    ),
  );
  return (manager, engine, tmp);
}

Event textEvent(
  Room room,
  String body, {
  String id = r'$e1',
  String sender = '@alice:fakeServer.notExisting',
  String? formatted,
}) => Event(
  content: {
    'msgtype': 'm.text',
    'body': body,
    if (formatted != null) ...{
      'format': 'org.matrix.custom.html',
      'formatted_body': formatted,
    },
  },
  type: 'm.room.message',
  eventId: EventId(id),
  senderId: UserId(sender),
  originServerTs: DateTime(2026, 12, 10, 12),
  room: room,
);
