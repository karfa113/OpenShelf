import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/book_metadata.dart';

/// Small persistent cache for ISBN lookups.
///
/// Cached results avoid hammering public APIs (which are rate limited) and
/// make repeat scans instant. Missing or stale entries are ignored.
class MetadataCache {
  static const _prefix = 'isbn_metadata_v1_';
  static const Duration ttl = Duration(days: 30);

  Future<MetadataLookupResult?> read(String isbn) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('$_prefix$isbn');
      if (raw == null || raw.isEmpty) return null;

      final json = jsonDecode(raw);
      if (json is! Map<String, dynamic>) return null;

      final result = MetadataLookupResult.fromJson(json);
      final age = DateTime.now().difference(result.fetchedAt);
      if (age.isNegative || age > ttl) {
        await prefs.remove('$_prefix$isbn');
        return null;
      }
      return result.copyWith(fromCache: true);
    } catch (error) {
      debugPrint('Metadata cache read failed: $error');
      return null;
    }
  }

  Future<void> write(MetadataLookupResult result) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        '$_prefix${result.isbn}',
        jsonEncode(result.toJson()),
      );
    } catch (error) {
      debugPrint('Metadata cache write failed: $error');
    }
  }
}
