import 'dart:io';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/translation/translation_manager.dart';
import 'package:fluffychat/translation/translation_prefs.dart';
import 'package:fluffychat/utils/transcription/transcription_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hairy_translate/hairy_translate.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'translation_test_utils.dart';

class _FakeRemote extends ChangeNotifier implements RemoteTranslator {
  Object? error;
  TranslationOutcome outcome = TranslationOutcome.translated;
  int calls = 0;

  ServerStatus status = ServerStatus.online;

  @override
  ServerStatus statusFor(Event event) => status;

  @override
  Future<TranslationResult> translate(
    Event event,
    TranslationSource source,
    String target,
  ) async {
    calls++;
    final e = error;
    if (e != null) throw e;
    return TranslationResult(
      outcome,
      html: outcome == TranslationOutcome.translated ? 'from server' : null,
      source: 'fr',
      target: target,
    );
  }
}

void main() {
  late Client client;
  late Room room;
  late TranslationManager manager;
  late FakeEngine engine;
  late Directory tmp;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    client = Client(
      'translation',
      database: await MatrixSdkDatabase.init(
        'test',
        database: await databaseFactoryFfi.openDatabase(':memory:'),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
    room = Room(id: RoomId('!room:fakeServer.notExisting'), client: client);
    (manager, engine, tmp) = await fakeManager();
  });
  tearDown(() async {
    tmp.deleteSync(recursive: true);
  });

  group('settings', () {
    test('target defaults to the app language and can be overridden', () async {
      expect(manager.targetFor(room.id, 'fr'), 'fr');
      expect(manager.targetFor(room.id, 'zh', script: 'Hant'), 'zh-Hant');
      await manager.setGlobalTarget('de');
      expect(manager.targetFor(room.id, 'fr'), 'de');
      await manager.setRoomPrefs(
        room.id,
        const RoomTranslationPrefs(target: 'es'),
      );
      expect(manager.targetFor(room.id, 'fr'), 'es');
      expect(manager.targetFor('!other:x', 'fr'), 'de');
      await manager.setGlobalTarget(null);
      expect(manager.targetFor('!other:x', 'fr'), 'fr');
    });

    test(
      'per-chat auto-translate is stored in local preferences only',
      () async {
        expect(manager.autoTranslate(room.id), isFalse);
        await manager.setRoomPrefs(
          room.id,
          const RoomTranslationPrefs(auto: true),
        );
        expect(manager.autoTranslate(room.id), isTrue);
        expect(manager.autoTranslate('!other:x'), isFalse);
        expect(AppSettings.translationRoomPrefs.value, contains(room.id));
        await manager.setRoomPrefs(room.id, const RoomTranslationPrefs());
        expect(AppSettings.translationRoomPrefs.value, '{}');
      },
    );

    test('wifi-only is on by default', () {
      expect(manager.prefs.wifiOnly, isTrue);
    });
  });

  group('translating events', () {
    test('uses the server when it answers', () async {
      final remote = _FakeRemote();
      manager.remote = remote;
      final event = textEvent(room, 'Bonjour tout le monde, merci', id: r'$s1');
      await manager.translate(event, target: 'en');
      expect(manager.stateOf(event).value.result!.html, 'from server');
      expect(manager.stateOf(event).value.viaServer, isTrue);
      expect(engine.translations, isEmpty);
    });

    test('a server failure is shown, not silently retried here', () async {
      final remote = _FakeRemote()
        ..error = const RemoteTranslationFailure('no_response');
      manager.remote = remote;
      final a = textEvent(room, 'Bonjour tout le monde, merci', id: r'$s2');
      await manager.translate(a, target: 'en', manual: false);
      final state = manager.stateOf(a).value;
      expect(state.phase, TranslationPhase.failed);
      expect(state.viaServer, isTrue);
      expect((state.error! as RemoteTranslationFailure).reason, 'no_response');
      expect(engine.translations, isEmpty);
      manager.reset(a);
      await manager.translate(a, target: 'en', onDevice: true);
      expect(manager.stateOf(a).value.phase, TranslationPhase.shown);
      expect(manager.stateOf(a).value.viaServer, isFalse);
      expect(engine.translations, hasLength(1));
    });

    test('translates here while the server is offline', () async {
      final remote = _FakeRemote()..status = ServerStatus.offline;
      manager.remote = remote;
      final a = textEvent(room, 'Bonjour tout le monde, merci', id: r'$s3');
      await manager.translate(a, target: 'en');
      expect(remote.calls, 0);
      expect(manager.stateOf(a).value.phase, TranslationPhase.shown);
    });

    test('languages the server lacks are translated on this device', () async {
      final remote = _FakeRemote()
        ..outcome = TranslationOutcome.unsupportedLanguage;
      manager.remote = remote;
      final event = textEvent(room, 'Bonjour tout le monde, merci', id: r'$s4');
      await manager.translate(event, target: 'en');
      expect(manager.stateOf(event).value.phase, TranslationPhase.shown);
      expect(engine.translations, hasLength(1));
      final again = textEvent(room, 'Merci beaucoup tout le monde', id: r'$s5');
      await manager.translate(again, target: 'en');
      expect(remote.calls, 2);
    });

    test('translates, then toggles between translation and original', () async {
      final event = textEvent(room, 'Bonjour tout le monde, merci beaucoup');
      final state = manager.stateOf(event);
      final seen = <TranslationPhase>[];
      state.addListener(() => seen.add(state.value.phase));
      await manager.translate(event, target: 'en');
      expect(seen, [TranslationPhase.loading, TranslationPhase.shown]);
      expect(state.value.result!.html, 'Hello tout le monde, thanks beaucoup');
      expect(state.value.result!.source, 'fr');
      manager.showOriginal(event);
      expect(state.value.phase, TranslationPhase.original);
      await manager.translate(event, target: 'en');
      expect(state.value.phase, TranslationPhase.shown);
      expect(engine.translations, hasLength(1));
    });

    test('same-language and missing-model results are not shown', () async {
      final fr = textEvent(room, 'Bonjour tout le monde, merci', id: r'$a');
      await manager.translate(fr, target: 'fr');
      expect(
        manager.stateOf(fr).value.outcome,
        TranslationOutcome.sameLanguage,
      );
      final de = textEvent(
        room,
        'Guten Tag zusammen, wie geht es euch',
        id: r'$b',
      );
      await manager.translate(de, target: 'en');
      expect(
        manager.stateOf(de).value.outcome,
        TranslationOutcome.modelsMissing,
      );
      expect(manager.stateOf(de).value.result!.missing, [
        const ModelDirection('de', 'en'),
      ]);
    });

    test('automatic requests that are skipped stay quiet', () async {
      final fr = textEvent(room, 'Bonjour tout le monde, merci', id: r'$c');
      await manager.translate(fr, target: 'fr', manual: false);
      expect(manager.stateOf(fr).value.phase, TranslationPhase.skipped);
    });

    test('rich messages are translated as html with mentions intact', () async {
      final event = textEvent(
        room,
        'Bonjour Bob merci',
        id: r'$d',
        formatted:
            'Bonjour <a href="https://matrix.to/#/@bob:example.org">Bob</a> merci',
      );
      await manager.translate(event, target: 'en');
      final html = manager.stateOf(event).value.result!.html!;
      expect(
        html,
        contains('<a href="https://matrix.to/#/@bob:example.org">Bob</a>'),
      );
      expect(html, contains('Hello'));
    });

    test('only text-like events can be translated', () {
      expect(TranslationManager.canTranslate(textEvent(room, 'x')), isTrue);
      final image = Event(
        content: {'msgtype': 'm.image', 'body': 'a.png'},
        type: 'm.room.message',
        eventId: EventId(r'$i'),
        senderId: UserId('@a:x'),
        originServerTs: DateTime(2026),
        room: room,
      );
      expect(TranslationManager.canTranslate(image), isFalse);
    });

    test('changing the target language resets shown translations', () async {
      final event = textEvent(room, 'Bonjour tout le monde, merci', id: r'$f');
      await manager.translate(event, target: 'en');
      await manager.setGlobalTarget('fr');
      expect(manager.stateOf(event).value.phase, TranslationPhase.idle);
    });
  });
}
