import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/book.dart';
import '../models/book_metadata.dart';
import '../providers/library_provider.dart';
import '../services/isbn_lookup_service.dart';
import '../services/isbn_utils.dart';
import '../theme/app_colors.dart';
import '../widgets/genre_chip_input.dart';
import '../widgets/isbn_entry_dialog.dart';
import 'isbn_scanner_screen.dart';

class AddBookScreen extends StatefulWidget {
  final bool isTBR;
  final Book? editing;
  const AddBookScreen({super.key, this.isTBR = false, this.editing});

  @override
  State<AddBookScreen> createState() => _AddBookScreenState();
}

class _AddBookScreenState extends State<AddBookScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _author;
  late final TextEditingController _publisher;
  late final TextEditingController _pages;
  late final TextEditingController _notes;
  late List<String> _genres;
  late bool _alreadyRead;
  DateTime? _dateRead;

  bool _isbnLoading = false;
  String? _isbn13;
  Book? _duplicateBook;
  MetadataLookupResult? _lookup;

  /// Fields that were filled from metadata and have not been edited by hand.
  final Set<BookField> _autoFilled = {};

  /// Fields the user has typed into or changed manually.
  final Set<BookField> _manuallyEdited = {};

  bool _applyingAutoFill = false;

  bool get _isEditing => widget.editing != null;

  /// mobile_scanner supports Android, iOS, macOS and the web. On other
  /// desktop targets we let the user type the ISBN instead of opening a
  /// camera screen that cannot work.
  bool get _cameraScanningSupported {
    if (kIsWeb) return true;
    return defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS;
  }

  @override
  void initState() {
    super.initState();
    final e = widget.editing;
    _name = TextEditingController(text: e?.name ?? '');
    _author = TextEditingController(text: e?.author ?? '');
    _publisher = TextEditingController(text: e?.publisher ?? '');
    _pages = TextEditingController(
      text: (e?.pages ?? 0) > 0 ? '${e!.pages}' : '',
    );
    _notes = TextEditingController(text: e?.notes ?? '');
    _genres = [...?e?.genres];
    _alreadyRead = e?.alreadyRead ?? false;
    _dateRead = e?.dateRead;
    final existingIsbn = e?.isbn;
    _isbn13 = existingIsbn == null
        ? null
        : (IsbnUtils.toIsbn13(existingIsbn) ?? existingIsbn);

    _trackEdits(_name, BookField.title);
    _trackEdits(_author, BookField.authors);
    _trackEdits(_publisher, BookField.publisher);
    _trackEdits(_pages, BookField.pageCount);
  }

  @override
  void dispose() {
    _name.dispose();
    _author.dispose();
    _publisher.dispose();
    _pages.dispose();
    _notes.dispose();
    super.dispose();
  }

  void _trackEdits(TextEditingController controller, BookField field) {
    controller.addListener(() {
      if (_applyingAutoFill) return;
      final wasAutoFilled = _autoFilled.remove(field);
      final firstManualEdit = _manuallyEdited.add(field);
      if ((wasAutoFilled || firstManualEdit) && mounted) {
        setState(() {});
      }
    });
  }

  // ISBN flow ----------------------------------------------------------------

  Future<void> _scanIsbn() async {
    if (!_cameraScanningSupported) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Camera scanning is not available on this platform. '
            'Enter the ISBN manually instead.',
          ),
        ),
      );
      await _enterIsbnManually();
      return;
    }
    final scanned = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const IsbnScannerScreen()),
    );
    if (!mounted || scanned == null) return;
    await _loadIsbn(scanned);
  }

  Future<void> _enterIsbnManually() async {
    final entered = await showIsbnEntryDialog(
      context,
      initialValue: _isbn13,
      title: 'Enter ISBN manually',
    );
    if (!mounted || entered == null) return;
    await _loadIsbn(entered);
  }

  Future<void> _loadIsbn(String rawIsbn) async {
    final messenger = ScaffoldMessenger.of(context);
    final isbn13 = IsbnUtils.toIsbn13(rawIsbn);
    if (isbn13 == null) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            IsbnUtils.validationError(rawIsbn) ?? 'Enter a valid ISBN.',
          ),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    final lib = context.read<LibraryProvider>();
    final duplicate = lib.findByIsbn(isbn13, excludeId: widget.editing?.id);

    final previousIsbn = _isbn13;
    final previousAutoFilled = {..._autoFilled};
    final isNewIsbn = previousIsbn != isbn13;

    setState(() {
      if (isNewIsbn) {
        // The old values belong to a different ISBN. Remove only values that
        // were auto-filled and never touched, so a failed lookup cannot leave
        // another book's metadata attached to this ISBN.
        _applyingAutoFill = true;
        for (final field in previousAutoFilled) {
          if (_manuallyEdited.contains(field)) continue;
          switch (field) {
            case BookField.title:
              _name.clear();
            case BookField.authors:
              _author.clear();
            case BookField.pageCount:
              _pages.clear();
            case BookField.publisher:
              _publisher.clear();
            case BookField.genre:
              _genres = [];
          }
        }
        _applyingAutoFill = false;
      }

      _isbn13 = isbn13;
      _duplicateBook = duplicate;
      _lookup = null;
      _autoFilled.clear();
    });

    if (duplicate != null) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'This ISBN is already in your library: "${duplicate.name}".',
          ),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    setState(() => _isbnLoading = true);
    try {
      final result = await IsbnLookupService().lookup(isbn13);
      if (!mounted) return;

      final filled = _applyMetadata(result);
      final foundSources = result.providers
          .where((provider) => provider.found)
          .map((provider) => provider.provider)
          .toList();

      if (result.hasConflicts) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text(
              'Some fields differed between sources. Please verify the '
              'highlighted values.',
            ),
          ),
        );
      } else if (result.hasProviderIssues) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              'Details loaded from ${foundSources.join(' and ')}. Some '
              'sources were unavailable.',
            ),
          ),
        );
      } else if (filled.isEmpty) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text('No new fields to auto-fill. Your values were kept.'),
          ),
        );
      } else {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              'Book details loaded from ${foundSources.join(' and ')}.',
            ),
          ),
        );
      }
    } on IsbnLookupException catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text(e.message), backgroundColor: Colors.redAccent),
      );
    } catch (_) {
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Lookup failed. Check your connection, or fill the details '
            'manually.',
          ),
          backgroundColor: Colors.redAccent,
        ),
      );
    } finally {
      if (mounted) setState(() => _isbnLoading = false);
    }
  }

  /// Writes metadata into untouched fields only. Returns the fields filled.
  Set<BookField> _applyMetadata(MetadataLookupResult result) {
    final metadata = result.metadata;
    final filled = <BookField>{};

    _applyingAutoFill = true;
    try {
      if (metadata.title.isNotEmpty &&
          !_manuallyEdited.contains(BookField.title)) {
        _name.text = metadata.title;
        filled.add(BookField.title);
      }
      if (metadata.authors.isNotEmpty &&
          !_manuallyEdited.contains(BookField.authors)) {
        _author.text = metadata.authors.join(', ');
        filled.add(BookField.authors);
      }
      final pages = metadata.pageCount;
      if (pages != null &&
          pages > 0 &&
          !_manuallyEdited.contains(BookField.pageCount)) {
        _pages.text = '$pages';
        filled.add(BookField.pageCount);
      }
      final publisher = metadata.publisher?.trim() ?? '';
      if (publisher.isNotEmpty &&
          !_manuallyEdited.contains(BookField.publisher)) {
        _publisher.text = publisher;
        filled.add(BookField.publisher);
      }
      if (metadata.genre.isNotEmpty &&
          !_manuallyEdited.contains(BookField.genre)) {
        final seen = _genres.map((genre) => genre.toLowerCase()).toSet();
        final merged = [..._genres];
        for (final genre in metadata.genre) {
          if (seen.add(genre.toLowerCase())) merged.add(genre);
        }
        _genres = merged;
        filled.add(BookField.genre);
      }
    } finally {
      _applyingAutoFill = false;
    }

    setState(() {
      _lookup = result;
      _autoFilled
        ..clear()
        ..addAll(filled);
    });
    return filled;
  }

  // Save ---------------------------------------------------------------------

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final name = _name.text.trim();
    final pages = int.tryParse(_pages.text.trim()) ?? 0;
    final lib = context.read<LibraryProvider>();
    final messenger = ScaffoldMessenger.of(context);

    final isDuplicate = lib.all.any(
      (b) =>
          b.name.toLowerCase() == name.toLowerCase() &&
          b.id != widget.editing?.id,
    );

    if (isDuplicate) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('A book with the name "$name" already exists.'),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    if (_isbn13 != null) {
      final isbnDuplicate = lib.findByIsbn(
        _isbn13!,
        excludeId: widget.editing?.id,
      );
      if (isbnDuplicate != null) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              'This ISBN belongs to "${isbnDuplicate.name}", which is already '
              'in your library.',
            ),
            backgroundColor: Colors.redAccent,
          ),
        );
        return;
      }
    }

    try {
      if (_isEditing) {
        await lib.updateBook(
          widget.editing!.copyWith(
            name: name,
            author: _author.text.trim(),
            publisher: _publisher.text.trim(),
            pages: pages,
            genres: _genres,
            alreadyRead: _alreadyRead,
            dateRead: _alreadyRead ? (_dateRead ?? DateTime.now()) : null,
            notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
            isbn: _isbn13,
          ),
        );
      } else {
        await lib.addBook(
          Book(
            name: name,
            author: _author.text.trim(),
            publisher: _publisher.text.trim(),
            pages: pages,
            genres: _genres,
            alreadyRead: _alreadyRead,
            dateRead: _alreadyRead ? (_dateRead ?? DateTime.now()) : null,
            isTBR: widget.isTBR,
            notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
            isbn: _isbn13,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text('Could not save: $e'),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final lib = context.read<LibraryProvider>();
    final title = _isEditing
        ? 'Edit book'
        : (widget.isTBR ? 'Add to TBR' : 'Add book');
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: AppColors.bg,
        title: Text(
          title,
          style: GoogleFonts.spaceGrotesk(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.w600,
            fontSize: 20,
          ),
        ),
        iconTheme: const IconThemeData(color: AppColors.textSecondary),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
          children: [
            if (!_isEditing) ...[_isbnScanSection(), const SizedBox(height: 8)],
            _field(
              _name,
              'Title',
              field: BookField.title,
              textCapitalization: TextCapitalization.words,
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'Required' : null,
            ),
            _autocompleteField(
              _author,
              'Author',
              lib.allAuthors,
              field: BookField.authors,
            ),
            _autocompleteField(
              _publisher,
              'Publisher',
              lib.allPublishers,
              field: BookField.publisher,
            ),
            _field(
              _pages,
              'Pages',
              field: BookField.pageCount,
              type: TextInputType.number,
              formatters: [FilteringTextInputFormatter.digitsOnly],
            ),
            const SizedBox(height: 20),
            Text(
              'Genres',
              style: GoogleFonts.inter(
                fontSize: 13,
                color: AppColors.textSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 8),
            GenreChipInput(
              genres: _genres,
              suggestions: lib.allGenres,
              onChanged: (g) {
                if (!_applyingAutoFill) {
                  _manuallyEdited.add(BookField.genre);
                  _autoFilled.remove(BookField.genre);
                }
                setState(() => _genres = g);
              },
            ),
            _fieldMeta(BookField.genre),
            if (!widget.isTBR) ...[
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Already read',
                      style: GoogleFonts.inter(
                        color: AppColors.textPrimary,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  Switch.adaptive(
                    value: _alreadyRead,
                    activeThumbColor: Colors.black,
                    activeTrackColor: AppColors.accent,
                    onChanged: (v) => setState(() {
                      _alreadyRead = v;
                      if (v && _dateRead == null) _dateRead = DateTime.now();
                    }),
                  ),
                ],
              ),
              if (_alreadyRead)
                InkWell(
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: _dateRead ?? DateTime.now(),
                      firstDate: DateTime(1900),
                      lastDate: DateTime.now(),
                      builder: (context, child) => Theme(
                        data: Theme.of(context).copyWith(
                          colorScheme: const ColorScheme.dark(
                            primary: AppColors.accent,
                            surface: AppColors.surface,
                            onSurface: AppColors.textPrimary,
                          ),
                        ),
                        child: child!,
                      ),
                    );
                    if (picked != null) setState(() => _dateRead = picked);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.event_outlined,
                          color: AppColors.accent,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _dateRead == null
                              ? 'Pick date read'
                              : DateFormat.yMMMMd().format(_dateRead!),
                          style: GoogleFonts.inter(
                            color: AppColors.accent,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
            const SizedBox(height: 20),
            _field(_notes, 'Notes (optional)', maxLines: 3),
            const SizedBox(height: 28),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      side: const BorderSide(color: AppColors.borderMid),
                      foregroundColor: AppColors.textSecondary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(
                      'Cancel',
                      style: GoogleFonts.inter(fontWeight: FontWeight.w500),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton(
                    onPressed: _save,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.accent,
                      foregroundColor: Colors.black,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(
                      _isEditing ? 'Save' : 'Add',
                      style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _isbnScanSection() {
    final result = _lookup;
    final foundSources =
        result?.providers
            .where((provider) => provider.found)
            .map((provider) => provider.provider)
            .toList() ??
        const <String>[];

    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.qr_code_scanner_rounded,
                color: AppColors.accent,
                size: 22,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Add by ISBN',
                      style: GoogleFonts.spaceGrotesk(
                        color: AppColors.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Scan the barcode on the back cover to fill the details.',
                      style: GoogleFonts.inter(
                        color: AppColors.textTertiary,
                        fontSize: 12,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _isbnLoading ? null : _scanIsbn,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.accent,
                foregroundColor: Colors.black,
                disabledBackgroundColor: AppColors.accent.withValues(
                  alpha: 0.5,
                ),
                elevation: 0,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: _isbnLoading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.black,
                      ),
                    )
                  : const Icon(Icons.qr_code_scanner_rounded, size: 19),
              label: Text(
                _isbnLoading ? 'Looking up…' : 'Scan ISBN barcode',
                style: GoogleFonts.inter(fontWeight: FontWeight.w600),
              ),
            ),
          ),
          Center(
            child: TextButton.icon(
              onPressed: _isbnLoading ? null : _enterIsbnManually,
              style: TextButton.styleFrom(
                foregroundColor: AppColors.textSecondary,
                padding: const EdgeInsets.symmetric(vertical: 6),
              ),
              icon: const Icon(Icons.keyboard_alt_outlined, size: 17),
              label: Text(
                'Enter ISBN manually',
                style: GoogleFonts.inter(fontSize: 13),
              ),
            ),
          ),
          if (_isbnLoading)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: const LinearProgressIndicator(
                  minHeight: 3,
                  color: AppColors.accent,
                  backgroundColor: AppColors.borderMid,
                ),
              ),
            ),
          if (_isbn13 != null) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                const Icon(
                  Icons.menu_book_outlined,
                  size: 15,
                  color: AppColors.textTertiary,
                ),
                const SizedBox(width: 6),
                Text(
                  'ISBN $_isbn13',
                  style: GoogleFonts.inter(
                    color: AppColors.textSecondary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const Spacer(),
                if (result != null)
                  Text(
                    result.fromCache
                        ? 'Cached'
                        : '${foundSources.length} source'
                              '${foundSources.length == 1 ? '' : 's'}',
                    style: GoogleFonts.inter(
                      color: AppColors.textTertiary,
                      fontSize: 11.5,
                    ),
                  ),
              ],
            ),
          ],
          if (_duplicateBook != null)
            _notice(
              color: Colors.redAccent,
              icon: Icons.content_copy_rounded,
              text:
                  'Already in your library as "${_duplicateBook!.name}". '
                  'A duplicate ISBN cannot be added again.',
            ),
          if (result != null && result.hasConflicts)
            _notice(
              color: Colors.amberAccent,
              icon: Icons.compare_arrows_rounded,
              text:
                  'Sources disagreed on some fields. Verify the values '
                  'marked below before saving.',
            ),
          if (result != null && result.hasProviderIssues)
            _notice(
              color: Colors.orangeAccent,
              icon: Icons.cloud_off_outlined,
              text:
                  'Some sources were unavailable, so this may be partial '
                  'metadata.',
            ),
        ],
      ),
    );
  }

  Widget _notice({
    required Color color,
    required IconData icon,
    required String text,
  }) {
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: GoogleFonts.inter(
                color: color,
                fontSize: 12,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Shows a small warning below a field when providers disagreed about the
  /// value. Successfully filled fields get no annotation.
  Widget _fieldMeta(BookField field) {
    final provenance = _lookup?.provenance[field];
    final hasConflict =
        !_manuallyEdited.contains(field) && (provenance?.hasConflict ?? false);
    if (!hasConflict) return const SizedBox.shrink();

    final details =
        provenance?.valuesBySource.entries
            .map((entry) => '${entry.key}: ${entry.value}')
            .join('\n') ??
        '';
    const label = 'Sources differ — please verify';
    const color = Colors.amberAccent;

    return Padding(
      padding: const EdgeInsets.only(top: 6, left: 2, bottom: 2),
      child: Tooltip(
        message: details.isEmpty ? label : details,
        child: Row(
          children: [
            const Icon(
              Icons.warning_amber_rounded,
              size: 13,
              color: color,
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                style: GoogleFonts.inter(
                  color: color,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _field(
    TextEditingController ctrl,
    String label, {
    int maxLines = 1,
    TextInputType? type,
    List<TextInputFormatter>? formatters,
    String? Function(String?)? validator,
    TextCapitalization textCapitalization = TextCapitalization.none,
    BookField? field,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextFormField(
            controller: ctrl,
            maxLines: maxLines,
            keyboardType: type,
            textCapitalization: textCapitalization,
            inputFormatters: formatters,
            validator: validator,
            style: GoogleFonts.inter(color: AppColors.textPrimary),
            decoration: InputDecoration(
              labelText: label,
              filled: true,
              fillColor: AppColors.bg,
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: AppColors.borderMid),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(
                  color: AppColors.accent,
                  width: 1.5,
                ),
              ),
              labelStyle: GoogleFonts.spaceGrotesk(
                color: AppColors.textSecondary,
                fontSize: 14,
              ),
            ),
          ),
          if (field != null) _fieldMeta(field),
        ],
      ),
    );
  }

  Widget _autocompleteField(
    TextEditingController ctrl,
    String label,
    List<String> suggestions, {
    BookField? field,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          RawAutocomplete<String>(
            textEditingController: ctrl,
            focusNode: FocusNode(),
            optionsBuilder: (TextEditingValue textEditingValue) {
              if (textEditingValue.text.isEmpty) {
                return const Iterable<String>.empty();
              }
              return suggestions.where((String option) {
                return option.toLowerCase().contains(
                  textEditingValue.text.toLowerCase(),
                );
              });
            },
            fieldViewBuilder:
                (context, controller, focusNode, onFieldSubmitted) {
                  return TextFormField(
                    controller: controller,
                    focusNode: focusNode,
                    textCapitalization: TextCapitalization.words,
                    onFieldSubmitted: (v) => onFieldSubmitted(),
                    style: GoogleFonts.inter(color: AppColors.textPrimary),
                    decoration: InputDecoration(
                      labelText: label,
                      filled: true,
                      fillColor: AppColors.bg,
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(
                          color: AppColors.borderMid,
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(
                          color: AppColors.accent,
                          width: 1.5,
                        ),
                      ),
                      labelStyle: GoogleFonts.spaceGrotesk(
                        color: AppColors.textSecondary,
                        fontSize: 14,
                      ),
                    ),
                  );
                },
            optionsViewBuilder: (context, onSelected, options) {
              return Align(
                alignment: Alignment.topLeft,
                child: Material(
                  color: AppColors.surface,
                  elevation: 4,
                  borderRadius: BorderRadius.circular(12),
                  clipBehavior: Clip.antiAlias,
                  child: Container(
                    width: MediaQuery.of(context).size.width - 40,
                    constraints: const BoxConstraints(maxHeight: 200),
                    child: ListView.builder(
                      padding: EdgeInsets.zero,
                      shrinkWrap: true,
                      itemCount: options.length,
                      itemBuilder: (BuildContext context, int index) {
                        final String option = options.elementAt(index);
                        return ListTile(
                          title: Text(
                            option,
                            style: GoogleFonts.inter(
                              color: AppColors.textPrimary,
                              fontSize: 14,
                            ),
                          ),
                          onTap: () => onSelected(option),
                          hoverColor: AppColors.accent.withValues(alpha: 0.1),
                        );
                      },
                    ),
                  ),
                ),
              );
            },
          ),
          if (field != null) _fieldMeta(field),
        ],
      ),
    );
  }
}
