import 'dart:typed_data';

import 'package:drivelife/api/garage_documents_api.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:pdfx/pdfx.dart';

/// One document, shown inside the app.
///
/// ── WHY NOT HAND IT TO THE PHONE'S PDF VIEWER ──────────────────────
///
/// It used to. launchUrl() opens whatever app claims PDFs, and once a
/// document is in that app it is outside everything this screen is
/// for: the lock in front of it, the one-hour link, the deliberate
/// absence of a share button. iOS in particular copies the file into
/// the other app's own storage, where it stays.
///
/// So the bytes are fetched here and rendered here. They are never
/// written to disk - no temp file, no cache directory - which is also
/// what makes encrypting them later a change to one function rather
/// than a hunt for copies.
///
/// ── WHAT IT CAN SHOW ───────────────────────────────────────────────
///
/// PDFs through pdfx, which uses each platform's own renderer, and
/// JPG/PNG through the framework. HEIC is converted to JPEG when it is
/// uploaded, because Flutter cannot decode it - an older build may
/// have stored one, and those say so rather than showing a grey box.
class DocumentViewerScreen extends StatefulWidget {
  final VehicleDocument document;

  /// Skips the download and renders these instead. For tests, which
  /// have no server to fetch from.
  @visibleForTesting
  final Uint8List? initialBytes;

  const DocumentViewerScreen({
    super.key,
    required this.document,
    this.initialBytes,
  });

  @override
  State<DocumentViewerScreen> createState() => _DocumentViewerScreenState();
}

class _DocumentViewerScreenState extends State<DocumentViewerScreen> {
  static const Color _gold = Color(ThemeProvider.PRIMARY_COLOR_CODE);
  static const Color _page = Color(0xFF101010);

  Uint8List? _bytes;
  String? _error;
  PdfControllerPinch? _pdf;

  bool get _isPdf => widget.document.fileType.toUpperCase() == 'PDF';

  bool get _isImage => const [
    'JPG',
    'JPEG',
    'PNG',
  ].contains(widget.document.fileType.toUpperCase());

  @override
  void initState() {
    super.initState();

    final seeded = widget.initialBytes;

    if (seeded != null) {
      _bytes = seeded;
      _openPdf(seeded);
    } else {
      _download();
    }
  }

  @override
  void dispose() {
    _pdf?.dispose();
    super.dispose();
  }

  Future<void> _download() async {
    setState(() => _error = null);

    try {
      final uri = Uri.tryParse(widget.document.url);

      if (uri == null || !uri.hasScheme) {
        setState(() => _error = 'That document has no address.');
        return;
      }

      final response = await http.get(uri).timeout(const Duration(seconds: 30));

      if (!mounted) return;

      // The link is signed and lasts an hour, so the usual reason for
      // a refusal is a screen left open since yesterday.
      if (response.statusCode != 200) {
        setState(
          () => _error = response.statusCode == 403
              ? 'That link has expired. Pull the list down to refresh it.'
              : 'Could not load that document.',
        );
        return;
      }

      setState(() => _bytes = response.bodyBytes);

      _openPdf(response.bodyBytes);
    } catch (e) {
      debugPrint('[DocumentViewer] download failed: $e');

      if (!mounted) return;

      setState(() => _error = 'Could not load that document.');
    }
  }

  void _openPdf(Uint8List bytes) {
    if (!_isPdf) return;

    setState(() {
      _pdf = PdfControllerPinch(document: PdfDocument.openData(bytes));
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _page,
      appBar: AppBar(
        backgroundColor: _page,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Text(
          widget.document.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 16.5,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      ),
      body: _body(),
    );
  }

  Widget _body() {
    final error = _error;

    if (error != null) {
      return _Message(
        text: error,
        onRetry: widget.initialBytes == null ? _download : null,
      );
    }

    final bytes = _bytes;

    if (bytes == null) {
      return const Center(
        child: CircularProgressIndicator(color: _gold, strokeWidth: 2.4),
      );
    }

    if (_isPdf) {
      final pdf = _pdf;

      if (pdf == null) {
        return const Center(
          child: CircularProgressIndicator(color: _gold, strokeWidth: 2.4),
        );
      }

      return PdfViewPinch(
        key: const ValueKey('document-pdf'),
        controller: pdf,
        backgroundDecoration: const BoxDecoration(color: _page),
        onDocumentError: (e) {
          debugPrint('[DocumentViewer] pdf failed: $e');

          if (mounted) setState(() => _error = 'That PDF could not be read.');
        },
      );
    }

    if (_isImage) {
      return InteractiveViewer(
        key: const ValueKey('document-image'),
        maxScale: 6,
        child: Center(
          child: Image.memory(
            bytes,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) =>
                const _Message(text: 'That image could not be read.'),
          ),
        ),
      );
    }

    // A HEIC stored by a build from before they were converted on the
    // way up. Nothing on the phone can draw it inside Flutter, and the
    // honest answer beats a grey rectangle.
    return _Message(
      text:
          'This file is a ${widget.document.fileType} and cannot be '
          'shown in the app. Upload it again to replace it with one '
          'that can.',
    );
  }
}

class _Message extends StatelessWidget {
  final String text;
  final VoidCallback? onRetry;

  const _Message({required this.text, this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 15,
                height: 1.4,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 16),
              TextButton(
                onPressed: onRetry,
                child: const Text(
                  'Try again',
                  style: TextStyle(
                    color: Color(ThemeProvider.PRIMARY_COLOR_CODE),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
