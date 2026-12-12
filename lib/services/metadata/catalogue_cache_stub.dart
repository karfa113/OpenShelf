import 'catalogue_cache_base.dart';

CatalogueCache createCatalogueCache() => NoopCatalogueCache();

/// Web has no persistent file cache; the bundled assets are used instead.
class NoopCatalogueCache implements CatalogueCache {
  @override
  Future<String?> read(String name) async => null;

  @override
  Future<void> write(String name, String contents) async {}
}
