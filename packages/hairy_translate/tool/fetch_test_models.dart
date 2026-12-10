import 'dart:io';

import 'package:hairy_translate/hairy_translate.dart';
import 'package:http/http.dart' as http;

Future<void> main(List<String> args) async {
  final root = Directory(args.single);
  final client = http.Client();
  try {
    final models = await client.get(Uri.parse(catalogRecordsUrl));
    final lid = await client.get(Uri.parse(lidRecordsUrl));
    final catalog = ModelCatalog.parse(models.body, lidJson: lid.body);
    final store = ModelStore(root);
    await store.downloadLid(catalog.lid!);
    for (final d in const [
      ModelDirection('fr', 'en'),
      ModelDirection('en', 'es'),
    ]) {
      await store.download(catalog.package(d)!);
    }
    stdout.writeln('models ready in ${root.path}');
  } finally {
    client.close();
  }
}
