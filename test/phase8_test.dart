import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:offlineerp/features/pdf_advanced/presentation/booklet_nup_screen.dart';
import 'package:offlineerp/features/pdf_advanced/presentation/pdf_header_footer_screen.dart';
import 'package:offlineerp/features/pdf_advanced/presentation/pdf_organizer_screen.dart';
import 'package:offlineerp/features/pdf_advanced/presentation/sensitive_redact_screen.dart';
import 'package:offlineerp/features/pdf_advanced/services/pdf_advanced_service.dart';
import 'package:offlineerp/features/pdf_toolkit/services/pdf_toolkit_service.dart';
import 'package:offlineerp/features/tools/domain/tool_definition.dart';

Uint8List _solidTestJpg({
  int width = 300,
  int height = 400,
  int r = 240,
  int g = 240,
  int b = 240,
}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(r, g, b));
  return Uint8List.fromList(img.encodeJpg(image, quality: 90));
}

void main() {
  test('PdfAdvancedService builds organized PDF with rotations', () async {
    final service = PdfAdvancedService();
    final p1 = PdfPageRaster(
      pageNumber: 1,
      imageBytes: _solidTestJpg(r: 220, g: 230, b: 240),
      widthPt: 595,
      heightPt: 842,
    );
    final p2 = PdfPageRaster(
      pageNumber: 2,
      imageBytes: _solidTestJpg(r: 230, g: 240, b: 220),
      widthPt: 595,
      heightPt: 842,
    );

    final out = await service.buildOrganizedPdfFromRasters(
      [(p2, 90), (p1, 180)],
      title: 'Organized Test',
    );
    expect(String.fromCharCodes(out.take(5)), '%PDF-');
    expect(out.length, greaterThan(500));
  });

  test('PdfAdvancedService burns permanent blackout boxes into pixels & PDF', () async {
    final service = PdfAdvancedService();
    final source = _solidTestJpg(width: 400, height: 400, r: 245, g: 245, b: 245);

    final flattenedJpg = await service.burnRedactionBoxesIntoImage(
      imageBytes: source,
      boxes: const [
        RedactionBox(left: 0.2, top: 0.3, width: 0.5, height: 0.2),
      ],
    );
    final decoded = img.decodeJpg(flattenedJpg)!;
    // Pixel inside redacted rectangle (50% width, 40% height) is near pure black.
    final inside = decoded.getPixel(180, 160);
    expect(inside.r.toInt(), lessThan(15));
    expect(inside.g.toInt(), lessThan(15));
    expect(inside.b.toInt(), lessThan(15));

    // Pixel outside redacted rectangle remains bright light grey.
    final outside = decoded.getPixel(20, 20);
    expect(outside.r.toInt(), greaterThan(220));

    final pdfOut = await service.redactImageToPdf(
      imageBytes: source,
      boxes: const [
        RedactionBox(left: 0.1, top: 0.1, width: 0.3, height: 0.15),
      ],
    );
    expect(String.fromCharCodes(pdfOut.take(5)), '%PDF-');
  });

  test('PdfAdvancedService builds 2-in-1 & 4-in-1 N-Up PDFs and Header/Footer PDF', () async {
    final service = PdfAdvancedService();
    final pages = List.generate(
      5,
      (idx) => PdfPageRaster(
        pageNumber: idx + 1,
        imageBytes: _solidTestJpg(),
        widthPt: 595,
        heightPt: 842,
      ),
    );

    final twoUp = await service.assembleBookletNUpPdf(
      pages: pages,
      layout: NUpLayoutMode.twoInOne,
      drawBorders: true,
    );
    final fourUp = await service.assembleBookletNUpPdf(
      pages: pages,
      layout: NUpLayoutMode.fourInOne,
      drawBorders: false,
      landscape: false,
    );
    expect(String.fromCharCodes(twoUp.take(5)), '%PDF-');
    expect(String.fromCharCodes(fourUp.take(5)), '%PDF-');

    final stamped = await service.assembleHeaderFooterPdf(
      pages: pages,
      config: const HeaderFooterConfig(
        headerLeft: 'DocForge Offline',
        footerLeft: 'Confidential',
        pageNumberPosition: PageNumberPosition.bottomCenter,
      ),
    );
    expect(String.fromCharCodes(stamped.take(5)), '%PDF-');
    expect(stamped.length, greaterThan(1000));
  });

  testWidgets('Phase 8 screens render cleanly and tools catalog includes them', (
    tester,
  ) async {
    expect(ToolCatalog.all.any((t) => t.id == 'pdf_organizer' && t.isReady), isTrue);
    expect(ToolCatalog.all.any((t) => t.id == 'pdf_redact' && t.isReady), isTrue);
    expect(ToolCatalog.all.any((t) => t.id == 'pdf_booklet' && t.isReady), isTrue);
    expect(ToolCatalog.all.any((t) => t.id == 'pdf_header_footer' && t.isReady), isTrue);

    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: PdfOrganizerScreen())),
    );
    expect(find.text('PDF Page Organizer'), findsOneWidget);

    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: SensitiveRedactScreen())),
    );
    expect(find.text('Sensitive Info Redact'), findsOneWidget);

    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: BookletNupScreen())),
    );
    expect(find.text('Booklet Print (2-in-1 / 4-in-1)'), findsOneWidget);

    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: PdfHeaderFooterScreen())),
    );
    expect(find.text('Header, Footer & Page Numbers'), findsOneWidget);
  });
}
