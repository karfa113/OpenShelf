import 'package:shared_preferences/shared_preferences.dart';

class LookupSettings {
  static const _kGoogleBooksKey = 'googleBooksApiKey';

  /// Set at build/run time:
  /// `flutter run --dart-define=GOOGLE_BOOKS_API_KEY=your-key`
  ///
  /// The key is optional — Google Books allows anonymous requests with a lower
  /// quota. A key is recommended for production.
  static const _envGoogleBooksKey = String.fromEnvironment(
    'GOOGLE_BOOKS_API_KEY',
  );

  static String? get environmentGoogleBooksKey {
    final value = _envGoogleBooksKey.trim();
    return value.isEmpty ? null : value;
  }

  /// Resolves the Google Books key with environment configuration taking
  /// precedence over a value stored in app settings.
  static Future<String?> getGoogleBooksKey() async {
    final envKey = environmentGoogleBooksKey;
    if (envKey != null) return envKey;

    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getString(_kGoogleBooksKey)?.trim();
    return (value == null || value.isEmpty) ? null : value;
  }

  static Future<void> setGoogleBooksKey(String? key) async {
    final prefs = await SharedPreferences.getInstance();
    final clean = key?.trim() ?? '';
    if (clean.isEmpty) {
      await prefs.remove(_kGoogleBooksKey);
    } else {
      await prefs.setString(_kGoogleBooksKey, clean);
    }
  }
}
