import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/isbn_utils.dart';
import '../theme/app_colors.dart';

/// Manual ISBN entry fallback used by the scanner and the add-book form.
///
/// Returns a canonical ISBN-13, or null when cancelled.
Future<String?> showIsbnEntryDialog(
  BuildContext context, {
  String? initialValue,
  String title = 'Enter ISBN',
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _IsbnEntryDialog(initialValue: initialValue, title: title),
  );
}

class _IsbnEntryDialog extends StatefulWidget {
  final String? initialValue;
  final String title;

  const _IsbnEntryDialog({required this.initialValue, required this.title});

  @override
  State<_IsbnEntryDialog> createState() => _IsbnEntryDialogState();
}

class _IsbnEntryDialogState extends State<_IsbnEntryDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue ?? '');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final raw = _controller.text.trim();
    final error = IsbnUtils.validationError(raw);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    final isbn = IsbnUtils.toIsbn13(raw);
    if (isbn == null) {
      setState(() => _error = 'Enter a valid ISBN-10 or ISBN-13.');
      return;
    }
    Navigator.of(context).pop(isbn);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.surface,
      title: Text(
        widget.title,
        style: GoogleFonts.spaceGrotesk(
          color: AppColors.textPrimary,
          fontWeight: FontWeight.w600,
        ),
      ),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextFormField(
              controller: _controller,
              autofocus: true,
              keyboardType: TextInputType.text,
              textInputAction: TextInputAction.done,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9Xx\-\s]')),
              ],
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onFieldSubmitted: (_) => _submit(),
              style: GoogleFonts.inter(color: AppColors.textPrimary),
              decoration: InputDecoration(
                labelText: 'ISBN-10 or ISBN-13',
                hintText: '978… or 979…',
                errorText: _error,
                hintStyle: GoogleFonts.inter(
                  color: AppColors.textTertiary,
                  fontSize: 13,
                ),
                labelStyle: GoogleFonts.spaceGrotesk(
                  color: AppColors.textSecondary,
                  fontSize: 14,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'The ISBN is on the back cover, below the barcode.',
              style: GoogleFonts.inter(
                color: AppColors.textTertiary,
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(
            'Cancel',
            style: GoogleFonts.inter(color: AppColors.textSecondary),
          ),
        ),
        TextButton(
          onPressed: _submit,
          child: Text(
            'Continue',
            style: GoogleFonts.inter(
              color: AppColors.accent,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}
