import 'package:flutter_test/flutter_test.dart';
import 'package:library_manual/models/book_metadata.dart';
import 'package:library_manual/services/isbn_lookup_service.dart';
import 'package:library_manual/services/metadata/metadata_adapter.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAdapter extends MetadataAdapter {
  @override
  final String name;
  @override
  int get priority => 10;
  @override
  final bool isFallback;

  final BookMetadata? book;
  int calls = 0;

  _FakeAdapter({
    required this.name,
    this.isFallback = false,
    this.book,
  });

  @override
  Future<BookMetadata?> fetch(String isbn13, {String? googleBooksKey}) async {
    calls++;
    return book;
  }
}

void main() {
  const isbn = '9780306406157';

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('runs the fallback only when the APIs return nothing', () async {
    final api = _FakeAdapter(name: 'API');
    final fallback = _FakeAdapter(
      name: 'Catalogue',
      isFallback: true,
      book: const BookMetadata(title: 'Fallback title'),
    );
    final service = IsbnLookupService(adapters: [api, fallback]);

    final result = await service.lookup(isbn);

    expect(result.metadata.title, 'Fallback title');
    expect(api.calls, 1);
    expect(fallback.calls, 1);
  });

  test('does not run the fallback when an API finds the book', () async {
    final api = _FakeAdapter(
      name: 'API',
      book: const BookMetadata(title: 'API title'),
    );
    final fallback = _FakeAdapter(
      name: 'Catalogue',
      isFallback: true,
      book: const BookMetadata(title: 'Fallback title'),
    );
    final service = IsbnLookupService(adapters: [api, fallback]);

    final result = await service.lookup(isbn);

    expect(result.metadata.title, 'API title');
    expect(fallback.calls, 0);
  });

  test('throws a readable error when nothing is found', () async {
    final service = IsbnLookupService(
      adapters: [
        _FakeAdapter(name: 'API'),
        _FakeAdapter(name: 'Catalogue', isFallback: true),
      ],
    );

    await expectLater(
      service.lookup(isbn),
      throwsA(
        isA<IsbnLookupException>().having(
          (error) => error.message,
          'message',
          contains('No book found'),
        ),
      ),
    );
  });
}
