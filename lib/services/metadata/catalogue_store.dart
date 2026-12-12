import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'catalogue_cache.dart';

/// Loads the publisher catalogues used by [PublisherCatalogueAdapter].
///
/// The bundled assets are always available. Once a day, [refreshIfStale]
/// downloads the latest copies published by the daily crawler workflow and
/// caches them, so the app sees new books without a rebuild. Each download
/// uses `If-None-Match`, so unchanged catalogues are not transferred again.
class CatalogueStore {
  /// Raw GitHub URLs of the catalogues committed by the daily workflow.
  static const String defaultBaseUrl =
      'https://raw.githubusercontent.com/karfa113/OpenShelf/main/';

  /// Searched in order; the first catalogue containing an ISBN wins.
  static const List<String> defaultAssetPaths = [
    'assets/catalogues/ananda.json',
    'assets/catalogues/patrabharati.json',
    'assets/catalogues/patrapath.json',
    'assets/catalogues/boichitro.json',
  ];

  static const Duration _checkInterval = Duration(hours: 20);
  static const Duration _requestTimeout = Duration(seconds: 45);
  static const String _checkedKey = 'catalogue_refresh_checked_at';
  static const String _etagPrefix = 'catalogue_etag_';

  final String baseUrl;
  http.Client? _client;
  final CatalogueCache _cache;
  final Future<SharedPreferences> Function() _prefs;

  CatalogueStore({
    this.baseUrl = defaultBaseUrl,
    http.Client? client,
    CatalogueCache? cache,
    Future<SharedPreferences> Function()? prefs,
  }) :
       // Keep the public parameter named `client` instead of a private formal.
       // ignore: prefer_initializing_formals
       _client = client,
       _cache = cache ?? defaultCatalogueCache(),
       _prefs = prefs ?? SharedPreferences.getInstance;

  http.Client get _http => _client ??= http.Client();

  /// Returns the downloaded copy when available, otherwise the bundled asset.
  Future<String> load(String assetPath) async {
    final cached = await _cache.read(_name(assetPath));
    if (cached != null && cached.trim().isNotEmpty) return cached;
    return rootBundle.loadString(assetPath);
  }

  /// Downloads changed catalogues at most once per [_checkInterval].
  ///
  /// Never throws: offline or server failures simply leave the cached or
  /// bundled catalogues in place.
  Future<void> refreshIfStale({
    bool force = false,
    List<String> assetPaths = defaultAssetPaths,
  }) async {
    try {
      final prefs = await _prefs();
      final now = DateTime.now().millisecondsSinceEpoch;
      final lastChecked = prefs.getInt(_checkedKey) ?? 0;
      if (!force && now - lastChecked < _checkInterval.inMilliseconds) return;

      for (final assetPath in assetPaths) {
        await _refreshOne(assetPath, prefs);
      }
      await prefs.setInt(_checkedKey, now);
    } catch (error) {
      debugPrint('Catalogue refresh failed: $error');
    }
  }

  Future<void> _refreshOne(String assetPath, SharedPreferences prefs) async {
    final name = _name(assetPath);
    final etag = prefs.getString('$_etagPrefix$name');
    final headers = <String, String>{
      if (etag != null && etag.isNotEmpty) 'If-None-Match': etag,
    };

    final response = await _http
        .get(Uri.parse('$baseUrl$assetPath'), headers: headers)
        .timeout(_requestTimeout);

    if (response.statusCode == 304) return;
    if (response.statusCode != 200) {
      debugPrint('Catalogue $name: HTTP ${response.statusCode}');
      return;
    }

    // Decode as UTF-8 explicitly so Bengali titles survive.
    await _cache.write(name, utf8.decode(response.bodyBytes));
    final newEtag = response.headers['etag'];
    if (newEtag != null && newEtag.isNotEmpty) {
      await prefs.setString('$_etagPrefix$name', newEtag);
    }
  }

  String _name(String assetPath) => assetPath.split('/').last;
}
