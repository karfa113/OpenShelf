import '../../models/book_metadata.dart';

/// A single metadata provider.
///
/// Keep every provider in its own adapter so that adding a legally supported
/// catalogue later does not change the lookup or merge logic.
abstract class MetadataAdapter {
  /// Friendly name shown in the UI and stored in provenance.
  String get name;

  /// Lower value wins when providers disagree. Publisher catalogues should use
  /// a lower value than general-purpose databases.
  int get priority;

  /// True when this adapter reads a publisher's own catalogue. Such metadata is
  /// preferred when sources conflict.
  bool get isPublisherCatalogue => false;

  /// True when this adapter should only be consulted after the primary
  /// adapters produced no metadata at all.
  bool get isFallback => false;

  /// Fetches metadata for a canonical ISBN-13.
  ///
  /// Returns null when the provider has no record for the ISBN. Throws
  /// [MetadataAdapterException] for network, rate-limit or parse failures.
  Future<BookMetadata?> fetch(String isbn13, {String? googleBooksKey});
}

class MetadataAdapterException implements Exception {
  final String message;
  MetadataAdapterException(this.message);

  @override
  String toString() => message;
}
