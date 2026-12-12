import 'catalogue_cache_base.dart';
import 'catalogue_cache_stub.dart'
    if (dart.library.io) 'catalogue_cache_io.dart';

export 'catalogue_cache_base.dart';

CatalogueCache defaultCatalogueCache() => createCatalogueCache();
