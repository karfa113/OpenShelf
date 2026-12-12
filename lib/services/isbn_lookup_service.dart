import '../models/book_metadata.dart';
import 'isbn_utils.dart';
import 'lookup_settings.dart';
import 'metadata/google_books_adapter.dart';
import 'metadata/metadata_adapter.dart';
import 'metadata/metadata_cache.dart';
import 'metadata/metadata_merger.dart';
import 'metadata/open_library_adapter.dart';
import 'metadata/publisher_catalogue_adapter.dart';

/// Raised when an ISBN lookup cannot produce usable metadata.
class IsbnLookupException implements Exception {
  final String message;
  IsbnLookupException(this.message);

  @override
  String toString() => message;
}

class _AdapterOutcome {
  final MetadataAdapter adapter;
  final BookMetadata? book;
  final String? error;

  const _AdapterOutcome({
    required this.adapter,
    required this.book,
    this.error,
  });
}

/// Coordinates ISBN lookup across all configured adapters.
///
/// Adapters are queried concurrently. One failing provider never prevents a
/// successful provider from filling the form — the failure is reported in
/// [MetadataLookupResult.providers] as partial metadata.
class IsbnLookupService {
  final List<MetadataAdapter> _adapters;
  final MetadataCache _cache;
  final MetadataMerger _merger;

  IsbnLookupService({
    List<MetadataAdapter>? adapters,
    MetadataCache? cache,
    MetadataMerger? merger,
  }) : _adapters =
           adapters ??
           [
             GoogleBooksAdapter(),
             OpenLibraryAdapter(),
             PublisherCatalogueAdapter(),
           ],
       _cache = cache ?? MetadataCache(),
       _merger = merger ?? const MetadataMerger();

  static String normalize(String raw) => IsbnUtils.normalize(raw);

  static bool isValid(String raw) => IsbnUtils.isValid(raw);

  static String? toIsbn13(String raw) => IsbnUtils.toIsbn13(raw);

  static String? validationError(String raw) => IsbnUtils.validationError(raw);

  /// Looks up metadata for an ISBN-10 or ISBN-13.
  ///
  /// Pass [forceRefresh] to bypass the cache. [googleApiKey] overrides the
  /// environment/settings key (useful for tests or a future settings screen).
  Future<MetadataLookupResult> lookup(
    String rawIsbn, {
    bool forceRefresh = false,
    String? googleApiKey,
  }) async {
    final isbn13 = IsbnUtils.toIsbn13(rawIsbn);
    if (isbn13 == null) {
      throw IsbnLookupException(
        IsbnUtils.validationError(rawIsbn) ?? 'Enter a valid ISBN.',
      );
    }

    if (!forceRefresh) {
      final cached = await _cache.read(isbn13);
      if (cached != null) return cached;
    }

    final key = googleApiKey ?? await LookupSettings.getGoogleBooksKey();

    // Query the primary providers concurrently. Each adapter catches its own
    // failure so a slow/failing provider cannot block the rest.
    final primary = _adapters.where((adapter) => !adapter.isFallback).toList();
    final fallbacks = _adapters.where((adapter) => adapter.isFallback).toList();

    var outcomes = await Future.wait(
      primary.map((adapter) => _runAdapter(adapter, isbn13, key)),
    );

    // Fallbacks (e.g. the bundled publisher catalogues) are only consulted
    // when no API returned metadata for this ISBN.
    final hasHit = outcomes.any(
      (outcome) => outcome.book != null && !outcome.book!.isEmpty,
    );
    if (!hasHit && fallbacks.isNotEmpty) {
      final fallbackOutcomes = await Future.wait(
        fallbacks.map((adapter) => _runAdapter(adapter, isbn13, key)),
      );
      outcomes = [...outcomes, ...fallbackOutcomes];
    }

    final providers = outcomes
        .map(
          (outcome) => MetadataProviderStatus(
            provider: outcome.adapter.name,
            reachable: outcome.error == null,
            found: outcome.book != null,
            error: outcome.error,
          ),
        )
        .toList();

    final hits = <ProviderContribution>[];
    for (final outcome in outcomes) {
      final book = outcome.book;
      if (book == null || book.isEmpty) continue;
      hits.add(
        ProviderContribution(
          source: outcome.adapter.name,
          priority: outcome.adapter.priority,
          isPublisherCatalogue: outcome.adapter.isPublisherCatalogue,
          metadata: book,
        ),
      );
    }

    if (hits.isEmpty) {
      throw IsbnLookupException(_emptyResultMessage(isbn13, outcomes));
    }

    final result = _merger.merge(
      isbn: isbn13,
      contributions: hits,
      providers: providers,
      fetchedAt: DateTime.now(),
    );
    await _cache.write(result);
    return result;
  }

  Future<_AdapterOutcome> _runAdapter(
    MetadataAdapter adapter,
    String isbn13,
    String? googleApiKey,
  ) async {
    try {
      final book = await adapter.fetch(isbn13, googleBooksKey: googleApiKey);
      return _AdapterOutcome(adapter: adapter, book: book);
    } on MetadataAdapterException catch (error) {
      return _AdapterOutcome(
        adapter: adapter,
        book: null,
        error: error.message,
      );
    } catch (error) {
      return _AdapterOutcome(
        adapter: adapter,
        book: null,
        error: 'Unexpected provider error: $error',
      );
    }
  }

  String _emptyResultMessage(String isbn13, List<_AdapterOutcome> outcomes) {
    final errors = outcomes.where((outcome) => outcome.error != null).toList();
    final reachable = outcomes.where((outcome) => outcome.error == null).length;

    if (reachable == 0 && errors.isNotEmpty) {
      final detail = errors
          .map((outcome) => '${outcome.adapter.name}: ${outcome.error}')
          .join(' · ');
      return 'Could not reach book metadata services. $detail';
    }

    if (errors.isNotEmpty) {
      final detail = errors
          .map((outcome) => '${outcome.adapter.name}: ${outcome.error}')
          .join(' · ');
      return 'No book found for ISBN $isbn13. Some sources were unavailable. '
          '$detail';
    }

    return 'No book found for ISBN $isbn13.';
  }
}
