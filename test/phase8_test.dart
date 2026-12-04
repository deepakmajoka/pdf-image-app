import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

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
import 'package:path/path.dart' as p;
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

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

  test('PdfAdvancedService.parsePageSelectionDetailed validates ranges cleanly', () {
    final valid = PdfAdvancedService.parsePageSelectionDetailed(
      '4, 12, 45-50',
      maxPages: 140,
    );
    expect(valid.error, isNull);
    expect(valid.pages, equals(<int>{4, 12, 45, 46, 47, 48, 49, 50}));

    final outOfRange = PdfAdvancedService.parsePageSelectionDetailed(
      '4, 200',
      maxPages: 140,
    );
    expect(outOfRange.error, contains('out of range'));

    final badRange = PdfAdvancedService.parsePageSelectionDetailed(
      '50-45',
      maxPages: 140,
    );
    expect(badRange.error, isNotNull);
  });

  test(
    'Fast Syncfusion disk-streamed vector organizer deletes pages from 150-page PDF in < 2s',
    () async {
      final tempDir = Directory.systemTemp.createTempSync('org_vec_150_');
      try {
        final srcFile = File(p.join(tempDir.path, 'big_150.pdf'));
        final doc = sf.PdfDocument();
        final font = sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 12);
        for (var i = 1; i <= 150; i++) {
          final pg = doc.pages.add();
          pg.graphics.drawString(
            'MarkerPage_$i',
            font,
            bounds: const ui.Rect.fromLTWH(40, 60, 300, 24),
          );
        }
        await srcFile.writeAsBytes(doc.saveSync(), flush: true);
        doc.dispose();

        final removeSet = PdfAdvancedService.parsePageSelectionDetailed(
          '4, 12, 45-50, 120-121',
          maxPages: 150,
        ).pages;
        final keptItems = [
          for (var pNum = 1; pNum <= 150; pNum++)
            if (!removeSet.contains(pNum))
              PdfOrganizerPageItem(
                originalPageNumber: pNum,
                thumbnailBytes: null,
              ),
        ];

        final service = PdfAdvancedService();
        final sw = Stopwatch()..start();
        final res = await service.rebuildOrganizedPdfToDisk(
          pdfPath: srcFile.path,
          items: keptItems,
          workRootDir: tempDir,
        );
        sw.stop();

        expect(res.usedFastVector, isTrue);
        expect(await res.outputFile.exists(), isTrue);
        expect(sw.elapsedMilliseconds, lessThan(2000));

        final loaded = sf.PdfDocument(
          inputBytes: await res.outputFile.readAsBytes(),
        );
        try {
          expect(loaded.pages.count, 140);
          final ext = sf.PdfTextExtractor(loaded);
          final fullText = ext.extractText();
          expect(fullText.contains('MarkerPage_12\r'), isFalse);
          expect(fullText.contains('MarkerPage_45'), isFalse);
          expect(fullText.contains('MarkerPage_50'), isFalse);
          expect(fullText, contains('MarkerPage_13'));
          expect(fullText, contains('MarkerPage_51'));
          expect(fullText, contains('MarkerPage_150'));
        } finally {
          loaded.dispose();
        }
      } finally {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      }
    },
  );

  testWidgets(
    'PdfOrganizerScreen Go-to-Page jump bar highlights page 125 and Delete Pages dialog supports ranges + Undo',
    (tester) async {
      final items = List.generate(
        140,
        (i) => PdfOrganizerPageItem(
          originalPageNumber: i + 1,
          thumbnailBytes: null,
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(home: PdfOrganizerScreen(initialTestItems: items)),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('140 of 140 pages kept • Drag handles to reorder'),
        findsOneWidget,
      );

      // Jump directly to page 125
      final jumpField = find.byWidgetPredicate(
        (w) =>
            w is TextField &&
            (w.decoration?.hintText?.startsWith('Go to page #') ?? false),
      );
      await tester.enterText(jumpField, '125');
      await tester.tap(find.text('Jump'));
      await tester.pumpAndSettle();

      expect(
        find.text('Position #125 (Original Page 125)'),
        findsOneWidget,
      );

      // Open Delete Pages dialog and remove '4, 12, 45-50' (8 pages)
      await tester.tap(find.text('Delete Pages'));
      await tester.pumpAndSettle();

      expect(find.text('Delete Pages by Number'), findsOneWidget);
      final rangeField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == 'Pages / Ranges',
      );
      await tester.enterText(rangeField, '4, 12, 45-50');
      await tester.pump();

      expect(
        find.text('8 page(s) will be removed • 132 page(s) will remain'),
        findsOneWidget,
      );

      await tester.tap(find.text('Delete 8'));
      await tester.pumpAndSettle();

      expect(
        find.text('132 of 140 pages kept • Drag handles to reorder'),
        findsOneWidget,
      );

      // Undo deletion via AppBar Undo or SnackBar UNDO
      await tester.tap(find.text('UNDO'));
      await tester.pumpAndSettle();

      expect(
        find.text('140 of 140 pages kept • Drag handles to reorder'),
        findsOneWidget,
      );
    },
  );
}
