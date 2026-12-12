import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:library_manual/services/metadata/catalogue_cache_base.dart';
import 'package:library_manual/services/metadata/catalogue_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemoryCache implements CatalogueCache {
  final Map<String, String> files = {};

  @override
  Future<String?> read(String name) async => files[name];

  @override
  Future<void> write(String name, String contents) async {
    files[name] = contents;
  }
}

void main() {
  const assetPath = 'assets/catalogues/ananda.json';
  const sample = '{"books":[{"isbn":"9788172153571","title":"পথের পাঁচালী"}]}';

  test('downloads, UTF-8 decodes and caches a catalogue', () async {
    SharedPreferences.setMockInitialValues({});
    final cache = _MemoryCache();
    final client = MockClient(
      (request) async => http.Response.bytes(
        utf8.encode(sample),
        200,
        headers: {'etag': '"v1"'},
      ),
    );
    final store = CatalogueStore(
      baseUrl: 'https://example.test/',
      client: client,
      cache: cache,
    );

    await store.refreshIfStale(assetPaths: [assetPath]);

    expect(cache.files['ananda.json'], sample);
    expect(await store.load(assetPath), sample);
  });

  test('skips unchanged catalogues with If-None-Match', () async {
    SharedPreferences.setMockInitialValues({});
    final cache = _MemoryCache();
    final seenEtags = <String?>[];
    final client = MockClient((request) async {
      seenEtags.add(request.headers['If-None-Match']);
      if (request.headers['If-None-Match'] == '"v1"') {
        return http.Response('', 304);
      }
      return http.Response('{"books":[]}', 200, headers: {'etag': '"v1"'});
    });
    final store = CatalogueStore(
      baseUrl: 'https://example.test/',
      client: client,
      cache: cache,
    );

    await store.refreshIfStale(assetPaths: [assetPath]);
    await store.refreshIfStale(force: true, assetPaths: [assetPath]);

    expect(seenEtags, [null, '"v1"']);
  });

  test('does not check again within the interval', () async {
    SharedPreferences.setMockInitialValues({});
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      return http.Response('{"books":[]}', 200);
    });
    final store = CatalogueStore(
      baseUrl: 'https://example.test/',
      client: client,
      cache: _MemoryCache(),
    );

    await store.refreshIfStale(assetPaths: [assetPath]);
    await store.refreshIfStale(assetPaths: [assetPath]);

    expect(requests, 1);
  });

  test('keeps the cached copy when a download fails', () async {
    SharedPreferences.setMockInitialValues({});
    final cache = _MemoryCache()..files['ananda.json'] = 'cached';
    final client = MockClient((request) async => http.Response('nope', 500));
    final store = CatalogueStore(
      baseUrl: 'https://example.test/',
      client: client,
      cache: cache,
    );

    await store.refreshIfStale(assetPaths: [assetPath]);

    expect(await store.load(assetPath), 'cached');
  });

  test('never throws when the network is unavailable', () async {
    SharedPreferences.setMockInitialValues({});
    final client = MockClient((request) async {
      throw const SocketExceptionStub();
    });
    final store = CatalogueStore(
      baseUrl: 'https://example.test/',
      client: client,
      cache: _MemoryCache(),
    );

    await expectLater(
      store.refreshIfStale(assetPaths: [assetPath]),
      completes,
    );
  });
}

class SocketExceptionStub implements Exception {
  const SocketExceptionStub();
}
