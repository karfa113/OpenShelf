import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../services/isbn_utils.dart';
import '../theme/app_colors.dart';
import '../widgets/isbn_entry_dialog.dart';

/// Full-screen EAN-13 / ISBN-13 scanner.
///
/// Returns a canonical ISBN-13 through [Navigator.pop], or null when the user
/// backs out. Manual entry is always available as a fallback.
class IsbnScannerScreen extends StatefulWidget {
  const IsbnScannerScreen({super.key});

  @override
  State<IsbnScannerScreen> createState() => _IsbnScannerScreenState();
}

class _IsbnScannerScreenState extends State<IsbnScannerScreen> {
  late final MobileScannerController _controller;
  bool _handling = false;
  bool _torchOn = false;
  String? _hint;

  @override
  void initState() {
    super.initState();

    final mobile =
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;

    _controller = MobileScannerController(
      formats: const [BarcodeFormat.ean13],
      detectionSpeed: DetectionSpeed.noDuplicates,
      facing: mobile ? CameraFacing.back : CameraFacing.front,
      autoZoom: true,
    )..addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    unawaited(_controller.dispose());
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final torchOn = _controller.value.torchState == TorchState.on;
    if (torchOn != _torchOn) {
      setState(() => _torchOn = torchOn);
    }
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handling) return;

    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue;
      if (raw == null || raw.trim().isEmpty) continue;

      final isbn = IsbnUtils.toIsbn13(raw);
      if (isbn != null) {
        _handling = true;
        unawaited(HapticFeedback.mediumImpact());
        unawaited(_controller.stop());
        Navigator.of(context).pop(isbn);
        return;
      }

      final normalized = IsbnUtils.normalize(raw);
      if (RegExp(r'^\d{13}$').hasMatch(normalized)) {
        setState(() {
          _hint = normalized.startsWith('978') || normalized.startsWith('979')
              ? 'That barcode failed the ISBN checksum. Try again or enter the ISBN manually.'
              : 'That barcode is not an ISBN. Book ISBN barcodes start with 978 or 979.';
        });
      }
    }
  }

  Future<void> _enterManually() async {
    final isbn = await showIsbnEntryDialog(
      context,
      title: 'Enter ISBN manually',
    );
    if (!mounted || isbn == null) return;
    _handling = true;
    await _controller.stop();
    if (!mounted) return;
    Navigator.of(context).pop(isbn);
  }

  Future<void> _retryCamera() async {
    setState(() => _hint = null);
    try {
      if (_controller.value.isRunning) {
        await _controller.stop();
      }
      await _controller.start();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _hint = 'Camera could not be started. Enter the ISBN manually.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: Text(
          'Scan ISBN',
          style: GoogleFonts.spaceGrotesk(
            color: Colors.white,
            fontWeight: FontWeight.w600,
          ),
        ),
        actions: [
          IconButton(
            tooltip: _torchOn ? 'Turn flashlight off' : 'Turn flashlight on',
            onPressed: () async {
              try {
                await _controller.toggleTorch();
              } catch (_) {
                // Torch is unavailable on some cameras / browsers.
              }
            },
            icon: Icon(
              _torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded,
            ),
          ),
          IconButton(
            tooltip: 'Switch camera',
            onPressed: () async {
              try {
                await _controller.switchCamera();
              } catch (_) {
                // Single-camera devices ignore this.
              }
            },
            icon: const Icon(Icons.cameraswitch_outlined),
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
            onDetectError: (error, _) {
              if (!mounted) return;
              setState(() {
                _hint = 'Barcode detection hiccup. Keep the barcode in view.';
              });
            },
            errorBuilder: (context, error) => _CameraError(
              error: error,
              onRetry: _retryCamera,
              onManual: _enterManually,
            ),
          ),
          IgnorePointer(
            child: Center(
              child: Container(
                width: MediaQuery.of(context).size.width.clamp(180, 340),
                height: 150,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: AppColors.accent.withValues(alpha: 0.9),
                    width: 2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.35),
                      blurRadius: 24,
                    ),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            left: 20,
            right: 20,
            bottom: 120,
            child: Text(
              'Align the book barcode inside the frame.\n'
              'ISBN barcodes start with 978 or 979.',
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                color: Colors.white,
                fontSize: 13,
                height: 1.45,
                shadows: const [Shadow(color: Colors.black, blurRadius: 8)],
              ),
            ),
          ),
          if (_hint != null)
            Positioned(
              left: 20,
              right: 20,
              bottom: 182,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.75),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.orangeAccent),
                ),
                child: Text(
                  _hint!,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.inter(
                    color: Colors.orangeAccent,
                    fontSize: 12,
                  ),
                ),
              ),
            ),
          Positioned(
            left: 20,
            right: 20,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _enterManually,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      backgroundColor: Colors.black.withValues(alpha: 0.55),
                      side: const BorderSide(color: Colors.white54),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.keyboard_alt_outlined, size: 18),
                    label: Text(
                      "Can't scan? Enter ISBN manually",
                      style: GoogleFonts.inter(fontWeight: FontWeight.w500),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CameraError extends StatelessWidget {
  final MobileScannerException error;
  final VoidCallback onRetry;
  final VoidCallback onManual;

  const _CameraError({
    required this.error,
    required this.onRetry,
    required this.onManual,
  });

  String get _message {
    switch (error.errorCode) {
      case MobileScannerErrorCode.permissionDenied:
        return 'Camera permission was denied.\n\n'
            'Allow camera access in your browser or device settings, then try '
            'again. You can also enter the ISBN manually.';
      case MobileScannerErrorCode.unsupported:
        return 'Camera scanning is not supported on this device.\n\n'
            'Enter the ISBN manually instead.';
      case MobileScannerErrorCode.controllerDisposed:
      case MobileScannerErrorCode.controllerUninitialized:
      case MobileScannerErrorCode.controllerInitializing:
      case MobileScannerErrorCode.controllerAlreadyInitialized:
      case MobileScannerErrorCode.controllerNotAttached:
      case MobileScannerErrorCode.genericError:
        return 'The camera could not be started.\n\n'
            'Try again, or enter the ISBN manually.';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.black,
      padding: const EdgeInsets.all(28),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.no_photography_outlined,
              color: Colors.orangeAccent,
              size: 42,
            ),
            const SizedBox(height: 14),
            Text(
              _message,
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                color: Colors.white,
                fontSize: 14,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 22),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: onRetry,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.accent,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(
                  'Try camera again',
                  style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextButton(
              onPressed: onManual,
              child: Text(
                'Enter ISBN manually',
                style: GoogleFonts.inter(
                  color: AppColors.accent,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
