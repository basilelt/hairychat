import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/translation/translation_manager.dart';
import 'package:hairy_translate/hairy_translate.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

class TranslatableContent extends StatefulWidget {
  const TranslatableContent({
    super.key,
    required this.event,
    required this.original,
    required this.textColor,
    required this.fontSize,
    required this.builder,
    this.manager,
  });

  final Event event;
  final String original;
  final Color textColor;
  final double fontSize;
  final Widget Function(String html) builder;
  final TranslationManager? manager;

  @override
  State<TranslatableContent> createState() => _TranslatableContentState();
}

class _TranslatableContentState extends State<TranslatableContent> {
  TranslationManager get _manager =>
      widget.manager ?? TranslationManager.instance;

  void _maybeAuto(EventTranslation state) {
    final event = widget.event;
    if (state.phase != TranslationPhase.idle) return;
    if (!TranslationManager.canTranslate(event)) return;
    if (event.senderId == event.room.client.userID) return;
    if (!_manager.autoTranslate(event.room.id)) return;
    final locale = Localizations.localeOf(context);
    final target = _manager.targetFor(
      event.room.id,
      locale.languageCode,
      script: locale.scriptCode,
      country: locale.countryCode,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _manager.translate(event, target: target, manual: false);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!TranslationManager.platformSupported ||
        !TranslationManager.canTranslate(widget.event)) {
      return widget.builder(widget.original);
    }
    final notifier = _manager.stateOf(widget.event);
    return ListenableBuilder(
      listenable: Listenable.merge([_manager, notifier]),
      builder: (context, _) {
        final state = notifier.value;
        _maybeAuto(state);
        final result = state.result;
        final emote = widget.event.messageType == MessageTypes.Emote;
        final showing =
            state.phase == TranslationPhase.shown && result?.html != null;
        final html = showing
            ? (emote ? '* ${result!.html}' : result!.html!)
            : widget.original;
        final label = _label(context, state);
        if (label == null) return widget.builder(html);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            widget.builder(html),
            Padding(
              padding: const EdgeInsets.only(left: 16, right: 16, bottom: 6),
              child: label,
            ),
          ],
        );
      },
    );
  }

  Widget? _label(BuildContext context, EventTranslation state) {
    final l10n = L10n.of(context);
    final style = TextStyle(
      color: widget.textColor.withAlpha(170),
      fontSize: widget.fontSize * 0.78,
    );
    switch (state.phase) {
      case TranslationPhase.loading:
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 10,
              height: 10,
              child: CircularProgressIndicator(
                strokeWidth: 1.5,
                color: widget.textColor.withAlpha(170),
              ),
            ),
            const SizedBox(width: 6),
            Text(l10n.translating, style: style),
          ],
        );
      case TranslationPhase.shown:
        final r = state.result!;
        return Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              l10n.translatedOnDevice(
                languageName(r.source ?? ''),
                languageName(r.target ?? ''),
              ),
              style: style,
            ),
            const SizedBox(width: 8),
            _LabelLink(
              l10n.showOriginalMessage,
              style: style,
              onTap: () => _manager.showOriginal(widget.event),
            ),
          ],
        );
      case TranslationPhase.original:
        return _LabelLink(
          l10n.showTranslation,
          style: style,
          onTap: _translateAgain,
        );
      case TranslationPhase.idle:
      case TranslationPhase.skipped:
      case TranslationPhase.failed:
        return null;
    }
  }

  void _translateAgain() {
    final locale = Localizations.localeOf(context);
    _manager.translate(
      widget.event,
      target: _manager.targetFor(
        widget.event.room.id,
        locale.languageCode,
        script: locale.scriptCode,
        country: locale.countryCode,
      ),
    );
  }
}

class _LabelLink extends StatelessWidget {
  const _LabelLink(this.text, {required this.style, required this.onTap});

  final String text;
  final TextStyle style;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Text(
      text,
      style: style.copyWith(decoration: TextDecoration.underline),
    ),
  );
}
