import 'dart:convert';

const catalogRecordsUrl =
    'https://firefox.settings.services.mozilla.com/v1/buckets/main/collections/translations-models/records?_limit=5000';
const lidRecordsUrl =
    'https://firefox.settings.services.mozilla.com/v1/buckets/main/collections/translations-identification-models/records';
const attachmentBaseUrl =
    'https://firefox-settings-attachments.cdn.mozilla.net/';

class ModelFile {
  const ModelFile({
    required this.role,
    required this.name,
    required this.url,
    required this.sha256,
    required this.size,
  });

  final String role;
  final String name;
  final String url;
  final String sha256;
  final int size;

  Map<String, Object?> toJson() => {
    'role': role,
    'name': name,
    'url': url,
    'sha256': sha256,
    'size': size,
  };

  factory ModelFile.fromJson(Map<String, Object?> j) => ModelFile(
    role: j['role'] as String,
    name: j['name'] as String,
    url: j['url'] as String,
    sha256: j['sha256'] as String,
    size: j['size'] as int,
  );
}

class ModelDirection {
  const ModelDirection(this.from, this.to);
  final String from;
  final String to;

  String get key => '$from-$to';

  @override
  bool operator ==(Object other) =>
      other is ModelDirection && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);

  @override
  String toString() => key;
}

class ModelPackage {
  const ModelPackage({
    required this.direction,
    required this.version,
    required this.files,
  });

  final ModelDirection direction;
  final String version;
  final List<ModelFile> files;

  int get size => files.fold(0, (sum, f) => sum + f.size);

  bool get hasSplitVocab => files.any((f) => f.role == 'srcvocab');

  Map<String, Object?> toJson() => {
    'from': direction.from,
    'to': direction.to,
    'version': version,
    'files': [for (final f in files) f.toJson()],
  };

  factory ModelPackage.fromJson(Map<String, Object?> j) => ModelPackage(
    direction: ModelDirection(j['from'] as String, j['to'] as String),
    version: j['version'] as String,
    files: [
      for (final f in j['files'] as List)
        ModelFile.fromJson(Map<String, Object?>.from(f as Map)),
    ],
  );
}

int compareModelVersions(String a, String b) {
  List<int> parts(String v) {
    final m = RegExp(r'^(\d+)(?:\.(\d+))?(?:\.(\d+))?').firstMatch(v);
    return [for (var i = 1; i <= 3; i++) int.tryParse(m?.group(i) ?? '') ?? 0];
  }

  final pa = parts(a);
  final pb = parts(b);
  for (var i = 0; i < 3; i++) {
    if (pa[i] != pb[i]) return pa[i].compareTo(pb[i]);
  }
  final prea = RegExp(r'[a-z]').hasMatch(a);
  final preb = RegExp(r'[a-z]').hasMatch(b);
  if (prea != preb) return prea ? -1 : 1;
  return a.compareTo(b);
}

class ModelCatalog {
  ModelCatalog(this.packages, {this.lid});

  final Map<ModelDirection, ModelPackage> packages;
  final ModelFile? lid;

  factory ModelCatalog.parse(String modelsJson, {String? lidJson}) {
    final records = (jsonDecode(modelsJson) as Map)['data'] as List;
    final groups = <String, Map<String, Map<String, Object?>>>{};
    for (final raw in records) {
      final r = Map<String, Object?>.from(raw as Map);
      final from = r['fromLang'] as String?;
      final to = r['toLang'] as String?;
      final type = r['fileType'] as String?;
      final version = r['version'] as String?;
      final attachment = r['attachment'];
      if (from == null ||
          to == null ||
          type == null ||
          version == null ||
          attachment is! Map) {
        continue;
      }
      if ((r['filter_expression'] as String? ?? '').isNotEmpty) continue;
      groups.putIfAbsent('$from-$to|$version', () => {})[type] = r;
    }
    final best = <ModelDirection, ModelPackage>{};
    for (final entry in groups.entries) {
      final byType = entry.value;
      final complete =
          byType.containsKey('model') &&
          byType.containsKey('lex') &&
          (byType.containsKey('vocab') ||
              (byType.containsKey('srcvocab') &&
                  byType.containsKey('trgvocab')));
      if (!complete) continue;
      final sample = byType['model']!;
      final direction = ModelDirection(
        sample['fromLang'] as String,
        sample['toLang'] as String,
      );
      final version = sample['version'] as String;
      final current = best[direction];
      if (current != null &&
          compareModelVersions(current.version, version) >= 0) {
        continue;
      }
      final roles = byType.containsKey('vocab')
          ? ['model', 'lex', 'vocab']
          : ['model', 'lex', 'srcvocab', 'trgvocab'];
      best[direction] = ModelPackage(
        direction: direction,
        version: version,
        files: [for (final role in roles) _file(role, byType[role]!)],
      );
    }
    ModelFile? lid;
    if (lidJson != null) {
      final list = (jsonDecode(lidJson) as Map)['data'] as List;
      for (final raw in list) {
        final r = Map<String, Object?>.from(raw as Map);
        if (r['attachment'] is Map && (r['name'] as String?) == 'lid.176.ftz') {
          lid = _file('lid', r);
        }
      }
    }
    return ModelCatalog(best, lid: lid);
  }

  static ModelFile _file(String role, Map<String, Object?> r) {
    final a = Map<String, Object?>.from(r['attachment'] as Map);
    return ModelFile(
      role: role,
      name: a['filename'] as String,
      url: '$attachmentBaseUrl${a['location']}',
      sha256: a['hash'] as String,
      size: a['size'] as int,
    );
  }

  Set<String> get languages => {
    for (final d in packages.keys) ...[d.from, d.to],
  };

  ModelPackage? package(ModelDirection d) => packages[d];

  List<ModelDirection> chainFor(String from, String to) {
    if (from == to) return const [];
    if (from == 'en' || to == 'en') {
      final d = ModelDirection(from, to);
      return packages.containsKey(d) ? [d] : const [];
    }
    final a = ModelDirection(from, 'en');
    final b = ModelDirection('en', to);
    return packages.containsKey(a) && packages.containsKey(b)
        ? [a, b]
        : const [];
  }

  Set<String> get sources => {
    for (final d in packages.keys)
      if (d.to == 'en') d.from,
    if (packages.keys.any((d) => d.from == 'en')) 'en',
  };

  Set<String> targetsFor(String from) {
    return {
      for (final lang in languages)
        if (lang != from && chainFor(from, lang).isNotEmpty) lang,
    };
  }

  String toJsonString() => jsonEncode({
    'packages': [for (final p in packages.values) p.toJson()],
    if (lid != null) 'lid': lid!.toJson(),
  });

  static ModelCatalog fromSnapshot(String snapshot) {
    final j = jsonDecode(snapshot) as Map<String, Object?>;
    final packages = <ModelDirection, ModelPackage>{};
    for (final p in j['packages'] as List) {
      final pkg = ModelPackage.fromJson(Map<String, Object?>.from(p as Map));
      packages[pkg.direction] = pkg;
    }
    return ModelCatalog(
      packages,
      lid: j['lid'] == null
          ? null
          : ModelFile.fromJson(Map<String, Object?>.from(j['lid'] as Map)),
    );
  }
}
