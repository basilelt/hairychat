// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fluffychat/utils/transcription/model_manager.dart';
import 'package:fluffychat/utils/transcription/transcription_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late HttpServer server;
  late List<int> payload;
  late List<String?> rangeHeaders;
  var supportRange = true;
  var dropAfter = -1;

  ModelSpec specFor(TranscriptionModel _) => ModelSpec(
    sizeBytes: payload.length,
    sha256: sha256.convert(payload).toString(),
  );

  TranscriptionModelManager manager({Future<bool> Function()? unmetered}) =>
      TranscriptionModelManager(
        directory: dir,
        isUnmetered: unmetered,
        urlFor: (_) => Uri.parse('http://127.0.0.1:${server.port}/model.bin'),
        specFor: specFor,
      );

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('models_test');
    payload = utf8.encode('model-bytes-' * 20000);
    rangeHeaders = [];
    supportRange = true;
    dropAfter = -1;
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((request) async {
      final range = request.headers.value('range');
      rangeHeaders.add(range);
      var start = 0;
      if (range != null && supportRange) {
        start = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
        request.response.statusCode = 206;
      }
      final body = payload.sublist(start);
      request.response.contentLength = payload.length - start;
      if (dropAfter >= 0) {
        final socket = await request.response.detachSocket();
        socket.add(body.sublist(0, dropAfter));
        await socket.flush();
        socket.destroy();
        dropAfter = -1;
        return;
      }
      request.response.add(body);
      await request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    await dir.delete(recursive: true);
  });

  test('downloads, verifies and marks the model ready', () async {
    final m = manager();
    await m.download(TranscriptionModel.fast);
    expect(m.isReady(TranscriptionModel.fast), isTrue);
    expect(await m.fileFor(TranscriptionModel.fast).readAsBytes(), payload);
    expect(await m.partialBytes(TranscriptionModel.fast), 0);
  });

  test('resumes an interrupted download with a Range request', () async {
    final m = manager();
    dropAfter = 100000;
    await expectLater(
      m.download(TranscriptionModel.fast),
      throwsA(isA<Exception>()),
    );
    expect(await m.partialBytes(TranscriptionModel.fast), 100000);
    expect(m.isReady(TranscriptionModel.fast), isFalse);

    await m.download(TranscriptionModel.fast);
    expect(rangeHeaders.last, 'bytes=100000-');
    expect(m.isReady(TranscriptionModel.fast), isTrue);
    expect(
      sha256
          .convert(await m.fileFor(TranscriptionModel.fast).readAsBytes())
          .toString(),
      sha256.convert(payload).toString(),
    );
  });

  test('restarts when the server ignores Range', () async {
    final m = manager();
    dropAfter = 5000;
    await expectLater(
      m.download(TranscriptionModel.fast),
      throwsA(isA<Exception>()),
    );
    supportRange = false;
    await m.download(TranscriptionModel.fast);
    expect(m.isReady(TranscriptionModel.fast), isTrue);
  });

  test('rejects and deletes a file with a wrong checksum', () async {
    final m = TranscriptionModelManager(
      directory: dir,
      urlFor: (_) => Uri.parse('http://127.0.0.1:${server.port}/model.bin'),
      specFor: (_) => ModelSpec(
        sizeBytes: payload.length,
        sha256: sha256.convert([1, 2, 3]).toString(),
      ),
    );
    await expectLater(
      m.download(TranscriptionModel.fast),
      throwsA(isA<ModelDownloadException>()),
    );
    expect(m.isReady(TranscriptionModel.fast), isFalse);
    expect(await m.partialBytes(TranscriptionModel.fast), 0);
    expect(await m.fileFor(TranscriptionModel.fast).exists(), isFalse);
  });

  test('refuses to download off Wi-Fi when Wi-Fi only is set', () async {
    final m = manager(unmetered: () async => false);
    await expectLater(
      m.download(TranscriptionModel.fast, wifiOnly: true),
      throwsA(isA<WifiRequiredException>()),
    );
    expect(rangeHeaders, isEmpty);
    await m.download(TranscriptionModel.fast, wifiOnly: false);
    expect(m.isReady(TranscriptionModel.fast), isTrue);
  });

  test('delete removes the model and partial files', () async {
    final m = manager();
    await m.download(TranscriptionModel.fast);
    await m.delete(TranscriptionModel.fast);
    expect(m.isReady(TranscriptionModel.fast), isFalse);
    expect(await m.totalBytesOnDisk(), 0);
  });

  test('scan recognises complete files only', () async {
    final m = manager();
    await m.download(TranscriptionModel.fast);
    await File(
      '${dir.path}/${TranscriptionModel.accurate.fileName}',
    ).writeAsBytes([1, 2, 3]);
    final fresh = manager();
    await fresh.scan();
    expect(fresh.isReady(TranscriptionModel.fast), isTrue);
    expect(fresh.isReady(TranscriptionModel.accurate), isFalse);
  });

  test('cancel keeps the partial file for resuming', () async {
    final m = manager();
    final future = m.download(TranscriptionModel.fast);
    unawaited(future.catchError((_) {}));
    m.cancelDownload(TranscriptionModel.fast);
    await expectLater(future, throwsA(isA<ModelDownloadCancelled>()));
    expect(m.isReady(TranscriptionModel.fast), isFalse);
  });
}
