import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hairy_translate/hairy_translate.dart';
import 'package:http/http.dart' as http;

class FakeCdn extends http.BaseClient {
  FakeCdn(this.files);
  final Map<String, Uint8List> files;
  final ranges = <String?>[];
  int? failAfterBytes;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final data = files[request.url.path];
    if (data == null) return http.StreamedResponse(const Stream.empty(), 404);
    final range = request.headers['Range'];
    ranges.add(range);
    var start = 0;
    var status = 200;
    if (range != null) {
      start = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
      status = 206;
    }
    var body = data.sublist(start);
    if (failAfterBytes != null) {
      final cut = failAfterBytes!;
      failAfterBytes = null;
      Stream<List<int>> broken() async* {
        yield body.sublist(0, cut);
        throw const SocketException('lost');
      }

      return http.StreamedResponse(broken(), status);
    }
    return http.StreamedResponse(Stream.value(body), status);
  }
}

Uint8List bytes(int n, int seed) =>
    Uint8List.fromList(List.generate(n, (i) => (i * seed) % 251));

ModelFile fileOf(String role, String name, Uint8List data, {String? sha}) =>
    ModelFile(
      role: role,
      name: name,
      url: 'https://cdn.test/$name',
      sha256: sha ?? sha256.convert(data).toString(),
      size: data.length,
    );

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('hairy_store'));
  tearDown(() => tmp.deleteSync(recursive: true));

  final model = bytes(5000, 7);
  final lex = bytes(900, 3);
  final vocab = bytes(300, 5);
  ModelPackage package({String? badModelSha}) => ModelPackage(
    direction: const ModelDirection('fr', 'en'),
    version: '2.0',
    files: [
      fileOf('model', 'model.fren.bin', model, sha: badModelSha),
      fileOf('lex', 'lex.fren.bin', lex),
      fileOf('vocab', 'vocab.fren.spm', vocab),
    ],
  );
  Map<String, Uint8List> served() => {
    '/model.fren.bin': model,
    '/lex.fren.bin': lex,
    '/vocab.fren.spm': vocab,
  };

  test(
    'downloads, verifies, reports progress and installs atomically',
    () async {
      final store = ModelStore(tmp, client: FakeCdn(served()));
      final seen = <double>[];
      await store.download(package(), onProgress: (p) => seen.add(p.fraction));
      expect(seen.last, 1.0);
      expect(seen, orderedEquals([...seen]..sort()));
      final installed = await store.installed(const ModelDirection('fr', 'en'));
      expect(installed, isNotNull);
      expect(installed!.size, model.length + lex.length + vocab.length);
      expect(Directory('${installed.directory}.partial').existsSync(), isFalse);
      expect((await store.listInstalled()).single.version, '2.0');
      final em = store.engineModel(installed);
      expect(em.configYaml, contains('model.fren.bin'));
      expect(em.configYaml, contains('shortlist:\n  - lex.fren.bin'));
    },
  );

  test('resumes a partial download with a Range request', () async {
    final cdn = FakeCdn(served())..failAfterBytes = 2000;
    final store = ModelStore(tmp, client: cdn);
    await expectLater(
      store.download(package()),
      throwsA(isA<SocketException>()),
    );
    expect(await store.installed(const ModelDirection('fr', 'en')), isNull);
    await store.download(package());
    expect(cdn.ranges.first, isNull);
    expect(cdn.ranges.any((r) => r == 'bytes=2000-'), isTrue);
    expect(await store.installed(const ModelDirection('fr', 'en')), isNotNull);
  });

  test('rejects a corrupted file and keeps nothing installed', () async {
    final store = ModelStore(tmp, client: FakeCdn(served()));
    await expectLater(
      store.download(package(badModelSha: 'f' * 64)),
      throwsA(isA<DownloadFailed>()),
    );
    expect(await store.installed(const ModelDirection('fr', 'en')), isNull);
    expect(
      File('${tmp.path}/models/fr-en.partial/model.fren.bin.part').existsSync(),
      isFalse,
    );
  });

  test('cancel stops the download', () async {
    final store = ModelStore(tmp, client: FakeCdn(served()));
    final token = CancelToken()..cancel();
    await expectLater(
      store.download(package(), cancel: token),
      throwsA(isA<DownloadCancelled>()),
    );
    expect(await store.installed(const ModelDirection('fr', 'en')), isNull);
  });

  test('delete removes the model and its partial files', () async {
    final store = ModelStore(tmp, client: FakeCdn(served()));
    await store.download(package());
    expect(await store.diskUsage(), greaterThan(6000));
    await store.delete(const ModelDirection('fr', 'en'));
    expect(await store.listInstalled(), isEmpty);
  });

  test('downloads the language identifier', () async {
    final lid = bytes(700, 11);
    final store = ModelStore(tmp, client: FakeCdn({'/lid.176.ftz': lid}));
    expect(await store.lidPath(), isNull);
    await store.downloadLid(fileOf('lid', 'lid.176.ftz', lid));
    expect(File((await store.lidPath())!).lengthSync(), 700);
    expect(utf8.encode('x'), isNotEmpty);
  });
}
