import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'catalogue_cache_base.dart';

CatalogueCache createCatalogueCache() => FileCatalogueCache();

/// Stores downloaded catalogues as files in the app's support directory.
class FileCatalogueCache implements CatalogueCache {
  static const _folder = 'catalogues';

  Future<File> _file(String name) async {
    final directory = await getApplicationSupportDirectory();
    final folder = Directory('${directory.path}${Platform.pathSeparator}$_folder');
    await folder.create(recursive: true);
    return File('${folder.path}${Platform.pathSeparator}$name');
  }

  @override
  Future<String?> read(String name) async {
    try {
      final file = await _file(name);
      if (!await file.exists()) return null;
      return await file.readAsString();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String name, String contents) async {
    final file = await _file(name);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(contents, flush: true);
    await temp.rename(file.path);
  }
}
