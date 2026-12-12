import '../../models/book_metadata.dart';

/// One provider's successful contribution to a merged lookup.
class ProviderContribution {
  final String source;
  final int priority;
  final bool isPublisherCatalogue;
  final BookMetadata metadata;

  const ProviderContribution({
    required this.source,
    required this.priority,
    required this.metadata,
    this.isPublisherCatalogue = false,
  });
}

/// Merges provider records without inventing data.
///
/// Rules:
///  * Publisher catalogues win conflicts; otherwise lower priority wins.
///  * Authors and genres are unioned and de-duplicated.
///  * Differing scalar values, disjoint author sets, or disjoint genre sets are
///    flagged so the form can ask the user to verify.
class MetadataMerger {
  const MetadataMerger();

  MetadataLookupResult merge({
    required String isbn,
    required List<ProviderContribution> contributions,
    required List<MetadataProviderStatus> providers,
    required DateTime fetchedAt,
  }) {
    final ordered = [...contributions]
      ..sort((a, b) {
        if (a.isPublisherCatalogue != b.isPublisherCatalogue) {
          return a.isPublisherCatalogue ? -1 : 1;
        }
        return a.priority.compareTo(b.priority);
      });

    final provenance = <BookField, FieldProvenance>{};

    // Title -----------------------------------------------------------------
    final titleEntries = <String, String>{};
    for (final contribution in ordered) {
      final title = contribution.metadata.title.trim();
      if (title.isNotEmpty) titleEntries[contribution.source] = title;
    }
    final titleValues = titleEntries.values.toSet();
    if (titleEntries.isNotEmpty) {
      provenance[BookField.title] = FieldProvenance(
        selectedSource: titleEntries.keys.first,
        valuesBySource: titleEntries,
        hasConflict: _distinctCanonical(titleValues) > 1,
      );
    }

    // Authors ---------------------------------------------------------------
    final authorEntries = <String, List<String>>{};
    for (final contribution in ordered) {
      final names = _dedupe(contribution.metadata.authors);
      if (names.isNotEmpty) authorEntries[contribution.source] = names;
    }
    final authors = _dedupe(
      authorEntries.values.expand((names) => names).toList(),
    );
    if (authorEntries.isNotEmpty) {
      provenance[BookField.authors] = FieldProvenance(
        selectedSource: authorEntries.keys.join(' + '),
        valuesBySource: {
          for (final entry in authorEntries.entries)
            entry.key: entry.value.join(', '),
        },
        hasConflict: _authorSetsDisagree(authorEntries.values),
      );
    }

    // Page count ------------------------------------------------------------
    final pageEntries = <String, int>{};
    for (final contribution in ordered) {
      final pages = contribution.metadata.pageCount;
      if (pages != null && pages > 0) {
        pageEntries[contribution.source] = pages;
      }
    }
    if (pageEntries.isNotEmpty) {
      provenance[BookField.pageCount] = FieldProvenance(
        selectedSource: pageEntries.keys.first,
        valuesBySource: {
          for (final entry in pageEntries.entries)
            entry.key: entry.value.toString(),
        },
        hasConflict: pageEntries.values.toSet().length > 1,
      );
    }

    // Publisher -------------------------------------------------------------
    final publisherEntries = <String, String>{};
    for (final contribution in ordered) {
      final publisher = contribution.metadata.publisher?.trim() ?? '';
      if (publisher.isNotEmpty) {
        publisherEntries[contribution.source] = publisher;
      }
    }
    if (publisherEntries.isNotEmpty) {
      provenance[BookField.publisher] = FieldProvenance(
        selectedSource: publisherEntries.keys.first,
        valuesBySource: publisherEntries,
        hasConflict: _distinctCanonical(publisherEntries.values) > 1,
      );
    }

    // Genres ----------------------------------------------------------------
    final genreEntries = <String, List<String>>{};
    for (final contribution in ordered) {
      final genres = _dedupe(contribution.metadata.genre);
      if (genres.isNotEmpty) genreEntries[contribution.source] = genres;
    }
    final genres = _dedupe(
      genreEntries.values.expand((values) => values).toList(),
    );
    if (genreEntries.isNotEmpty) {
      provenance[BookField.genre] = FieldProvenance(
        selectedSource: genreEntries.keys.join(' + '),
        valuesBySource: {
          for (final entry in genreEntries.entries)
            entry.key: entry.value.join(', '),
        },
        hasConflict: _genreSetsDisagree(genreEntries.values),
      );
    }

    final metadata = BookMetadata(
      title: titleEntries.isEmpty ? '' : titleEntries.values.first,
      authors: authors,
      pageCount: pageEntries.isEmpty ? null : pageEntries.values.first,
      publisher: publisherEntries.isEmpty
          ? null
          : publisherEntries.values.first,
      genre: genres,
    );

    return MetadataLookupResult(
      isbn: isbn,
      metadata: metadata,
      provenance: provenance,
      providers: providers,
      fetchedAt: fetchedAt,
    );
  }

  List<String> _dedupe(List<String> values) {
    final seen = <String>{};
    final result = <String>[];
    for (final raw in values) {
      final value = raw.trim();
      if (value.isEmpty) continue;
      if (seen.add(_canonical(value))) result.add(value);
    }
    return result;
  }

  int _distinctCanonical(Iterable<String> values) =>
      values.map(_canonical).toSet().length;

  String _canonical(String value) => value
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'[.,;:]+$'), '');

  bool _authorSetsDisagree(Iterable<List<String>> authorLists) {
    final sets = authorLists
        .map((names) => names.map(_canonical).toSet())
        .where((set) => set.isNotEmpty)
        .toList();
    for (var i = 0; i < sets.length; i++) {
      for (var j = i + 1; j < sets.length; j++) {
        final a = sets[i];
        final b = sets[j];
        if (!a.containsAll(b) && !b.containsAll(a)) return true;
      }
    }
    return false;
  }

  bool _genreSetsDisagree(Iterable<List<String>> genreLists) {
    final sets = genreLists
        .map((values) => values.map(_canonical).toSet())
        .where((set) => set.isNotEmpty)
        .toList();
    for (var i = 0; i < sets.length; i++) {
      for (var j = i + 1; j < sets.length; j++) {
        if (sets[i].intersection(sets[j]).isEmpty) return true;
      }
    }
    return false;
  }
}
