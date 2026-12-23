// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:async/async.dart' show Result;
import 'package:crop_image/crop_image.dart';
import 'package:cross_file/cross_file.dart';
import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/reply_content.dart';
import 'package:fluffychat/pages/chat/image_edit_geometry.dart';
import 'package:fluffychat/pages/chat/trust_user_key_dialog.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_file_extension.dart';
import 'package:fluffychat/utils/media_fit/fit_math.dart';
import 'package:fluffychat/utils/media_fit/fit_progress_snack_bar.dart';
import 'package:fluffychat/utils/media_fit/media_fit.dart';
import 'package:fluffychat/utils/media_fit/video_fitter.dart';
import 'package:fluffychat/utils/other_party_can_receive.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/show_scaffold_dialog.dart';
import 'package:fluffychat/utils/size_string.dart';
import 'package:fluffychat/utils/start_push_foreground_service.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' hide Result;
import 'package:mime/mime.dart';

import '../../utils/resize_video.dart';

class SendFileDialog extends StatefulWidget {
  final Room room;
  final List<XFile> files;
  final BuildContext outerContext;
  final EventId? threadLastEventId, threadRootEventId;
  final Event? inReplyTo;

  const SendFileDialog({
    required this.room,
    required this.files,
    required this.outerContext,
    required this.threadLastEventId,
    required this.threadRootEventId,
    this.inReplyTo,
    super.key,
  });

  @override
  SendFileDialogState createState() => SendFileDialogState();
}

class SendFileDialogState extends State<SendFileDialog> {
  bool compress = !AppSettings.sendMediaInHd.value;
  bool spoiler = false;

  /// Images smaller than 20kb don't need compression.
  static const int minSizeToCompress = 20 * 1000;

  final TextEditingController _captionController = TextEditingController();
  final PageController _pageController = PageController();
  int _index = 0;

  /// Mutable working copy of [SendFileDialog.files]. Editing an image replaces
  /// its entry with a new [XFile] whose bytes, mimetype and filename extension
  /// all reflect the edit result (always PNG). Keeping bytes + mimetype in one
  /// object avoids drift between the preview, the upload and the extension.
  late final List<XFile> _files = List<XFile>.of(widget.files);
  late final List<String> _captions = List<String>.filled(
    _files.length,
    '',
    growable: true,
  );
  late final List<Future<Uint8List?>> _previews = _files
      .map(_loadPreview)
      .toList();

  late bool _fit = AppSettings.fitDiscordLimit.value;
  final int _fitTargetBytes = configuredFitTargetBytes;
  late Future<List<FitInfo>> _fitInfos = _describeFiles();

  Future<List<FitInfo>> _describeFiles() =>
      Future.wait(_files.map((file) => describeFit(file, _fitTargetBytes)));

  String get _fitTargetLabel => '${formatMb(_fitTargetBytes / 1000000)} MB';

  static String? _typeOf(XFile file) =>
      (file.mimeType ?? lookupMimeType(file.name))?.split('/').first;

  static Future<Uint8List?> _loadPreview(XFile file) async {
    switch (_typeOf(file)) {
      case 'image':
        return file.readAsBytes();
      case 'video':
        return (await file.getVideoThumbnail())?.bytes;
      default:
        return null;
    }
  }

  Future<void> _editImage(int index) async {
    final bytes = await _files[index].readAsBytes();
    if (!mounted) return;
    final result = await showScaffoldDialog<Uint8List?>(
      context: context,
      builder: (_) => _ImageEditPage(bytes: bytes),
    );
    if (!mounted || result == null) return;
    final original = _files[index];
    final dot = original.name.lastIndexOf('.');
    final baseName = dot > 0 ? original.name.substring(0, dot) : original.name;
    setState(() {
      _files[index] = XFile.fromData(
        result,
        mimeType: 'image/png',
        name: '$baseName.png',
        length: result.length,
      );
      _previews[index] = Future.value(result);
      _fitInfos = _describeFiles();
    });
  }

  void _selectPage(int index) {
    setState(() {
      _index = index;
      _captionController.text = _captions[index];
    });
  }

