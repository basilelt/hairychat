// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/trust_user_key_dialog.dart';
import 'package:fluffychat/utils/klipy/klipy_client.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_text_input_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:url_launcher/url_launcher_string.dart';

Future<bool> showKlipyKeyDialog(BuildContext context) async {
  final l10n = L10n.of(context);
  final current = await KlipySettings.apiKey();
  if (!context.mounted) return false;
  final input = await showTextInputDialog(
    context: context,
    title: l10n.hairyGifKeyTitle,
    message: l10n.hairyGifNeedsKey,
    initialText: current,
    okLabel: l10n.ok,
    cancelLabel: l10n.cancel,
    autocorrect: false,
  );
  if (input == null) return false;
  await KlipySettings.setApiKey(input);
  return true;
}

Future<void> sendKlipyGif(
  Room room,
  KlipyClient klipy,
  KlipyGif gif,
  String query, {
  Event? inReplyTo,
  EventId? threadRootEventId,
  EventId? threadLastEventId,
}) async {
  final bytes = await klipy.download(gif.send);
  final filename = '${gif.slug}.${gif.send.format}';
  final uri = await room.client.uploadContent(
    bytes,
    filename: filename,
    contentType: gif.send.mimeType,
  );
  await room.sendEvent(
    {
      'msgtype': MessageTypes.Image,
      'body': AppSettings.sendGifTitle.value ? gif.title : filename,
      'filename': filename,
      'url': uri.toString(),
      'info': {
        'mimetype': gif.send.mimeType,
        'size': bytes.length,
        'w': ?gif.send.width,
        'h': ?gif.send.height,
      },
    },
    inReplyTo: inReplyTo,
    threadRootEventId: threadRootEventId,
    threadLastEventId: threadLastEventId,
  );
  unawaited(klipy.reportShare(gif.slug, query));
}

class GifPicker extends StatefulWidget {
  final Room room;
  final EventId? threadRootEventId;
  final EventId? threadLastEventId;
  final Event? inReplyTo;
  final VoidCallback? onSent;

  const GifPicker({
    required this.room,
    this.inReplyTo,
    this.threadRootEventId,
    this.threadLastEventId,
    this.onSent,
    super.key,
  });

  @override
  State<GifPicker> createState() => _GifPickerState();
}

class _GifPickerState extends State<GifPicker> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  Timer? _debounce;
  KlipyClient? _client;
  bool _keyChecked = false;
  final List<KlipyGif> _items = [];
  int _page = 0;
  bool _hasNext = true;
  bool _loading = false;
  String _query = '';
  Object? _error;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    unawaited(_init());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    final key = await KlipySettings.apiKey();
    final customer = await KlipySettings.customerId();
    if (!mounted) return;
    setState(() {
      _client = key == null ? null : KlipyClient(key, customer);
      _keyChecked = true;
    });
    if (_client != null) await _reload();
  }

  void _onScroll() {
    if (_scroll.hasClients &&
        _scroll.position.extentAfter < 400 &&
        !_loading &&
        _hasNext) {
      unawaited(_loadMore());
    }
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (value.trim() != _query) {
        _query = value.trim();
        unawaited(_reload());
      }
    });
  }

  Future<void> _reload() async {
    _generation++;
    _items.clear();
    _page = 0;
    _hasNext = true;
    _error = null;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    await _loadMore();
  }

  Future<void> _loadMore() async {
    final client = _client;
    if (client == null || _loading) return;
    final generation = _generation;
    setState(() => _loading = true);
    try {
      final next = _page + 1;
      final result = _query.isEmpty
          ? await client.trending(page: next)
          : await client.search(_query, page: next);
      if (!mounted || generation != _generation) return;
      setState(() {
        _page = next;
        _items.addAll(result.items);
        _hasNext = result.hasNext && result.items.isNotEmpty;
      });
    } catch (e) {
      if (mounted && generation == _generation) {
        setState(() {
          _error = e;
          _hasNext = false;
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _send(KlipyGif gif) async {
    final client = _client;
    if (client == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final l10n = L10n.of(context);
    final proceed = await showTrustUserInRoomDialog(context, widget.room);
    if (!proceed) return;
    try {
      await sendKlipyGif(
        widget.room,
        client,
        gif,
        _query,
        inReplyTo: widget.inReplyTo,
        threadRootEventId: widget.threadRootEventId,
        threadLastEventId: widget.threadLastEventId,
      );
      widget.onSent?.call();
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.hairyGifSendFailed(e.toString()))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    if (!_keyChecked) return const SizedBox.shrink();
    if (_client == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l10n.hairyGifNeedsKey, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(
                key: const ValueKey('gif_set_key'),
                onPressed: () async {
                  if (await showKlipyKeyDialog(context)) await _init();
                },
                child: Text(l10n.hairyGifSetKey),
              ),
              TextButton(
                onPressed: () => launchUrlString(
                  klipyPartnerUrl,
                  mode: LaunchMode.externalApplication,
                ),
                child: Text(l10n.hairyGifOpenPartner),
              ),
            ],
          ),
        ),
      );
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: TextField(
            key: const ValueKey('gif_search'),
            controller: _search,
            onChanged: _onChanged,
            decoration: InputDecoration(
              hintText: l10n.hairyGifSearchHint,
              prefixIcon: const Icon(Icons.search),
              filled: true,
              fillColor: theme.colorScheme.surfaceContainerHigh,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(24),
                borderSide: BorderSide.none,
              ),
              contentPadding: EdgeInsets.zero,
              isDense: true,
            ),
          ),
        ),
        Expanded(
          child: _items.isEmpty && !_loading
              ? Center(
                  child: Text(
                    _error != null
                        ? l10n.hairyGifSendFailed(_error.toString())
                        : l10n.hairyGifNoResults,
                  ),
                )
              : GridView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.all(8),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 160,
                    mainAxisSpacing: 6,
                    crossAxisSpacing: 6,
                  ),
                  itemCount: _items.length,
                  itemBuilder: (context, i) {
                    final gif = _items[i];
                    return ClipRRect(
                      key: ValueKey('gif_${gif.slug}'),
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        onTap: () => _send(gif),
                        child: ColoredBox(
                          color: theme.colorScheme.surfaceContainerHighest,
                          child: Image.network(
                            gif.preview.url.toString(),
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                            semanticLabel: gif.title,
                            errorBuilder: (_, _, _) =>
                                const Center(child: Icon(Icons.gif_outlined)),
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
