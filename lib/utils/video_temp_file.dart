import 'dart:io';

import 'package:matrix/matrix.dart';
import 'package:mime/mime.dart';
import 'package:path_provider/path_provider.dart';

const _videoExtensions = {
  'video/mp4': 'mp4',
  'video/quicktime': 'mov',
  'video/webm': 'webm',
  'video/x-matroska': 'mkv',
  'video/3gpp': '3gp',
  'image/gif': 'gif',
};

/// AVFoundation picks the demuxer from the file extension, so a bridged
/// Discord GIF (MP4 data named `*.gif`) fails to open unless the extension
/// matches the real content.
String videoFileExtension(MatrixFile video) {
  final sniffed = lookupMimeType('', headerBytes: video.bytes);
  final mimeType = (sniffed ?? video.mimeType).toLowerCase();
  return _videoExtensions[mimeType] ?? extensionFromMime(mimeType) ?? 'mp4';
}

Future<File> writeVideoTempFile(Event event, MatrixFile video) async {
  final tempDir = await getTemporaryDirectory();
  final id = Uri.encodeComponent(
    event.attachmentMxcUrl?.pathSegments.last ?? event.eventId,
  );
  final file = File('${tempDir.path}/$id.${videoFileExtension(video)}');
  if (!await file.exists()) await file.writeAsBytes(video.bytes);
  return file;
}