  void _removeFile(int index) {
    if (_files.length == 1) {
      Navigator.of(context, rootNavigator: false).pop();
      return;
    }
    setState(() {
      _files.removeAt(index);
      _captions.removeAt(index);
      _previews.removeAt(index);
      _fitInfos = _describeFiles();
      _index = _index.clamp(0, _files.length - 1);
      _captionController.text = _captions[_index];
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_pageController.hasClients) _pageController.jumpToPage(_index);
    });
  }

  Future<FitPrepared> _fitFile(
    XFile xfile,
    FitInfo info,
    ScaffoldMessengerState scaffoldMessenger,
    L10n l10n,
  ) async {
    final token = FitCancelToken();
    final progress = ValueNotifier<double?>(null);
    showFitProgressSnackBar(
      scaffoldMessenger,
      title: l10n.fitCompressingTo(_fitTargetLabel),
      progress: progress,
      cancelLabel: l10n.cancel,
      onCancel: token.cancel,
    );
    final FitPrepared prepared;
    try {
      prepared = await prepareFitted(
        xfile: xfile,
        info: info,
        targetBytes: _fitTargetBytes,
        onProgress: (f) => progress.value = f,
        cancel: token,
      );
    } finally {
      progress.dispose();
      scaffoldMessenger.clearSnackBars();
    }
    if (!ForegroundServices.platformSupported) {
      scaffoldMessenger.showLoadingSnackBar(
        l10n.sendingFilesDoNotExit(_files.length),
      );
    }
    if (prepared.stillTooBig) {
      scaffoldMessenger.showSnackBar(
        SnackBar(
          content: Text(
            prepared.fitted
                ? l10n.fitStillTooBig(xfile.name, _fitTargetLabel)
                : l10n.fitCouldNotFit(xfile.name, _fitTargetLabel),
          ),
        ),
      );
    }
    return prepared;
  }

  Future<void> _send() async {
    final l10n = L10n.of(context);
    final outer = widget.outerContext.mounted ? widget.outerContext : context;
    final scaffoldMessenger = ScaffoldMessenger.of(outer);

    final proceed = await showTrustUserInRoomDialog(outer, widget.room);
    if (!context.mounted || !proceed) return;

    if (ForegroundServices.platformSupported) {
      await ForegroundServices.startService('send_files');
    } else {
      scaffoldMessenger.showLoadingSnackBar(
        l10n.sendingFilesDoNotExit(_files.length),
      );
    }
    try {
      if (!widget.room.otherPartyCanReceiveMessages) {
        throw OtherPartyCanNotReceiveMessages();
      }
      if (!mounted) return;
      final fitInfos = _fit ? await _fitInfos : null;
      if (fitInfos != null) {
        final tooLong = fitInfos.any(
          (i) => i.needsFit && i.supported && i.tooLong,
        );
        if (tooLong) {
          if (!mounted) return;
          final answer = await showOkCancelAlertDialog(
            context: context,
            title: l10n.fitVideoTooLongTitle,
            message: l10n.fitVideoTooLongBody(_fitTargetLabel),
            okLabel: l10n.send,
            cancelLabel: l10n.cancel,
            useRootNavigator: false,
          );
          if (answer != OkCancelResult.ok) return;
        }
      }
      if (!mounted) return;
      Navigator.of(context, rootNavigator: false).pop(true);
      final clientConfig = await Result.capture(widget.room.client.getConfig());
      final maxUploadSize =
          clientConfig.asValue?.value.mUploadSize ?? 100 * 1000 * 1000;

      for (var i = 0; i < _files.length; i++) {
        final xfile = _files[i];
        final MatrixFile file;
        MatrixImageFile? thumbnail;
        final mimeType = xfile.mimeType ?? lookupMimeType(xfile.path);
        var shrinkMaxDimension = compress ? 1600 : null;
        final fitInfo = fitInfos?[i];
        final prepared =
            fitInfo != null && fitInfo.needsFit && fitInfo.supported
            ? await _fitFile(xfile, fitInfo, scaffoldMessenger, l10n)
            : null;

        // Generate video thumbnail
        if (prepared == null &&
            PlatformInfos.isMobile &&
            mimeType != null &&
            mimeType.startsWith('video')) {
          thumbnail = await xfile.getVideoThumbnail();
        }

        if (prepared != null) {
          file = prepared.file;
          thumbnail = prepared.thumbnail;
          if (prepared.fitted) shrinkMaxDimension = null;
        } else if (PlatformInfos.isMobile &&
            mimeType != null &&
            mimeType.startsWith('video')) {
          // If file is a video, shrink it!
          final lengthResult = await Result.capture(xfile.length());
          final length = lengthResult.asValue?.value;
          scaffoldMessenger.clearSnackBars();
          scaffoldMessenger.showLoadingSnackBar(l10n.compressingVideo);
          file = await xfile.getVideoInfo(
            compress: length != null && length > minSizeToCompress && compress,
          );
          scaffoldMessenger.clearSnackBars();
          if (!ForegroundServices.platformSupported) {
            scaffoldMessenger.showLoadingSnackBar(
              l10n.sendingFilesDoNotExit(_files.length),
            );
          }
        } else {
          // Else we just create a MatrixFile
          file = MatrixFile(
            bytes: await _files[i].readAsBytes(),
            name: xfile.name,
            mimeType: mimeType,
          ).detectFileType;
        }

        if (file.bytes.length > maxUploadSize) {
          throw FileTooBigMatrixException(file.bytes.length, maxUploadSize);
        }

        final label = _captions[i].trim();
        final extraContent = <String, dynamic>{};
        if (label.isNotEmpty) extraContent['body'] = label;
        if (spoiler) {
          extraContent['page.codeberg.everypizza.msc4193.spoiler'] = {};
        }
        final inReplyTo = i == 0 ? widget.inReplyTo : null;

        try {
          await widget.room.sendFileEvent(
            file,
            thumbnail: thumbnail,
            shrinkImageMaxDimension: shrinkMaxDimension,
            extraContent: extraContent.isEmpty ? null : extraContent,
            inReplyTo: inReplyTo,
            threadRootEventId: widget.threadRootEventId,
            threadLastEventId: widget.threadLastEventId,
          );
        } on MatrixException catch (e) {
          final retryAfterMs = e.retryAfterMs;
          if (e.error != MatrixError.M_LIMIT_EXCEEDED || retryAfterMs == null) {
            rethrow;
          }
          final retryAfterDuration = Duration(
            milliseconds: retryAfterMs + 1000,
          );

          await Future.delayed(retryAfterDuration);

          await widget.room.sendFileEvent(
            file,
            thumbnail: thumbnail,
            shrinkImageMaxDimension: shrinkMaxDimension,
            extraContent: extraContent.isEmpty ? null : extraContent,
            inReplyTo: inReplyTo,
            threadRootEventId: widget.threadRootEventId,
            threadLastEventId: widget.threadLastEventId,
          );
        }
      }
    } on FitCancelled {
      return;
    } finally {
      if (ForegroundServices.platformSupported) {
        await ForegroundServices.stopService('send_files');
      } else {
        scaffoldMessenger.clearSnackBars();
      }
    }
  }

  @override
  void dispose() {
    _captionController.dispose();
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appTheme = Theme.of(context);
    final theme = FluffyThemes.buildTheme(
      context,
      Brightness.dark,
      appTheme.colorScheme.primary,
    );
    final l10n = L10n.of(context);

    final types = _files.map(_typeOf).toSet();
    final uniqueFileType = types.singleOrNull;
    final hasMedia = types.contains('image') || types.contains('video');
    final compressionSupported =
        uniqueFileType != 'video' || PlatformInfos.isMobile;
    final inReplyTo = widget.inReplyTo;

    return Theme(
      data: theme,
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          leading: CloseButton(
            onPressed: () => Navigator.of(context, rootNavigator: false).pop(),
          ),
          title: _files.length > 1
              ? Text('${_index + 1} / ${_files.length}')
              : null,
          actions: [
            if (_typeOf(_files[_index]) == 'image')
              IconButton(
                tooltip: l10n.editImage,
                icon: const Icon(Icons.edit_outlined),
                onPressed: () => _editImage(_index),
              ),
            if (hasMedia) ...[
              IconButton(
                tooltip: l10n.sendInOriginalQuality,
                isSelected: compressionSupported && !compress,
                icon: const Icon(Icons.hd_outlined),
                selectedIcon: const Icon(Icons.hd),
                onPressed: compressionSupported
                    ? () => setState(() => compress = !compress)
                    : null,
              ),
              IconButton(
                tooltip: l10n.spoiler,
                isSelected: spoiler,
                icon: const Icon(Icons.visibility_outlined),
                selectedIcon: const Icon(Icons.visibility_off),
                onPressed: () => setState(() => spoiler = !spoiler),
              ),
            ],
            if (_files.length > 1)
              IconButton(
                tooltip: l10n.remove,
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _removeFile(_index),
              ),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: PageView.builder(
                controller: _pageController,
                itemCount: _files.length,
                onPageChanged: _selectPage,
                itemBuilder: (context, i) => _FilePreview(
                  file: _files[i],
                  preview: _previews[i],
                  blur: spoiler,
                ),
              ),
            ),
            if (_files.length > 1)
              SizedBox(
                height: 72,
                child: Center(
                  child: ListView.builder(
                    shrinkWrap: true,
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),
                    itemCount: _files.length,
                    itemBuilder: (context, i) => Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: GestureDetector(
                        onTap: () => _pageController.animateToPage(
                          i,
                          duration: FluffyThemes.animationDuration,
                          curve: FluffyThemes.animationCurve,
                        ),
                        child: AnimatedContainer(
                          duration: FluffyThemes.animationDuration,
                          width: 56,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: i == _index
                                  ? theme.colorScheme.primary
                                  : Colors.transparent,
                              width: 2,
                            ),
                          ),
                          clipBehavior: Clip.hardEdge,
                          child: _FileThumbnail(
                            file: _files[i],
                            preview: _previews[i],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            FutureBuilder<List<FitInfo>>(
              future: _fitInfos,
              builder: (context, fitSnapshot) {
                final infos = fitSnapshot.data;
                if (infos == null ||
                    !infos.any((i) => i.kind != FitKind.other && i.supported)) {
                  return const SizedBox.shrink();
                }
                final needing = infos.where((i) => i.needsFit && i.supported);
                final original = infos.fold<double>(
                  0,
                  (p, i) => p + i.originalBytes,
                );
                final String detail;
                if (needing.isEmpty) {
                  detail = l10n.fitSizeWithinLimit(original.sizeString);
                } else {
                  final estimate = infos.fold<double>(
                    0,
                    (p, i) =>
                        p +
                        (i.needsFit && i.supported
                            ? i.estimatedBytes ?? _fitTargetBytes
                            : i.originalBytes),
                  );
                  detail = l10n.fitSizeEstimate(
                    original.sizeString,
                    estimate.sizeString,
                  );
                }
                return Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: FilterChip(
                      key: const ValueKey('send_fit_checkbox'),
                      selected: _fit,
                      onSelected: (v) => setState(() => _fit = v),
                      label: Text(
                        '${l10n.fitCompressTo(_fitTargetLabel)} · $detail',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                );
              },
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(8.0),
                child: Column(
                  mainAxisSize: .min,
                  children: [
                    if (inReplyTo != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8.0),
                        child: Material(
                          color: theme.colorScheme.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(
                            AppConfig.borderRadius / 2,
                          ),
                          clipBehavior: Clip.hardEdge,
                          child: Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: ReplyContent(inReplyTo),
                            ),
                          ),
                        ),
                      ),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: const ValueKey('send_file_caption'),
                            controller: _captionController,
                            onChanged: (text) => _captions[_index] = text,
                            onSubmitted: (_) => _send(),
                            textInputAction: TextInputAction.send,
                            maxLength: 255,
                            style: const TextStyle(color: Colors.white),
                            decoration: InputDecoration(
                              hintText: l10n.addACaption,
                              counterText: '',
                              filled: true,
                              fillColor: theme.colorScheme.surfaceContainerHigh,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(24),
                                borderSide: BorderSide.none,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(
                          key: const ValueKey('send_file_send_button'),
                          tooltip: l10n.send,
                          style: IconButton.styleFrom(
                            minimumSize: const Size.square(48),
                          ),
                          icon: const Icon(Icons.send),
                          onPressed: _send,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilePreview extends StatelessWidget {
  final XFile file;
  final Future<Uint8List?> preview;
  final bool blur;

  const _FilePreview({
    required this.file,
    required this.preview,
    required this.blur,
  });

  @override
  Widget build(BuildContext context) {
    final type = SendFileDialogState._typeOf(file);
    return FutureBuilder<Uint8List?>(
      future: preview,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator.adaptive());
        }
        final bytes = snapshot.data;
        if (snapshot.hasError) {
          Logs().w(
            'Unable to preview file',
            snapshot.error,
            snapshot.stackTrace,
          );
        }
        if (bytes == null) return _FileCard(file: file, type: type);
        Widget image = Image.memory(
          bytes,
          fit: BoxFit.contain,
          errorBuilder: (context, e, s) {
            Logs().w('Unable to preview image', e, s);
            return _FileCard(file: file, type: type);
          },
        );
        if (blur) {
          image = ImageFiltered(
            imageFilter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
            child: image,
          );
        }
        return Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: type == 'image'
                  ? InteractiveViewer(maxScale: 8, child: Center(child: image))
                  : Center(child: image),
            ),
            if (type == 'video')
              const IgnorePointer(
                child: CircleAvatar(
                  radius: 32,
                  backgroundColor: Colors.black54,
                  child: Icon(Icons.play_arrow, color: Colors.white, size: 40),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _FileCard extends StatelessWidget {
  final XFile file;
  final String? type;

  const _FileCard({required this.file, required this.type});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ext = file.name.contains('.')
        ? file.name.split('.').last.toUpperCase()
        : null;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisSize: .min,
          children: [
            Icon(_fileIcon(type), size: 96, color: Colors.white70),
            const SizedBox(height: 16),
            Text(
              file.name,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(color: Colors.white),
            ),
            const SizedBox(height: 4),
            FutureBuilder<int>(
              future: file.length(),
              builder: (context, snapshot) {
                final size = snapshot.data?.toDouble().sizeString;
                return Text(
                  [?size, ?ext].join(' · '),
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: Colors.white70,
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _FileThumbnail extends StatelessWidget {
  final XFile file;
  final Future<Uint8List?> preview;

  const _FileThumbnail({required this.file, required this.preview});

  @override
  Widget build(BuildContext context) {
    final type = SendFileDialogState._typeOf(file);
    return FutureBuilder<Uint8List?>(
      future: preview,
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        final icon = Center(
          child: Icon(_fileIcon(type), color: Colors.white70),
        );
        if (bytes == null) {
          return ColoredBox(color: Colors.white10, child: icon);
        }
        return Image.memory(
          bytes,
          fit: BoxFit.cover,
          cacheWidth: 112,
          errorBuilder: (_, _, _) => icon,
        );
      },
    );
  }
}

IconData _fileIcon(String? type) => switch (type) {
  'image' => Icons.image_outlined,
  'video' => Icons.video_file_outlined,
  'audio' => Icons.audio_file_outlined,
  _ => Icons.description_outlined,
};

enum _EditMode { crop, draw }

/// The crop (a normalized rectangle held by [CropController]), the rotation
/// (quarter turns) and the drawn strokes are only composited into a single
/// full-resolution bitmap when the user saves.
///
/// Returns the edited image bytes (PNG) via [Navigator.pop], or null if the user
/// cancelled or made no changes (in which case the original file is kept).
class _ImageEditPage extends StatefulWidget {
  final Uint8List bytes;

  const _ImageEditPage({required this.bytes});

  @override
  State<_ImageEditPage> createState() => _ImageEditPageState();
}

class _ImageEditPageState extends State<_ImageEditPage> {
  static const List<Color> _palette = [
    Colors.red,
    Colors.orange,
    Colors.yellow,
    Colors.green,
    Colors.blue,
    Colors.purple,
    Colors.black,
    Colors.white,
  ];

  static const Rect _fullCrop = Rect.fromLTWH(0, 0, 1, 1);

  final CropController _cropController = CropController();

  /// Source image, decoded once at full resolution. Never mutated.
  ui.Image? _image;
  Object? _decodeError;

  _EditMode _mode = _EditMode.crop;

  /// Clockwise quarter turns applied on top of the crop. Kept separate from the
  /// crop controller so the crop rectangle always stays in the un-rotated image
  /// coordinate space, which keeps all stroke math rotation-free.
  int _quarterTurns = 0;

  /// Strokes, stored in source-image pixel coordinates (crop- and
  /// rotation-independent) so they stay anchored to the image content.
  final List<_Stroke> _strokes = [];
  Color _color = Colors.red;
  double _strokeWidth = 4.0;
  bool _eraser = false;
  bool _saving = false;

  /// View transform for the draw surface (two-finger pinch to zoom). Drawing
  /// happens with one finger; two fingers zoom via [InteractiveViewer].
  final TransformationController _drawTransform = TransformationController();

  /// Horizontal mirror (flip), applied together with rotation at save time.
  bool _mirror = false;

  @override
  void initState() {
    super.initState();
    _decode();
  }

  @override
  void dispose() {
    _cropController.dispose();
    _drawTransform.dispose();
    // Note: [_image] is intentionally not disposed here. A save may still be
    // rasterizing from it asynchronously when this page is popped; the engine's
    // finalizer reclaims the decoded image once it is no longer referenced.
    super.dispose();
  }

  Future<void> _decode() async {
    try {
      final codec = await ui.instantiateImageCodec(widget.bytes);
      final frame = await codec.getNextFrame();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() => _image = frame.image);
    } catch (e, s) {
      Logs().w('Unable to decode image for editing', e, s);
      if (mounted) setState(() => _decodeError = e);
    }
  }

  Rect _cropRectPx(ui.Image image) {
    final c = _cropController.crop;
    return Rect.fromLTRB(
      c.left * image.width,
      c.top * image.height,
      c.right * image.width,
      c.bottom * image.height,
    );
  }

  bool get _hasEdits =>
      _strokes.isNotEmpty ||
      _quarterTurns % 4 != 0 ||
      _mirror ||
      _cropController.crop != _fullCrop;

  void _rotate(int direction) {
    if (_saving) return;
    setState(() => _quarterTurns += direction);
  }

  void _toggleMirror() {
    if (_saving) return;
    setState(() => _mirror = !_mirror);
  }

  /// Returns a horizontally mirrored copy of [image] (lossless, axis-aligned).
  Future<ui.Image> _flippedHorizontally(ui.Image image) {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.translate(image.width.toDouble(), 0);
    canvas.scale(-1, 1);
    canvas.drawImage(image, Offset.zero, Paint());
    return recorder.endRecording().toImage(image.width, image.height);
  }

  /// Composites the current edits into a single full-resolution PNG.
  Future<Uint8List?> _compose(ui.Image image) async {
    // 1. Bake strokes onto the full-resolution image (only if there are any).
    var painted = image;
    if (_strokes.isNotEmpty) {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final size = Size(image.width.toDouble(), image.height.toDouble());
      canvas.drawImage(image, Offset.zero, Paint());
      _StrokePainter(
        strokes: _strokes,
        sourceRect: Offset.zero & size,
      ).paint(canvas, size);
      painted = await recorder.endRecording().toImage(
        image.width,
        image.height,
      );
    }

    // 2. Crop (without rotation — the crop rect lives in the un-rotated frame).
    final cropped = await CropController.getCroppedBitmap(
      crop: _cropController.crop,
      rotation: CropRotation.up,
      image: painted,
    );
    if (!identical(painted, image)) painted.dispose();

    // 3. Mirror, then rotation — both lossless and in the same order as the
    //    on-screen preview (flip inside, rotation outside).
    var staged = cropped;
    if (_mirror) {
      staged = await _flippedHorizontally(cropped);
      cropped.dispose();
    }

    final rotation = imageEditorRotationForQuarterTurns(_quarterTurns);
    var output = staged;
    if (rotation != CropRotation.up) {
      output = await CropController.getCroppedBitmap(
        crop: _fullCrop,
        rotation: rotation,
        image: staged,
      );
      staged.dispose();
    }

    // 4. Encode to PNG.
    final data = await output.toByteData(format: ui.ImageByteFormat.png);
    output.dispose();
    return data?.buffer.asUint8List();
  }

  Future<void> _save() async {
    if (_saving) return;
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final image = _image;
    // Nothing was changed: keep the original file untouched (pop with null).
    if (image == null || !_hasEdits) {
      navigator.pop();
      return;
    }
    setState(() => _saving = true);
    try {
      final result = await _compose(image);
      if (!mounted) return;
      navigator.pop(result);
    } catch (e, s) {
      Logs().w('Unable to save edited image', e, s);
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final image = _image;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.editImage),
        actions: [
          if (_saving)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16.0),
              child: Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                ),
              ),
            )
          else
            IconButton(
              tooltip: l10n.save,
              icon: const Icon(Icons.check),
              onPressed: image == null ? null : _save,
            ),
        ],
        bottom: image == null
            ? null
            : PreferredSize(
                preferredSize: const Size.fromHeight(48),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 8.0),
                  child: SegmentedButton<_EditMode>(
                    segments: [
                      ButtonSegment(
                        value: _EditMode.crop,
                        icon: const Icon(Icons.crop),
                        label: Text(l10n.crop),
                      ),
                      ButtonSegment(
                        value: _EditMode.draw,
                        icon: const Icon(Icons.brush_outlined),
                        label: Text(l10n.draw),
                      ),
                    ],
                    selected: {_mode},
                    onSelectionChanged: _saving
                        ? null
                        : (s) => setState(() {
                            _mode = s.first;
                            // Start each draw session at the un-zoomed fit.
                            // Gesture-state (active stroke, active pointers,
                            // multi-touch lock) lives inside [_DrawSurface] and
                            // is reset automatically because the widget is
                            // recreated whenever the user switches back.
                            _drawTransform.value = Matrix4.identity();
                          }),
                  ),
                ),
              ),
      ),
      body: _decodeError != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32.0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.broken_image_outlined, size: 64),
                    const SizedBox(height: 16),
                    Text(l10n.oopsSomethingWentWrong),
                  ],
                ),
              ),
            )
          : image == null
          ? const Center(child: CircularProgressIndicator.adaptive())
          : Column(
              children: [
                Expanded(
                  // Inset from the screen edges so dragging crop handles or
                  // drawing near the border doesn't trigger the system back-
                  // swipe gesture.
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20.0,
                      vertical: 12.0,
                    ),
                    child: RotatedBox(
                      quarterTurns: _quarterTurns,
                      child: Transform.flip(
                        flipX: _mirror,
                        child: _mode == _EditMode.crop
                            ? CropImage(
                                controller: _cropController,
                                // Decode a separate image from the original
                                // bytes for the crop widget. Sharing our
                                // [_image] via UiImageProvider is unsafe: when
                                // CropImage is unmounted (switching to draw),
                                // its Image widget disposes the underlying
                                // ui.Image — which would be our [_image],
                                // breaking draw mode and save.
                                image: Image.memory(widget.bytes),
                                overlayPainter: _strokes.isEmpty
                                    ? null
                                    : _StrokePainter(
                                        strokes: _strokes,
                                        sourceRect:
                                            Offset.zero &
                                            Size(
                                              image.width.toDouble(),
                                              image.height.toDouble(),
                                            ),
                                      ),
                              )
                            : _DrawSurface(
                                image: image,
                                cropPx: _cropRectPx(image),
                                strokes: _strokes,
                                color: _color,
                                strokeWidth: _strokeWidth,
                                eraser: _eraser,
                                transformController: _drawTransform,
                                onStrokesChanged: () => setState(() {}),
                              ),
                      ),
                    ),
                  ),
                ),
                SafeArea(
                  top: false,
                  child: _mode == _EditMode.crop
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4.0),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              IconButton(
                                tooltip: l10n.rotateLeft,
                                icon: const Icon(Icons.rotate_left),
                                onPressed: () => _rotate(-1),
                              ),
                              IconButton(
                                tooltip: l10n.rotateRight,
                                icon: const Icon(Icons.rotate_right),
                                onPressed: () => _rotate(1),
                              ),
                              IconButton(
                                tooltip: l10n.mirror,
                                isSelected: _mirror,
                                icon: const Icon(Icons.flip),
                                onPressed: _toggleMirror,
                              ),
                            ],
                          ),
                        )
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                IconButton(
                                  tooltip: l10n.draw,
                                  isSelected: !_eraser,
                                  icon: const Icon(Icons.brush_outlined),
                                  selectedIcon: const Icon(Icons.brush),
                                  onPressed: () =>
                                      setState(() => _eraser = false),
                                ),
                                IconButton(
                                  tooltip: l10n.eraser,
                                  isSelected: _eraser,
                                  icon: const Icon(
                                    Icons.cleaning_services_outlined,
                                  ),
                                  selectedIcon: const Icon(
                                    Icons.cleaning_services,
                                  ),
                                  onPressed: () =>
                                      setState(() => _eraser = true),
                                ),
                                Expanded(
                                  child: Slider(
                                    min: 1,
                                    max: 30,
                                    value: _strokeWidth,
                                    onChanged: (v) =>
                                        setState(() => _strokeWidth = v),
                                  ),
                                ),
                                IconButton(
                                  tooltip: l10n.undo,
                                  icon: const Icon(Icons.undo),
                                  onPressed: _strokes.isEmpty
                                      ? null
                                      : () => setState(_strokes.removeLast),
                                ),
                                IconButton(
                                  tooltip: l10n.clear,
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: _strokes.isEmpty
                                      ? null
                                      : () => setState(_strokes.clear),
                                ),
                              ],
                            ),
                            SizedBox(
                              height: 48,
                              child: ListView(
                                scrollDirection: Axis.horizontal,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8.0,
                                ),
                                children: [
                                  for (final color in _palette)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4.0,
                                      ),
                                      child: GestureDetector(
                                        onTap: () => setState(() {
                                          _color = color;
                                          _eraser = false;
                                        }),
                                        child: Container(
                                          width: 32,
                                          height: 32,
                                          margin: const EdgeInsets.symmetric(
                                            vertical: 8.0,
                                          ),
                                          decoration: BoxDecoration(
                                            color: color,
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: !_eraser && _color == color
                                                  ? theme.colorScheme.primary
                                                  : Colors.grey,
                                              width: !_eraser && _color == color
                                                  ? 3
                                                  : 1,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                ),
              ],
            ),
    );
  }
}

