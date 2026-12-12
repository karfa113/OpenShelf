import 'package:flutter_test/flutter_test.dart';
import 'package:library_manual/models/book_metadata.dart';
import 'package:library_manual/services/metadata/metadata_merger.dart';

void main() {
  const merger = MetadataMerger();
  final fetchedAt = DateTime(2026, 1, 1);

  test('missing values stay empty and are not invented', () {
    final result = merger.merge(
      isbn: '9780306406157',
      contributions: const [
        ProviderContribution(
          source: 'Source A',
          priority: 10,
          metadata: BookMetadata(title: 'Dune'),
        ),
      ],
      providers: const [],
      fetchedAt: fetchedAt,
    );

    expect(result.metadata.title, 'Dune');
    expect(result.metadata.authors, isEmpty);
    expect(result.metadata.pageCount, isNull);
    expect(result.metadata.publisher, isNull);
    expect(result.metadata.genre, isEmpty);
  });

  test('lower priority wins conflicts and flags them', () {
    final result = merger.merge(
      isbn: '9780306406157',
      contributions: const [
        ProviderContribution(
          source: 'Source B',
          priority: 20,
          metadata: BookMetadata(title: 'Dune Messiah', pageCount: 300),
        ),
        ProviderContribution(
          source: 'Source A',
          priority: 10,
          metadata: BookMetadata(title: 'Dune', pageCount: 412),
        ),
      ],
      providers: const [],
      fetchedAt: fetchedAt,
    );

    expect(result.metadata.title, 'Dune');
    expect(result.metadata.pageCount, 412);
    expect(result.provenance[BookField.title]!.hasConflict, true);
    expect(result.provenance[BookField.pageCount]!.hasConflict, true);
  });

  test('publisher catalogues win over general databases', () {
    final result = merger.merge(
      isbn: '9780306406157',
      contributions: const [
        ProviderContribution(
          source: 'Google Books',
          priority: 10,
          metadata: BookMetadata(publisher: 'Wrong Publisher'),
        ),
        ProviderContribution(
          source: 'Publisher Catalogue',
          priority: 100,
          isPublisherCatalogue: true,
          metadata: BookMetadata(publisher: 'Right Publisher'),
        ),
      ],
      providers: const [],
      fetchedAt: fetchedAt,
    );

    expect(result.metadata.publisher, 'Right Publisher');
  });

  test('authors and genres are merged and de-duplicated', () {
    final result = merger.merge(
      isbn: '9780306406157',
      contributions: const [
        ProviderContribution(
          source: 'Source A',
          priority: 10,
          metadata: BookMetadata(
            authors: ['Frank Herbert', 'Frank Herbert'],
            genre: ['Science Fiction', 'Classics'],
          ),
        ),
        ProviderContribution(
          source: 'Source B',
          priority: 20,
          metadata: BookMetadata(
            authors: ['Frank Herbert', 'Brian Herbert'],
            genre: ['Science Fiction', 'Space Opera'],
          ),
        ),
      ],
      providers: const [],
      fetchedAt: fetchedAt,
    );

    expect(result.metadata.authors, ['Frank Herbert', 'Brian Herbert']);
    expect(result.metadata.genre, [
      'Science Fiction',
      'Classics',
      'Space Opera',
    ]);
  });

  test('preserves Bengali Unicode through metadata JSON', () {
    const metadata = BookMetadata(
      title: 'পথের পাঁচালী',
      authors: ['বিভূতিভূষণ বন্দ্যোপাধ্যায়'],
      pageCount: 360,
      publisher: 'আনন্দ পাবলিশার্স',
      genre: ['উপন্যাস'],
    );

    final round = BookMetadata.fromJson(metadata.toJson());
    expect(round.title, 'পথের পাঁচালী');
    expect(round.authors, ['বিভূতিভূষণ বন্দ্যোপাধ্যায়']);
    expect(round.publisher, 'আনন্দ পাবলিশার্স');
    expect(round.genre, ['উপন্যাস']);
  });

  test('lookup result survives the cache JSON round-trip', () {
    final result = merger.merge(
      isbn: '9780306406157',
      contributions: const [
        ProviderContribution(
          source: 'Source A',
          priority: 10,
          metadata: BookMetadata(
            title: 'Dune',
            authors: ['Frank Herbert'],
            pageCount: 412,
          ),
        ),
      ],
      providers: const [
        MetadataProviderStatus(
          provider: 'Source A',
          reachable: true,
          found: true,
        ),
      ],
      fetchedAt: fetchedAt,
    );

    final round = MetadataLookupResult.fromJson(result.toJson());
    expect(round.isbn, result.isbn);
    expect(round.metadata.title, 'Dune');
    expect(round.metadata.authors, ['Frank Herbert']);
    expect(round.provenance[BookField.title]!.selectedSource, 'Source A');
    expect(round.providers.single.provider, 'Source A');
    expect(round.fetchedAt, fetchedAt);
  });
}
