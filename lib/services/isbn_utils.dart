/// ISBN normalisation and checksum validation.
///
/// The scanner returns EAN-13 values. Bookland EAN-13 codes (ISBN-13) always
/// start with 978 or 979, so both the prefix and the checksum are validated.
class IsbnUtils {
  IsbnUtils._();

  /// Strips spaces, hyphens and any other decoration, and upper-cases the
  /// ISBN-10 check character `X` when present.
  static String normalize(String raw) =>
      raw.replaceAll(RegExp(r'[^0-9Xx]'), '').toUpperCase();

  /// True for a valid ISBN-10 or ISBN-13.
  static bool isValid(String raw) {
    final digits = normalize(raw);
    if (digits.length == 13) return isValid13(digits);
    if (digits.length == 10) return isValid10(digits);
    return false;
  }

  /// True only for a valid Bookland ISBN-13 (978/979 prefix + checksum).
  static bool isValid13(String raw) {
    final digits = normalize(raw);
    if (digits.length != 13) return false;
    if (!digits.startsWith('978') && !digits.startsWith('979')) {
      return false;
    }
    return _checkDigit13(digits) == digits[12];
  }

  /// True for a valid ISBN-10, including the optional `X` check character.
  static bool isValid10(String raw) {
    final digits = normalize(raw);
    if (digits.length != 10) return false;
    var sum = 0;
    for (var i = 0; i < 10; i++) {
      final char = digits[i];
      final value = char == 'X' ? 10 : int.tryParse(char);
      if (value == null) return false;
      // An `X` is only valid as the final check character.
      if (char == 'X' && i != 9) return false;
      sum += value * (10 - i);
    }
    return sum % 11 == 0;
  }

  /// Converts a valid ISBN-10 or ISBN-13 to a canonical ISBN-13.
  /// Returns null when [raw] is not a valid ISBN-10/ISBN-13.
  static String? toIsbn13(String raw) {
    final digits = normalize(raw);
    if (digits.length == 13) {
      return isValid13(digits) ? digits : null;
    }
    if (digits.length != 10 || !isValid10(digits)) return null;

    final body = '978${digits.substring(0, 9)}';
    return '$body${_checkDigit13(body)}';
  }

  /// Human-readable validation message, or null when valid.
  static String? validationError(String raw) {
    if (raw.trim().isEmpty) return 'Enter an ISBN.';
    final digits = normalize(raw);
    if (digits.length == 13) {
      if (!digits.startsWith('978') && !digits.startsWith('979')) {
        return 'ISBN-13 must start with 978 or 979.';
      }
      if (!isValid13(digits)) return 'Invalid ISBN-13 checksum.';
      return null;
    }
    if (digits.length == 10) {
      return isValid10(digits) ? null : 'Invalid ISBN-10 checksum.';
    }
    return 'ISBN must be 10 or 13 digits.';
  }

  static String _checkDigit13(String twelveDigits) {
    var sum = 0;
    for (var i = 0; i < 12; i++) {
      final digit = int.parse(twelveDigits[i]);
      sum += digit * (i.isEven ? 1 : 3);
    }
    return ((10 - (sum % 10)) % 10).toString();
  }
}
