// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:fluffychat/utils/hairy_server_config.dart';
import 'package:fluffychat/utils/hairy_stickers/sticker_catalog.dart';
import 'package:fluffychat/utils/hairy_stickers/sticker_logic.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:matrix/matrix.dart';
import 'package:mime/mime.dart';

class PartialPackWriteException implements Exception {
  final Object cause;
  const PartialPackWriteException(this.cause);
  @override
  String toString() => 'Second pack event failed: $cause';
}

class UploadRejectedException implements Exception {
  final String reason;
  const UploadRejectedException(this.reason);
  @override
  String toString() => reason;
}

/// Writes MSC2545 packs as the stable `m.room.image_pack` event and mirrors
/// identical content to `im.ponies.room_emotes`.
class StickerWriter {
  final Room room;
  const StickerWriter(this.room);

  Client get client => room.client;

  Future<void> writePack(String stateKey, Map<String, Object?> content) async {
    ensurePackFits(content);
    await client.setRoomStateWithKey(
      room.id,
      stablePackEventType,
      stateKey,
      content,
    );
    try {
      await client.setRoomStateWithKey(
        room.id,
        legacyPackEventType,
        stateKey,
        content,
      );
    } catch (e) {
      try {
        await client.setRoomStateWithKey(
          room.id,
          legacyPackEventType,
          stateKey,
          content,
        );
      } catch (e2) {
        throw PartialPackWriteException(e2);
      }
    }
  }

  Future<void> deletePack(String stateKey) async {
    await client.setRoomStateWithKey(
      room.id,
      stablePackEventType,
      stateKey,
      {},
    );
    await client.setRoomStateWithKey(
      room.id,
      legacyPackEventType,
      stateKey,
      {},
    );
  }

  Future<String> createPack(String name, {List<String>? usage}) async {
    final existing = packStateKeys(room);
    final key = uniqueShortcode(name.toLowerCase(), existing);
    await writePack(key, {
      'pack': {'display_name': name, 'usage': ?usage},
      'images': <String, Object?>{},
    });
    return key;
  }

  Future<void> writeOrder(List<String> order) async {
    if (!hairyPackOrderWrites) return;
    await client.setRoomStateWithKey(room.id, packOrderEventType, '', {
      'order': order,
    });
  }
}

class PreparedImage {
  final Uint8List bytes;
  final String name;
  final String mimeType;
  final int? width;
  final int? height;
  const PreparedImage(
    this.bytes,
    this.name,
    this.mimeType,
    this.width,
    this.height,
  );

  Map<String, Object?> get info => {
    'mimetype': mimeType,
    'size': bytes.length,
    'w': ?width,
    'h': ?height,
  };
}

PreparedImage prepareImageSync((Uint8List, String) args) {
  final (bytes, name) = args;
  final mime = lookupMimeType(name, headerBytes: bytes) ?? 'image/png';
  if (!mime.startsWith('image/')) {
    throw const UploadRejectedException('not_image');
  }
  final animated = isAnimatedImage(bytes);
  final decoded = img.decodeImage(bytes);
  final w = decoded?.width;
  final h = decoded?.height;
  final decision = decideUpload(
    bytes: bytes.length,
    animated: animated,
    width: w,
    height: h,
  );
  if (decision.reject) throw UploadRejectedException(decision.reason!);
  if (!decision.resize || decoded == null) {
    return PreparedImage(bytes, name, mime, w, h);
  }
  var out = decoded;
  if (decoded.width > maxStickerSide || decoded.height > maxStickerSide) {
    out = img.copyResize(
      decoded,
      width: decoded.width >= decoded.height ? maxStickerSide : null,
      height: decoded.height > decoded.width ? maxStickerSide : null,
      interpolation: img.Interpolation.average,
    );
  }
  final keepJpeg = mime == 'image/jpeg' && !out.hasAlpha;
  var encoded = keepJpeg
      ? Uint8List.fromList(img.encodeJpg(out, quality: 88))
      : Uint8List.fromList(img.encodePng(out));
  if (encoded.length > maxUploadBytes && !keepJpeg) {
    encoded = Uint8List.fromList(img.encodePng(out, level: 9));
  }
  if (encoded.length > maxUploadBytes) {
    throw const UploadRejectedException('too_large');
  }
  final base = name.contains('.')
      ? name.substring(0, name.lastIndexOf('.'))
      : name;
  return PreparedImage(
    encoded,
    '$base.${keepJpeg ? 'jpg' : 'png'}',
    keepJpeg ? 'image/jpeg' : 'image/png',
    out.width,
    out.height,
  );
}

Future<PreparedImage> prepareImage(Uint8List bytes, String name) =>
    compute(prepareImageSync, (bytes, name));

Future<ImagePackImageContent> uploadPreparedImage(
  Client client,
  PreparedImage image,
) async {
  final uri = await client.uploadContent(
    image.bytes,
    filename: image.name,
    contentType: image.mimeType,
  );
  return ImagePackImageContent(url: uri, info: image.info);
}

bool isVideoName(String name) {
  final m = lookupMimeType(name) ?? '';
  return m.startsWith('video/');
}

Future<ImagePackImageContent> importVideo(
  Client client,
  String importUrl,
  Uint8List bytes,
  String name,
) async {
  final token = await client.requestOpenIdToken(client.userID!, {});
  final request = http.MultipartRequest('POST', Uri.parse(importUrl))
    ..fields['openid'] = jsonEncode(token.toJson())
    ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: name));
  final response = await http.Response.fromStream(await request.send());
  if (response.statusCode != 200) {
    throw UploadRejectedException('import_failed_${response.statusCode}');
  }
  final json = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
  return ImagePackImageContent(
    url: Uri.parse(json['url'] as String),
    body: json['body'] as String?,
    info: (json['info'] as Map?)?.cast<String, Object?>(),
  );
}
