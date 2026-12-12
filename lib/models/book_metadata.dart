/// The five fields the ISBN lookup is allowed to populate.
enum BookField { title, authors, pageCount, publisher, genre }

extension BookFieldInfo on BookField {
  String get label => switch (this) {
    BookField.title => 'Title',
    BookField.authors => 'Author',
    BookField.pageCount => 'Pages',
    BookField.publisher => 'Publisher',
    BookField.genre => 'Genre',
  };
}

/// A unified book metadata object built from one or more providers.
///
/// Missing information is represented by an empty string / empty list / null,
/// never by a guessed value.
class BookMetadata {
  final String title;
  final List<String> authors;
  final int? pageCount;
  final String? publisher;
  final List<String> genre;

  const BookMetadata({
    this.title = '',
    this.authors = const [],
    this.pageCount,
    this.publisher,
    this.genre = const [],
  });

  bool get isEmpty =>
      title.trim().isEmpty &&
      authors.isEmpty &&
      (pageCount == null || pageCount! <= 0) &&
      (publisher == null || publisher!.trim().isEmpty) &&
      genre.isEmpty;

  BookMetadata copyWith({
    String? title,
    List<String>? authors,
    int? pageCount,
    String? publisher,
    List<String>? genre,
  }) {
    return BookMetadata(
      title: title ?? this.title,
      authors: authors ?? this.authors,
      pageCount: pageCount ?? this.pageCount,
      publisher: publisher ?? this.publisher,
      genre: genre ?? this.genre,
    );
  }

  Map<String, dynamic> toJson() => {
    'title': title,
    'authors': authors,
    'pageCount': pageCount,
    'publisher': publisher,
    'genre': genre,
  };

  factory BookMetadata.fromJson(Map<String, dynamic> json) => BookMetadata(
    title: (json['title'] as String? ?? '').trim(),
    authors: (json['authors'] as List<dynamic>? ?? const [])
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toList(),
    pageCount: (json['pageCount'] as num?)?.toInt(),
    publisher: (json['publisher'] as String?)?.trim(),
    genre: (json['genre'] as List<dynamic>? ?? const [])
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toList(),
  );
}

/// Where a field's selected value came from, plus any conflicting values seen
/// from other providers.
class FieldProvenance {
  /// The provider (or providers) that supplied the value written to the form.
  final String selectedSource;

  /// Rendered field values keyed by provider name, for source verification.
  final Map<String, String> valuesBySource;

  /// True when providers returned different values for this field.
  final bool hasConflict;

  const FieldProvenance({
    required this.selectedSource,
    this.valuesBySource = const {},
    this.hasConflict = false,
  });

  Map<String, dynamic> toJson() => {
    'selectedSource': selectedSource,
    'valuesBySource': valuesBySource,
    'hasConflict': hasConflict,
  };

  factory FieldProvenance.fromJson(Map<String, dynamic> json) =>
      FieldProvenance(
        selectedSource: json['selectedSource'] as String? ?? '',
        valuesBySource: (json['valuesBySource'] as Map<String, dynamic>? ?? {})
            .map((key, value) => MapEntry(key, value.toString())),
        hasConflict: json['hasConflict'] as bool? ?? false,
      );
}

/// Result of a provider request, surfaced so partial failures are visible.
class MetadataProviderStatus {
  /// Friendly provider name, e.g. "Google Books".
  final String provider;

  /// True when the request completed (even if the book was not found).
  final bool reachable;

  /// True when the provider returned a metadata record for the ISBN.
  final bool found;

  /// Error / rate-limit detail when [reachable] is false.
  final String? error;

  const MetadataProviderStatus({
    required this.provider,
    required this.reachable,
    required this.found,
    this.error,
  });

  Map<String, dynamic> toJson() => {
    'provider': provider,
    'reachable': reachable,
    'found': found,
    'error': error,
  };

  factory MetadataProviderStatus.fromJson(Map<String, dynamic> json) =>
      MetadataProviderStatus(
        provider: json['provider'] as String? ?? 'Unknown',
        reachable: json['reachable'] as bool? ?? false,
        found: json['found'] as bool? ?? false,
        error: json['error'] as String?,
      );
}

/// Unified metadata plus per-field provenance and provider health.
class MetadataLookupResult {
  final String isbn;
  final BookMetadata metadata;
  final Map<BookField, FieldProvenance> provenance;
  final List<MetadataProviderStatus> providers;
  final DateTime fetchedAt;
  final bool fromCache;

  const MetadataLookupResult({
    required this.isbn,
    required this.metadata,
    this.provenance = const {},
    this.providers = const [],
    required this.fetchedAt,
    this.fromCache = false,
  });

  bool get hasConflicts => provenance.values.any((entry) => entry.hasConflict);

  bool get hasProviderIssues =>
      providers.any((provider) => !provider.reachable);

  MetadataLookupResult copyWith({bool? fromCache, DateTime? fetchedAt}) {
    return MetadataLookupResult(
      isbn: isbn,
      metadata: metadata,
      provenance: provenance,
      providers: providers,
      fetchedAt: fetchedAt ?? this.fetchedAt,
      fromCache: fromCache ?? this.fromCache,
    );
  }

  Map<String, dynamic> toJson() => {
    'isbn': isbn,
    'metadata': metadata.toJson(),
    'provenance': {
      for (final entry in provenance.entries)
        entry.key.name: entry.value.toJson(),
    },
    'providers': providers.map((p) => p.toJson()).toList(),
    'fetchedAt': fetchedAt.toIso8601String(),
  };

  factory MetadataLookupResult.fromJson(Map<String, dynamic> json) {
    final rawProvenance =
        json['provenance'] as Map<String, dynamic>? ?? const {};
    final provenance = <BookField, FieldProvenance>{};
    for (final field in BookField.values) {
      final raw = rawProvenance[field.name];
      if (raw is Map<String, dynamic>) {
        provenance[field] = FieldProvenance.fromJson(raw);
      }
    }
    return MetadataLookupResult(
      isbn: json['isbn'] as String? ?? '',
      metadata: BookMetadata.fromJson(
        json['metadata'] as Map<String, dynamic>? ?? const {},
      ),
      provenance: provenance,
      providers: (json['providers'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(MetadataProviderStatus.fromJson)
          .toList(),
      fetchedAt:
          DateTime.tryParse(json['fetchedAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}
