const languageNames = <String, String>{
  'af': 'Afrikaans',
  'ar': 'العربية',
  'az': 'Azərbaycanca',
  'be': 'Беларуская',
  'bg': 'Български',
  'bn': 'বাংলা',
  'bs': 'Bosanski',
  'ca': 'Català',
  'cs': 'Čeština',
  'da': 'Dansk',
  'de': 'Deutsch',
  'el': 'Ελληνικά',
  'en': 'English',
  'es': 'Español',
  'et': 'Eesti',
  'eu': 'Euskara',
  'fa': 'فارسی',
  'fi': 'Suomi',
  'fr': 'Français',
  'gl': 'Galego',
  'gu': 'ગુજરાતી',
  'he': 'עברית',
  'hi': 'हिन्दी',
  'hr': 'Hrvatski',
  'hu': 'Magyar',
  'id': 'Bahasa Indonesia',
  'is': 'Íslenska',
  'it': 'Italiano',
  'ja': '日本語',
  'kn': 'ಕನ್ನಡ',
  'ko': '한국어',
  'lt': 'Lietuvių',
  'lv': 'Latviešu',
  'ml': 'മലയാളം',
  'mr': 'मराठी',
  'ms': 'Bahasa Melayu',
  'mt': 'Malti',
  'nb': 'Norsk bokmål',
  'nl': 'Nederlands',
  'nn': 'Norsk nynorsk',
  'pl': 'Polski',
  'pt': 'Português',
  'ro': 'Română',
  'ru': 'Русский',
  'sk': 'Slovenčina',
  'sl': 'Slovenščina',
  'sq': 'Shqip',
  'sr': 'Српски',
  'sv': 'Svenska',
  'ta': 'தமிழ்',
  'te': 'తెలుగు',
  'th': 'ไทย',
  'tl': 'Tagalog',
  'tr': 'Türkçe',
  'ug': 'ئۇيغۇرچە',
  'uk': 'Українська',
  'ur': 'اردو',
  'vi': 'Tiếng Việt',
  'zh-Hans': '简体中文',
  'zh-Hant': '繁體中文',
};

String languageName(String code) => languageNames[code] ?? code;

String? modelLanguageFromIdentifier(String label) {
  switch (label) {
    case 'no':
      return 'nb';
    case 'iw':
      return 'he';
    case 'zh':
    case 'yue':
    case 'wuu':
      return 'zh-Hans';
    default:
      return label;
  }
}

String modelLanguageFromLocale(
  String languageCode, {
  String? scriptCode,
  String? countryCode,
}) {
  switch (languageCode) {
    case 'zh':
      final traditional =
          scriptCode == 'Hant' ||
          (scriptCode == null && {'TW', 'HK', 'MO'}.contains(countryCode));
      return traditional ? 'zh-Hant' : 'zh-Hans';
    case 'no':
      return 'nb';
    case 'iw':
      return 'he';
    case 'in':
      return 'id';
    case 'fil':
      return 'tl';
    default:
      return languageCode;
  }
}

String identifierLanguage(String modelLanguage) =>
    modelLanguage.startsWith('zh') ? 'zh' : modelLanguage;
