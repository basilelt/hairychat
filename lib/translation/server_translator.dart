import 'package:fluffychat/translation/translation_manager.dart';
import 'package:fluffychat/utils/transcription/transcript_sync.dart';
import 'package:fluffychat/utils/transcription/transcription_service.dart';
import 'package:flutter/foundation.dart';
import 'package:hairy_translate/hairy_translate.dart';
import 'package:matrix/matrix.dart';

/// Translates through the account's HairyChat server, over the encrypted
/// sync room.
class ServerTranslator extends ChangeNotifier implements RemoteTranslator {
  ServerTranslator(this.hub) {
    hub.addListener(notifyListeners);
  }

  final TranscriptSyncHub hub;

  static final _structure = RegExp(
    r'<(a|code|pre|ul|ol|blockquote|table)\b',
    caseSensitive: false,
  );

  TranscriptSync? _syncFor(Event event) =>
      hub.forUser(event.room.client.userID);

  @override
  ServerStatus statusFor(Event event) =>
      _syncFor(event)?.translationStatus ?? ServerStatus.none;

  @override
  Future<TranslationResult> translate(
    Event event,
    TranslationSource source,
    String target,
  ) async {
    final sync = _syncFor(event);
    if (sync == null) throw const RemoteTranslationFailure('no_response');
    final ServerTranslation result;
    try {
      result = await sync.translate(
        roomId: event.room.id,
        eventId: event.eventId,
        target: target,
      );
    } on ServerTranslationException catch (e) {
      if (e.code == 'unsupported_language') {
        return TranslationResult(
          TranslationOutcome.unsupportedLanguage,
          target: target,
        );
      }
      throw RemoteTranslationFailure(switch (e.code) {
        'not_found' => 'not_found',
        'timeout' || 'unavailable' => 'no_response',
        _ => 'failed',
      });
    }
    if (result.source != null && result.source == result.target) {
      return TranslationResult(
        TranslationOutcome.sameLanguage,
        source: result.source,
        target: target,
      );
    }
    final html = result.html;
    final text = result.text;
    final useHtml =
        source.isHtml && html != null && _structure.hasMatch(source.content);
    final shown = useHtml ? html : (text == null ? html : plainToHtml(text));
    if (shown == null || shown.trim().isEmpty) {
      return TranslationResult(
        TranslationOutcome.nothingToTranslate,
        target: target,
      );
    }
    return TranslationResult(
      TranslationOutcome.translated,
      html: shown,
      source: result.source,
      target: target,
    );
  }

  @override
  void dispose() {
    hub.removeListener(notifyListeners);
    super.dispose();
  }
}
