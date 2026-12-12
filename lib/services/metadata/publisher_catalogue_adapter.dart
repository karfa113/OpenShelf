import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../models/book_metadata.dart';
import '../isbn_utils.dart';
import 'catalogue_store.dart';
import 'metadata_adapter.dart';

/// Searches bundled publisher catalogue snapshots by ISBN.
///
/// The JSON files are the output of the `boichitro-daily-crawler` project in
/// this repository (Ananda, Patrabharati, Patrapath and the aggregated
/// Boichitro catalogue). They are bundled as assets so the lookup works
/// offline and on every platform.
///
/// This adapter is a fallback: [IsbnLookupService] only runs it when the
/// online APIs produced no metadata for the ISBN.
class PublisherCatalogueAdapter extends MetadataAdapter {
  /// Searched in order; the first catalogue containing an ISBN wins. The
  /// aggregated Boichitro catalogue is intentionally last.
  static const List<String> defaultAssetPaths = CatalogueStore.defaultAssetPaths;

  /// Shared across adapter instances so the ~8 MB of JSON is parsed only once
  /// per app run, not on every ISBN lookup.
  static final Map<String, Future<Map<String, BookMetadata>>> _sharedIndexes =
      {};

  final List<String> assetPaths;
  late final Future<String> Function(String assetPath) _loadAsset;
  late final bool _shareIndex;

  /// Built lazily on the first lookup (non-shared configurations only).
  Map<String, BookMetadata>? _index;

  PublisherCatalogueAdapter({
    List<String>? assetPaths,
    Future<String> Function(String assetPath)? loadAsset,
    CatalogueStore? store,
  }) : assetPaths = assetPaths ?? CatalogueStore.defaultAssetPaths {
    _shareIndex = loadAsset == null && store == null && assetPaths == null;
    _loadAsset = _shareIndex
        ? CatalogueStore().load
        : loadAsset ?? (store ?? CatalogueStore()).load;
  }

  @override
  String get name => 'Publisher Catalogue';

  /// Publisher catalogues are authoritative for their own books, so the
  /// merger may prefer them even though APIs are queried first.
  @override
  int get priority => 100;

  @override
  bool get isPublisherCatalogue => true;

  @override
  bool get isFallback => true;

  @override
  Future<BookMetadata?> fetch(String isbn13, {String? googleBooksKey}) async {
    try {
      final index = await _getIndex();
      return index[IsbnUtils.normalize(isbn13)];
    } on MetadataAdapterException {
      rethrow;
    } catch (error) {
      throw MetadataAdapterException(
        'Publisher catalogue lookup failed: $error',
      );
    }
  }

  Future<Map<String, BookMetadata>> _getIndex() async {
    if (!_shareIndex) return _index ??= await _buildIndex();

    final key = assetPaths.join('|');
    final shared = _sharedIndexes[key];
    if (shared != null) return shared;

    final future = _buildIndex();
    _sharedIndexes[key] = future;
    try {
      return await future;
    } catch (_) {
      _sharedIndexes.remove(key);
      rethrow;
    }
  }

  Future<Map<String, BookMetadata>> _buildIndex() async {
    final rawCatalogues = <String>[];
    for (final path in assetPaths) {
      try {
        rawCatalogues.add(await _loadAsset(path));
      } catch (error) {
        throw MetadataAdapterException(
          'Could not load publisher catalogue $path: $error',
        );
      }
    }

    final catalogues = await compute(_decodeCatalogues, rawCatalogues);

    final index = <String, BookMetadata>{};
    for (final books in catalogues) {
      for (final book in books) {
        final isbn = IsbnUtils.normalize(book['isbn']?.toString() ?? '');
        if (isbn.isEmpty) continue;

        final metadata = _metadataFrom(book);
        if (metadata.isEmpty) continue;

        // First catalogue wins, mirroring lookup.py's search order.
        index.putIfAbsent(isbn, () => metadata);
        if (isbn.length == 10) {
          final isbn13 = IsbnUtils.toIsbn13(isbn);
          if (isbn13 != null) index.putIfAbsent(isbn13, () => metadata);
        }
      }
    }
    return index;
  }

  BookMetadata _metadataFrom(Map<String, dynamic> book) {
    final author = (book['author'] as String? ?? '').trim();
    final publisher = (book['publisher'] as String? ?? '').trim();
    final genres = <String>[];
    for (final entry in book['genres'] as List<dynamic>? ?? const []) {
      final value = entry.toString().trim();
      if (value.isNotEmpty && !genres.contains(value)) genres.add(value);
    }

    return BookMetadata(
      title: (book['title'] as String? ?? '').trim(),
      authors: author.isEmpty ? const [] : [author],
      pageCount: (book['pages'] as num?)?.toInt(),
      publisher: publisher.isEmpty ? null : publisher,
      genre: genres,
    );
  }
}

/// Decodes every catalogue in a background isolate.
///
/// Accepts both the crawler's `{"books": [...]}` wrapper and a bare list.
List<List<Map<String, dynamic>>> _decodeCatalogues(List<String> rawCatalogues) {
  final result = <List<Map<String, dynamic>>>[];
  for (final raw in rawCatalogues) {
    final decoded = jsonDecode(raw);
    final books = decoded is Map<String, dynamic> ? decoded['books'] : decoded;
    if (books is! List) {
      result.add(const []);
      continue;
    }
    result.add(
      books.whereType<Map<String, dynamic>>().toList(growable: false),
    );
  }
  return result;
}
