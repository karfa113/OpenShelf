import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:library_manual/services/metadata/publisher_catalogue_adapter.dart';

void main() {
  Future<String> Function(String) loaderFor(Map<String, String> files) =>
      (path) async {
        final contents = files[path];
        if (contents == null) throw Exception('missing asset $path');
        return contents;
      };

  String catalogue(List<Map<String, Object?>> books) =>
      jsonEncode({'books': books});

  test('finds a book by ISBN and maps every field', () async {
    final adapter = PublisherCatalogueAdapter(
      assetPaths: const ['a.json'],
      loadAsset: loaderFor({
        'a.json': catalogue([
          {
            'isbn': '9788172153571',
            'title': '1947',
            'author': 'Krishna Basu',
            'publisher': 'Ananda Publishers',
            'pages': 74,
            'genres': ['Netaji O Netaji Prasanga'],
          },
        ]),
      }),
    );

    final book = await adapter.fetch('9788172153571');

    expect(book, isNotNull);
    expect(book!.title, '1947');
    expect(book.authors, ['Krishna Basu']);
    expect(book.publisher, 'Ananda Publishers');
    expect(book.pageCount, 74);
    expect(book.genre, ['Netaji O Netaji Prasanga']);
  });

  test('matches the ISBN-13 form of a catalogue ISBN-10', () async {
    final adapter = PublisherCatalogueAdapter(
      assetPaths: const ['a.json'],
      loadAsset: loaderFor({
        'a.json': catalogue([
          {'isbn': '0306406152', 'title': 'Dune'},
        ]),
      }),
    );

    final book = await adapter.fetch('9780306406157');
    expect(book?.title, 'Dune');
  });

  test('returns null when the ISBN is not in any catalogue', () async {
    final adapter = PublisherCatalogueAdapter(
      assetPaths: const ['a.json'],
      loadAsset: loaderFor({
        'a.json': catalogue([
          {'isbn': '9788172153571', 'title': '1947'},
        ]),
      }),
    );

    expect(await adapter.fetch('9780306406157'), isNull);
  });

  test('earlier catalogues win over later ones', () async {
    final adapter = PublisherCatalogueAdapter(
      assetPaths: const ['first.json', 'second.json'],
      loadAsset: loaderFor({
        'first.json': catalogue([
          {'isbn': '9788172153571', 'title': 'First'},
        ]),
        'second.json': catalogue([
          {'isbn': '9788172153571', 'title': 'Second'},
        ]),
      }),
    );

    expect((await adapter.fetch('9788172153571'))?.title, 'First');
  });

  test('accepts a bare list and skips entries without an ISBN', () async {
    final adapter = PublisherCatalogueAdapter(
      assetPaths: const ['a.json'],
      loadAsset: loaderFor({
        'a.json': jsonEncode([
          {'isbn': null, 'title': 'No ISBN'},
          {'isbn': '9788172153571', 'title': 'With ISBN'},
        ]),
      }),
    );

    expect((await adapter.fetch('9788172153571'))?.title, 'With ISBN');
  });

  test('preserves Bengali text and de-duplicates genres', () async {
    final adapter = PublisherCatalogueAdapter(
      assetPaths: const ['a.json'],
      loadAsset: loaderFor({
        'a.json': catalogue([
          {
            'isbn': '9788172153571',
            'title': 'পথের পাঁচালী',
            'author': 'বিভূতিভূষণ বন্দ্যোপাধ্যায়',
            'publisher': 'আনন্দ পাবলিশার্স',
            'pages': null,
            'genres': ['উপন্যাস', 'উপন্যাস', ' '],
          },
        ]),
      }),
    );

    final book = await adapter.fetch('9788172153571');
    expect(book?.title, 'পথের পাঁচালী');
    expect(book?.authors, ['বিভূতিভূষণ বন্দ্যোপাধ্যায়']);
    expect(book?.publisher, 'আনন্দ পাবলিশার্স');
    expect(book?.pageCount, isNull);
    expect(book?.genre, ['উপন্যাস']);
  });

  test('reports a missing catalogue as an adapter error', () async {
    final adapter = PublisherCatalogueAdapter(
      assetPaths: const ['missing.json'],
      loadAsset: loaderFor(const {}),
    );

    await expectLater(
      adapter.fetch('9788172153571'),
      throwsA(isA<Exception>()),
    );
  });
}
