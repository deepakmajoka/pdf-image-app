import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:offlineerp/features/converters/presentation/doc_to_pdf_screen.dart';
import 'package:offlineerp/features/converters/presentation/image_to_pdf_screen.dart';
import 'package:offlineerp/features/converters/presentation/pdf_to_image_screen.dart';
import 'package:offlineerp/features/converters/services/doc_to_pdf_service.dart';
import 'package:offlineerp/features/converters/services/image_to_pdf_service.dart';
import 'package:offlineerp/features/converters/services/pdf_to_image_service.dart';

Uint8List _samplePng({int width = 160, int height = 100}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(13, 148, 136));
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  test('ImageToPdfService generates valid PDF across page size/margin/orientation', () async {
    final service = ImageToPdfService();
    final buffers = <Uint8List>[
      _samplePng(width: 240, height: 160),
      _samplePng(width: 160, height: 240),
    ];

    for (final size in PdfPageSizeOption.values) {
      final pdfBytes = await service.buildPdfFromBytes(
        imageBuffers: buffers,
        pageSize: size,
        margin: PdfMarginOption.small,
        orientation: PdfOrientationOption.landscape,
        title: 'Batch Test',
      );
      expect(pdfBytes.length, greaterThan(400));
      expect(ascii.decode(pdfBytes.sublist(0, 5)), '%PDF-');
    }
  });

  test('PdfToImageService.parsePageRange parses ranges and singletons accurately', () {
    expect(
      PdfToImageService.parsePageRange('1-3, 5, 10-8, 99', 10),
      <int>{1, 2, 3, 5, 8, 9, 10},
    );
    expect(PdfToImageService.parsePageRange('abc, 0, -2', 5), isEmpty);
  });

  test('DocToPdfService parses CSV with quotes and generates TXT, MD, CSV PDFs', () async {
    final rows = DocToPdfService.parseCsv(
      'Name,Notes,Amount\n"Alice, A.","He said ""Hi""",100\nBob,Plain,200',
    );
    expect(rows.length, 3);
    expect(rows[1][0], 'Alice, A.');
    expect(rows[1][1], 'He said "Hi"');

    final service = DocToPdfService();

    final txtPdf = await service.buildPdf(
      content: 'Line 1\n\nLine 2 with "quotes" — dash.',
      format: DocInputFormat.txt,
      title: 'Text Test',
    );
    expect(ascii.decode(txtPdf.sublist(0, 5)), '%PDF-');

    final mdPdf = await service.buildPdf(
      content:
          '# Title\n\n- **Bold** and *italic* and `code`\n\n> Blockquote\n\n```dart\nvoid main() {}\n```\n\n| A | B |\n|---|---|\n| 1 | 2 |',
      format: DocInputFormat.markdown,
      title: 'Markdown Test',
    );
    expect(ascii.decode(mdPdf.sublist(0, 5)), '%PDF-');

    final csvPdf = await service.buildPdf(
      content: 'Col1,Col2,Col3\nA,B,C\nD,"E, F",G',
      format: DocInputFormat.csv,
      title: 'CSV Test',
    );
    expect(ascii.decode(csvPdf.sublist(0, 5)), '%PDF-');
  });

  testWidgets('Phase 4 converter screens render cleanly', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: ImageToPdfScreen())),
    );
    expect(find.text('Images to PDF'), findsOneWidget);

    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: PdfToImageScreen())),
    );
    expect(find.text('PDF to Images'), findsOneWidget);

    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: DocToPdfScreen())),
    );
    expect(find.text('Text / CSV / MD to PDF'), findsOneWidget);
  });
}
