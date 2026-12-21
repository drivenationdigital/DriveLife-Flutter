import 'dart:convert';
import 'dart:typed_data';

import 'package:drivelife/api/garage_documents_api.dart';
import 'package:drivelife/screens/garage/document_viewer_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Reading a document without leaving the app.
///
/// ── WHAT THESE GUARD ────────────────────────────────────────────────
///
/// The screen exists so a document is never handed to another app, so
/// the things worth testing are the ones that would quietly send
/// somebody back out again or leave them looking at nothing:
///
///   * a file type the app cannot draw. HEIC is converted on the way
///     up now, but an older build stored them, and a grey rectangle is
///     a worse answer than a sentence.
///   * a link that has expired. They last an hour, so this is the
///     normal failure, not the exotic one - and the fix (pull the list
///     down) has to be in the message.
///   * an empty URL, which Uri.parse accepts perfectly happily.
///
/// The PDF path is not here: pdfx renders through each platform's own
/// renderer and there is none in a widget test. What this file can
/// check about it is that a PDF is not mistaken for something that
/// cannot be shown at all.
void main() {
  // A real 1x1 PNG. Nothing decodes it here -- the test asserts the
  // viewer was built, not what came out of it -- but bytes that are
  // actually an image keep the test honest about what it is passing.
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQ'
    'DwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
  );

  VehicleDocument doc({
    String title = 'Insurance certificate',
    String fileType = 'PDF',
    String url = 'https://example.test/doc1.pdf',
  }) {
    return VehicleDocument(
      id: 1,
      category: 'insurance',
      title: title,
      url: url,
      fileType: fileType,
      fileSize: 421888,
      validUntil: null,
      createdAt: DateTime(2026, 2, 14),
    );
  }

  Future<void> draw(
    WidgetTester tester, {
    required VehicleDocument document,
    Uint8List? bytes,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: DocumentViewerScreen(document: document, initialBytes: bytes),
      ),
    );

    await tester.pump();
  }

  testWidgets('the document is named at the top', (tester) async {
    await draw(
      tester,
      document: doc(title: 'MOT certificate', fileType: 'PNG'),
      bytes: png,
    );

    expect(find.text('MOT certificate'), findsOneWidget);
  });

  testWidgets('an image is shown in the app, not handed to another one', (
    tester,
  ) async {
    await draw(
      tester,
      document: doc(fileType: 'JPG'),
      bytes: png,
    );

    expect(find.byKey(const ValueKey('document-image')), findsOneWidget);
  });

  testWidgets('a type the app cannot draw says so', (tester) async {
    await draw(
      tester,
      document: doc(fileType: 'HEIC'),
      bytes: png,
    );

    expect(find.byKey(const ValueKey('document-image')), findsNothing);
    expect(find.textContaining('cannot be shown in the app'), findsOneWidget);
    expect(find.textContaining('HEIC'), findsOneWidget);
  });

  testWidgets('a PDF is not treated as unshowable', (tester) async {
    // No bytes: the download is what would reach pdfx, and this stops
    // at the spinner. The point is the "cannot be shown" message is
    // not what a PDF gets.
    await draw(tester, document: doc());

    expect(find.textContaining('cannot be shown in the app'), findsNothing);
  });

  testWidgets('a document with no address says that, and offers a retry', (
    tester,
  ) async {
    await draw(tester, document: doc(url: ''));

    expect(find.text('That document has no address.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });
}
