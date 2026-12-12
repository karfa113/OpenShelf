import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../models/book_metadata.dart';
import 'metadata_adapter.dart';

/// Google Books API adapter.
///
/// Docs: https://developers.google.com/books/docs/v1/using
class GoogleBooksAdapter extends MetadataAdapter {
  static const _host = 'www.googleapis.com';
  static const _userAgent = 'OpenShelf/1.0 (Flutter; ISBN lookup)';

  @override
  String get name => 'Google Books';

  @override
  int get priority => 10;

  @override
  Future<BookMetadata?> fetch(String isbn13, {String? googleBooksKey}) async {
    final params = <String, String>{'q': 'isbn:$isbn13'};
    if (googleBooksKey != null && googleBooksKey.trim().isNotEmpty) {
      params['key'] = googleBooksKey.trim();
    }

    final uri = Uri.https(_host, '/books/v1/volumes', params);
    final http.Response response;
    try {
      response = await http
          .get(uri, headers: {'User-Agent': _userAgent})
          .timeout(const Duration(seconds: 12));
    } on TimeoutException {
      throw MetadataAdapterException('Google Books timed out.');
    } catch (error) {
      throw MetadataAdapterException('Google Books request failed: $error');
    }

    if (response.statusCode == 429) {
      throw MetadataAdapterException(
        'Google Books rate limit reached. Add a Google Books API key '
        '(--dart-define=GOOGLE_BOOKS_API_KEY=...) for a higher quota.',
      );
    }
    if (response.statusCode != 200) {
      throw MetadataAdapterException(
        'Google Books returned HTTP ${response.statusCode}.',
      );
    }

    final Map<String, dynamic> body;
    try {
      body = jsonDecode(response.body) as Map<String, dynamic>;
    } catch (_) {
      throw MetadataAdapterException('Google Books returned invalid JSON.');
    }

    final items = body['items'] as List<dynamic>?;
    if (items == null || items.isEmpty) return null;

    final info = _findMatchingVolume(items, isbn13);
    if (info == null) return null;

    final authors = _uniqueStrings(info['authors'] as List<dynamic>?);
    final categories = _uniqueCategories(info['categories'] as List<dynamic>?);

    return BookMetadata(
      title: (info['title'] as String? ?? '').trim(),
      authors: authors,
      pageCount: (info['pageCount'] as num?)?.toInt(),
      publisher: (info['publisher'] as String? ?? '').trim(),
      genre: categories,
    );
  }

  Map<String, dynamic>? _findMatchingVolume(
    List<dynamic> items,
    String isbn13,
  ) {
    for (final item in items) {
      if (item is! Map<String, dynamic>) continue;
      final info = item['volumeInfo'] as Map<String, dynamic>?;
      if (info == null) continue;
      final identifiers = info['industryIdentifiers'] as List<dynamic>? ?? [];
      for (final identifier in identifiers) {
        if (identifier is! Map<String, dynamic>) continue;
        final value = (identifier['identifier'] as String? ?? '').trim();
        if (value.isEmpty) continue;
        if (_normalizeIdentifier(value) == isbn13) return info;
      }
    }
    return null;
  }

  String _normalizeIdentifier(String value) =>
      value.replaceAll(RegExp(r'[^0-9Xx]'), '').toUpperCase();

  List<String> _uniqueStrings(List<dynamic>? raw) {
    final seen = <String>{};
    final result = <String>[];
    for (final entry in raw ?? const []) {
      final value = entry.toString().trim();
      if (value.isEmpty) continue;
      if (seen.add(value.toLowerCase())) result.add(value);
    }
    return result;
  }

  List<String> _uniqueCategories(List<dynamic>? raw) {
    final seen = <String>{};
    final result = <String>[];
    for (final entry in raw ?? const []) {
      for (final part in entry.toString().split('/')) {
        final value = part.trim();
        if (value.isEmpty) continue;
        if (seen.add(value.toLowerCase())) result.add(value);
      }
    }
    return result;
  }
}
