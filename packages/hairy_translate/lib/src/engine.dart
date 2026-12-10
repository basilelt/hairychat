class EngineException implements Exception {
  EngineException(this.message);
  final String message;

  @override
  String toString() => 'EngineException: $message';
}

class LanguageGuess {
  const LanguageGuess(this.code, this.probability);
  final String code;
  final double probability;
}

class EngineModel {
  const EngineModel({
    required this.key,
    required this.directory,
    required this.configYaml,
  });

  final String key;
  final String directory;
  final String configYaml;
}

abstract class TranslationEngine {
  Future<String> version();
  Future<void> loadLanguageIdentifier(String path);
  Future<List<LanguageGuess>> detect(String text, {int k = 3});
  Future<List<String>> translate(
    List<EngineModel> chain,
    List<String> texts, {
    bool html = false,
  });
  Future<void> unloadModels();
  Future<void> dispose();
}
