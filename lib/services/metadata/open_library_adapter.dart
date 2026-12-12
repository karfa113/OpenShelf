import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../models/book_metadata.dart';
import 'metadata_adapter.dart';

/// Open Library Books API adapter.
///
/// Docs: https://openlibrary.org/dev/docs/api/books
class OpenLibraryAdapter extends MetadataAdapter {
  static const _host = 'openlibrary.org';
  static const _userAgent = 'OpenShelf/1.0 (Flutter; ISBN lookup)';

  @override
  String get name => 'Open Library';

  @override
  int get priority => 20;

  @override
  Future<BookMetadata?> fetch(String isbn13, {String? googleBooksKey}) async {
    final uri = Uri.https(_host, '/api/books', {
      'bibkeys': 'ISBN:$isbn13',
      'format': 'json',
      'jscmd': 'data',
    });

    final http.Response response;
    try {
      response = await http
          .get(uri, headers: {'User-Agent': _userAgent})
          .timeout(const Duration(seconds: 12));
    } on TimeoutException {
      throw MetadataAdapterException('Open Library timed out.');
    } catch (error) {
      throw MetadataAdapterException('Open Library request failed: $error');
    }

    if (response.statusCode == 429) {
      throw MetadataAdapterException('Open Library rate limit reached.');
    }
    if (response.statusCode != 200) {
      throw MetadataAdapterException(
        'Open Library returned HTTP ${response.statusCode}.',
      );
    }

    final Map<String, dynamic> body;
    try {
      body = jsonDecode(response.body) as Map<String, dynamic>;
    } catch (_) {
      throw MetadataAdapterException('Open Library returned invalid JSON.');
    }

    final entry = body['ISBN:$isbn13'] as Map<String, dynamic>?;
    if (entry == null) return null;

    final authors = _uniqueNames(entry['authors'] as List<dynamic>?);
    final publishers = _uniqueNames(entry['publishers'] as List<dynamic>?);
    final subjects = _uniqueNames(
      entry['subjects'] as List<dynamic>?,
      limit: 10,
    );

    return BookMetadata(
      title: (entry['title'] as String? ?? '').trim(),
      authors: authors,
      pageCount: (entry['number_of_pages'] as num?)?.toInt(),
      publisher: publishers.isEmpty ? null : publishers.first,
      genre: subjects,
    );
  }

  List<String> _uniqueNames(List<dynamic>? raw, {int? limit}) {
    final seen = <String>{};
    final result = <String>[];
    for (final item in raw ?? const []) {
      final rawName = item is Map<String, dynamic> ? item['name'] : item;
      final value = rawName?.toString().trim() ?? '';
      if (value.isEmpty) continue;
      if (!seen.add(value.toLowerCase())) continue;
      result.add(value);
      if (limit != null && result.length >= limit) break;
    }
    return result;
  }
}