extension on ScaffoldMessengerState {
  void showLoadingSnackBar(String title) => showSnackBar(
    SnackBar(
      showCloseIcon: false,
      persist: true,
      content: Row(
        spacing: 8,
        children: [
          Expanded(child: Text(title, overflow: .ellipsis, maxLines: 1)),
          SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: Theme.of(context).colorScheme.onInverseSurface,
            ),
          ),
        ],
      ),
    ),
  );
}

/// Freehand drawing surface with pinch-to-zoom.
///
/// This is a widget class (not a helper method on the parent state) so it gets
/// its own [BuildContext] and its own rebuild boundary — a pointer move only
/// invalidates this subtree, not the whole editor page.
///
/// Persistent editor state (the stroke list, current colour/width/eraser flag,
/// zoom transform) lives on the parent and is passed in as props; only the
/// pure gesture state (active stroke, currently-down pointers, multi-touch
/// lock) lives inside this widget. [onStrokesChanged] is called whenever a
/// stroke is added or discarded so the parent can rebuild consumers like the
/// undo/clear button enable state and the crop overlay preview.
class _DrawSurface extends StatefulWidget {
  final ui.Image image;
  final Rect cropPx;
  final List<_Stroke> strokes;
  final Color color;
  final double strokeWidth;
  final bool eraser;
  final TransformationController transformController;
  final VoidCallback onStrokesChanged;

