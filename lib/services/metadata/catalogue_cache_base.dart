/// Small on-disk cache for downloaded catalogue JSON files.
///
/// The platform implementation is picked by `catalogue_cache.dart`
/// (file-backed on mobile/desktop, a no-op on web).
abstract class CatalogueCache {
  Future<String?> read(String name);

  Future<void> write(String name, String contents);
}
