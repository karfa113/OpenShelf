import 'package:flutter_test/flutter_test.dart';
import 'package:library_manual/services/isbn_utils.dart';

void main() {
  group('IsbnUtils', () {
    test('accepts a valid ISBN-13 and normalises decoration', () {
      expect(IsbnUtils.normalize('978-0-306-40615-7'), '9780306406157');
      expect(IsbnUtils.isValid('978-0-306-40615-7'), true);
      expect(IsbnUtils.isValid13('9780306406157'), true);
    });

    test('rejects a bad ISBN-13 checksum', () {
      expect(IsbnUtils.isValid13('9780306406158'), false);
      expect(
        IsbnUtils.validationError('9780306406158'),
        'Invalid ISBN-13 checksum.',
      );
    });

    test('rejects non-Bookland EAN-13 prefixes', () {
      expect(IsbnUtils.isValid13('9770306406157'), false);
      expect(
        IsbnUtils.validationError('9770306406157'),
        'ISBN-13 must start with 978 or 979.',
      );
    });

    test('accepts a valid ISBN-10 with an X check digit', () {
      // 0-8044-2957-X is a well-known valid ISBN-10.
      expect(IsbnUtils.isValid10('080442957X'), true);
      expect(IsbnUtils.toIsbn13('0-8044-2957-X'), '9780804429573');
    });

    test('converts ISBN-10 to ISBN-13', () {
      expect(IsbnUtils.isValid10('0306406152'), true);
      expect(IsbnUtils.toIsbn13('0306406152'), '9780306406157');
    });

    test('rejects invalid ISBN-10 checksums', () {
      expect(IsbnUtils.isValid10('0306406153'), false);
      expect(IsbnUtils.toIsbn13('0306406153'), isNull);
    });

    test('validates empty and wrong-length input', () {
      expect(IsbnUtils.validationError(''), 'Enter an ISBN.');
      expect(
        IsbnUtils.validationError('12345'),
        'ISBN must be 10 or 13 digits.',
      );
    });
  });
}