  const _DrawSurface({
    required this.image,
    required this.cropPx,
    required this.strokes,
    required this.color,
    required this.strokeWidth,
    required this.eraser,
    required this.transformController,
    required this.onStrokesChanged,
  });

  @override
  State<_DrawSurface> createState() => _DrawSurfaceState();
}

class _DrawSurfaceState extends State<_DrawSurface> {
  /// The stroke the current one-finger gesture is drawing, or null when no
  /// stroke is active (e.g. during a two-finger zoom). Held by reference so a
  /// stroke can be fully discarded if the gesture turns into a pinch.
  _Stroke? _activeStroke;

  /// Currently active (touching) pointer ids on the draw surface.
  final Set<int> _pointers = {};

  /// True once a second finger has touched, until all fingers lift again. While
  /// set, drawing is suppressed so a pinch never draws — not at its start and
  /// not when lifting back down to one finger on release.
  bool _multiTouch = false;

  /// Removes a lifted pointer. Once all fingers are up, the multi-touch lock is
  /// released so a fresh single touch can draw again.
  void _endPointer(int pointer) {
    _pointers.remove(pointer);
    if (_pointers.isEmpty) {
      setState(() {
        _multiTouch = false;
        _activeStroke = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cropPx = widget.cropPx;
    return Center(
      child: AspectRatio(
        aspectRatio: cropPx.width / cropPx.height,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final size = Size(constraints.maxWidth, constraints.maxHeight);
            // Map a pointer position (viewport pixels) to source-image pixels,
            // going through the current zoom transform first.
            Offset toImagePx(Offset viewportPoint) => imageEditorLocalToImagePx(
              widget.transformController.toScene(viewportPoint),
              size,
              cropPx,
            );
            // Drawing is driven from raw pointer events (not InteractiveViewer's
            // gesture phases) so the real finger count decides draw vs. zoom.
            // The Listener is passive: it never enters the gesture arena, so
            // InteractiveViewer below still handles the two-finger pinch.
            return Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) {
                _pointers.add(e.pointer);
                if (_pointers.length >= 2) {
                  // A pinch: this gesture is a zoom. Drop any stroke it started
                  // and block drawing until every finger has lifted again.
                  _multiTouch = true;
                  final active = _activeStroke;
                  if (active != null) {
                    widget.strokes.remove(active);
                    setState(() => _activeStroke = null);
                    widget.onStrokesChanged();
                  }
                  return;
                }
                if (_multiTouch) return;
                final stroke = _Stroke(
                  color: widget.color,
                  width: widget.strokeWidth * (cropPx.width / size.width),
                  eraser: widget.eraser,
                  points: [toImagePx(e.localPosition)],
                );
                widget.strokes.add(stroke);
                setState(() => _activeStroke = stroke);
                widget.onStrokesChanged();
              },
              onPointerMove: (e) {
                final active = _activeStroke;
                if (active == null || _multiTouch || _pointers.length != 1) {
                  return;
                }
                setState(() => active.points.add(toImagePx(e.localPosition)));
              },
              onPointerUp: (e) => _endPointer(e.pointer),
              onPointerCancel: (e) => _endPointer(e.pointer),
              child: InteractiveViewer(
                transformationController: widget.transformController,
                // One finger draws (via the Listener); two fingers pinch-zoom.
                panEnabled: false,
                minScale: 1,
                maxScale: 8,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    CustomPaint(
                      painter: _CroppedImagePainter(
                        image: widget.image,
                        sourceRect: cropPx,
                      ),
                    ),
                    CustomPaint(
                      painter: _StrokePainter(
                        strokes: widget.strokes,
                        sourceRect: cropPx,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _Stroke {
  final Color color;

  /// Stroke width, in source-image pixels.
  final double width;
  final bool eraser;

  /// Points, in source-image pixel coordinates.
  final List<Offset> points;

  _Stroke({
    required this.color,
    required this.width,
    required this.eraser,
    required this.points,
  });
}

/// Paints the [sourceRect] region (in image pixels) of [image] to fill the
/// canvas. Only repaints when the image or the crop changes, so freehand
/// drawing doesn't continuously re-rasterize the background.
class _CroppedImagePainter extends CustomPainter {
  final ui.Image image;
  final Rect sourceRect;

  const _CroppedImagePainter({required this.image, required this.sourceRect});

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawImageRect(
      image,
      sourceRect,
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.high,
    );
  }

  @override
  bool shouldRepaint(covariant _CroppedImagePainter oldDelegate) =>
      oldDelegate.image != image || oldDelegate.sourceRect != sourceRect;
}

/// Paints freehand [strokes] (stored in source-image pixel coordinates) onto a
/// canvas that shows the image region [sourceRect] scaled to fill the canvas.
class _StrokePainter extends CustomPainter {
  final List<_Stroke> strokes;
  final Rect sourceRect;

  const _StrokePainter({required this.strokes, required this.sourceRect});

  @override
  void paint(Canvas canvas, Size size) {
    if (strokes.isEmpty) return;
    final scale = size.width / sourceRect.width;
    // saveLayer so eraser strokes (BlendMode.clear) only erase prior strokes
    // within this layer, not whatever is painted below it.
    canvas.saveLayer(Offset.zero & size, Paint());
    canvas.translate(-sourceRect.left * scale, -sourceRect.top * scale);
    canvas.scale(scale);
    for (final stroke in strokes) {
      if (stroke.points.isEmpty) continue;
      final paint = Paint()
        ..strokeWidth = stroke.width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      if (stroke.eraser) {
        paint
          ..color = const Color(0xFF000000)
          ..blendMode = BlendMode.clear;
      } else {
        paint.color = stroke.color;
      }
      // A single point (a tap) renders as a dot.
      if (stroke.points.length == 1) {
        canvas.drawCircle(
          stroke.points.first,
          stroke.width / 2,
          Paint()
            ..color = paint.color
            ..blendMode = paint.blendMode
            ..style = PaintingStyle.fill,
        );
        continue;
      }
      final path = Path()
        ..moveTo(stroke.points.first.dx, stroke.points.first.dy);
      for (final p in stroke.points.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(path, paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _StrokePainter oldDelegate) => true;
}
