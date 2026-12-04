import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:offlineerp/core/router/app_router.dart';
import 'package:offlineerp/core/router/app_routes.dart';
import 'package:offlineerp/features/header_footer_editor/presentation/header_footer_editor_screen.dart';
import 'package:offlineerp/features/header_footer_editor/services/header_footer_editor_service.dart';
import 'package:offlineerp/features/tools/domain/tool_definition.dart';
import 'package:path/path.dart' as p;
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

Uint8List _createSyntheticPagePng({
  int width = 200,
  int height = 300,
  int bgR = 255,
  int bgG = 255,
  int bgB = 255,
  bool drawHeaderMark = true,
  bool drawFooterMark = true,
  bool drawBodyMark = true,
}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(bgR, bgG, bgB));

  if (drawHeaderMark) {
    // Dark ink strip inside top 10% (y: 10..22, x: 40..160)
    img.fillRect(
      image,
      x1: 40,
      y1: 10,
      x2: 160,
      y2: 22,
      color: img.ColorRgb8(15, 20, 30),
    );
  }
  if (drawBodyMark) {
    // Distinct blue body block at page center (y: 130..160)
    img.fillRect(
      image,
      x1: 50,
      y1: 130,
      x2: 150,
      y2: 160,
      color: img.ColorRgb8(30, 90, 220),
    );
  }
  if (drawFooterMark) {
    // Dark ink strip inside bottom 10% (y: 278..290, x: 40..160)
    img.fillRect(
      image,
      x1: 40,
      y1: 278,
      x2: 160,
      y2: 290,
      color: img.ColorRgb8(20, 25, 35),
    );
  }
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  group('HeaderFooterEditorService unit tests', () {
    final service = HeaderFooterEditorService();

    test('resolveTargetPages handles All, Current, and Custom Range cleanly', () {
      expect(
        HeaderFooterEditorService.resolveTargetPages(
          scopeMode: PageScopeMode.allPages,
          totalPages: 4,
        ),
        equals(<int>{1, 2, 3, 4}),
      );
      expect(
        HeaderFooterEditorService.resolveTargetPages(
          scopeMode: PageScopeMode.currentPage,
          totalPages: 4,
          currentPage: 3,
        ),
        equals(<int>{3}),
      );
      expect(
        HeaderFooterEditorService.resolveTargetPages(
          scopeMode: PageScopeMode.customRange,
          totalPages: 6,
          customRangeExpression: '2-4,6',
        ),
        equals(<int>{2, 3, 4, 6}),
      );
    });

    test('formatMarginTokens replaces {page} and {total}', () {
      expect(
        HeaderFooterEditorService.formatMarginTokens(
          'Acme Docs • Page {page} of {total}',
          pageNumber: 3,
          totalPages: 10,
        ),
        equals('Acme Docs • Page 3 of 10'),
      );
    });

    test('sampleBackgroundColor detects cream tinted page background', () async {
      final creamBytes = _createSyntheticPagePng(
        bgR: 250,
        bgG: 240,
        bgB: 210,
      );
      final sampled = await service.sampleBackgroundColor(creamBytes);
      final r = (sampled >> 16) & 0xFF;
      final g = (sampled >> 8) & 0xFF;
      final b = sampled & 0xFF;
      expect(r, closeTo(250, 2));
      expect(g, closeTo(240, 2));
      expect(b, closeTo(210, 2));
    });

    test(
      'Mode A (removeOnly) blanks top/bottom zones with Auto-Match BG while preserving body',
      () async {
        final creamPage = _createSyntheticPagePng(
          bgR: 250,
          bgG: 240,
          bgB: 210,
        );
        final res = await service.processEditablePages(
          pages: [
            EditableMarginPage(
              pageNumber: 1,
              imageBytes: creamPage,
              widthPt: 200,
              heightPt: 300,
            ),
          ],
          config: const HeaderFooterEditorConfig(
            mode: HeaderFooterActionMode.removeOnly,
            topHeaderFraction: 0.12,
            bottomFooterFraction: 0.12,
            autoMatchBackground: true,
          ),
          format: HeaderFooterOutputFormat.png,
        );

        expect(res.imagePages.length, 1);
        final decoded = img.decodeImage(res.imagePages.first.bytes)!;
        // Header pixel (100, 15) should now match cream background instead of dark ink.
        final hdrPx = decoded.getPixel(100, 15);
        expect(hdrPx.r.toInt(), closeTo(250, 4));
        expect(hdrPx.g.toInt(), closeTo(240, 4));
        expect(hdrPx.b.toInt(), closeTo(210, 4));

        // Footer pixel (100, 284) should now match cream background too.
        final ftrPx = decoded.getPixel(100, 284);
        expect(ftrPx.r.toInt(), closeTo(250, 4));
        expect(ftrPx.b.toInt(), closeTo(210, 4));

        // Body pixel (100, 145) must stay blue.
        final bodyPx = decoded.getPixel(100, 145);
        expect(bodyPx.b.toInt(), greaterThan(180));
        expect(bodyPx.r.toInt(), lessThan(80));
      },
    );

    test(
      'Mode B (replace) respects Custom Page Range and stamps {page}/{total} into PDF',
      () async {
        final page1 = _createSyntheticPagePng();
        final page2 = _createSyntheticPagePng();
        final res = await service.processEditablePages(
          pages: [
            EditableMarginPage(
              pageNumber: 1,
              imageBytes: page1,
              widthPt: 400,
              heightPt: 600,
            ),
            EditableMarginPage(
              pageNumber: 2,
              imageBytes: page2,
              widthPt: 400,
              heightPt: 600,
            ),
          ],
          config: const HeaderFooterEditorConfig(
            mode: HeaderFooterActionMode.replace,
            topHeaderFraction: 0.10,
            bottomFooterFraction: 0.10,
            headerText: 'ACME REPORT',
            footerText: 'Page {page} of {total}',
            scopeMode: PageScopeMode.customRange,
            customRangeExpression: '2',
          ),
          format: HeaderFooterOutputFormat.pdf,
        );

        expect(res.totalPages, 2);
        expect(res.editedPagesCount, 1);
        expect(res.pdfBytes, isNotNull);

        final loaded = sf.PdfDocument(inputBytes: res.pdfBytes!);
        try {
          expect(loaded.pages.count, 2);
          final extractor = sf.PdfTextExtractor(loaded);
          final norm = RegExp(r'\s+');
          final p1Text = extractor
              .extractText(startPageIndex: 0, endPageIndex: 0)
              .replaceAll(norm, ' ')
              .trim();
          final p2Text = extractor
              .extractText(startPageIndex: 1, endPageIndex: 1)
              .replaceAll(norm, ' ')
              .trim();
          expect(p1Text.contains('ACME REPORT'), isFalse);
          expect(p2Text, contains('ACME REPORT'));
          expect(p2Text, contains('Page 2 of 2'));
        } finally {
          loaded.dispose();
        }
      },
    );

    test(
      'Mode C (addOnly) keeps existing header ink intact in pixels while stamping footer',
      () async {
        final page = _createSyntheticPagePng();
        final resPng = await service.processEditablePages(
          pages: [
            EditableMarginPage(
              pageNumber: 1,
              imageBytes: page,
              widthPt: 400,
              heightPt: 600,
            ),
          ],
          config: const HeaderFooterEditorConfig(
            mode: HeaderFooterActionMode.addOnly,
            topHeaderFraction: 0.12,
            bottomFooterFraction: 0.12,
            headerText: '',
            footerText: 'Draft {page}',
          ),
          format: HeaderFooterOutputFormat.png,
        );

        final decoded = img.decodeImage(resPng.imagePages.first.bytes)!;
        // Original dark header mark at (100, 15) must remain dark (not blanked).
        final hdrPx = decoded.getPixel(100, 15);
        expect(hdrPx.r.toInt(), lessThan(40));
        expect(hdrPx.g.toInt(), lessThan(40));
        expect(hdrPx.b.toInt(), lessThan(45));
      },
    );

    test(
      'Smart Watermark Blanker turns faint grey & colored stamps white while keeping black ink crisp',
      () async {
        final raw = img.Image(width: 200, height: 200);
        img.fill(raw, color: img.ColorRgb8(255, 255, 255));
        // Dark black question text pixel region
        img.fillRect(
          raw,
          x1: 20,
          y1: 20,
          x2: 60,
          y2: 40,
          color: img.ColorRgb8(15, 18, 22),
        );
        // Light grey watermark strip
        img.fillRect(
          raw,
          x1: 80,
          y1: 80,
          x2: 140,
          y2: 100,
          color: img.ColorRgb8(195, 195, 195),
        );
        // Pink/coral translucent watermark stamp
        img.fillRect(
          raw,
          x1: 80,
          y1: 120,
          x2: 140,
          y2: 140,
          color: img.ColorRgb8(235, 160, 160),
        );

        final cleanedBytes = await service.renderCleanedPreviewPage(
          imageBytes: Uint8List.fromList(img.encodePng(raw)),
          pageNumber: 1,
          config: const HeaderFooterEditorConfig(
            mode: HeaderFooterActionMode.addOnly,
            topHeaderFraction: 0.0,
            bottomFooterFraction: 0.0,
            removeWatermark: true,
            watermarkStrength: 0.60,
          ),
        );

        final decoded = img.decodeImage(cleanedBytes)!;
        final textPx = decoded.getPixel(40, 30);
        expect(textPx.r.toInt(), lessThan(50));
        expect(textPx.g.toInt(), lessThan(50));

        final greyWmPx = decoded.getPixel(110, 90);
        expect(greyWmPx.r.toInt(), greaterThan(245));
        expect(greyWmPx.g.toInt(), greaterThan(245));
        expect(greyWmPx.b.toInt(), greaterThan(245));

        final colorWmPx = decoded.getPixel(110, 130);
        expect(colorWmPx.r.toInt(), greaterThan(245));
        expect(colorWmPx.g.toInt(), greaterThan(245));
        expect(colorWmPx.b.toInt(), greaterThan(245));
      },
    );

    test(
      'Custom ManualBlankBox whites out stubborn logo area without touching body text',
      () async {
        final page = _createSyntheticPagePng(width: 200, height: 300);
        // Put a dark blue body block at center (50..150, 130..160) and paint a logo corner at (155..190, 200..240)
        final raw = img.decodeImage(page)!;
        img.fillRect(
          raw,
          x1: 155,
          y1: 200,
          x2: 190,
          y2: 240,
          color: img.ColorRgb8(200, 30, 30),
        );

        final cleanedBytes = await service.renderCleanedPreviewPage(
          imageBytes: Uint8List.fromList(img.encodePng(raw)),
          pageNumber: 1,
          config: const HeaderFooterEditorConfig(
            mode: HeaderFooterActionMode.addOnly,
            topHeaderFraction: 0.0,
            bottomFooterFraction: 0.0,
            manualBlankBoxes: [
              ManualBlankBox(
                leftFrac: 0.75,
                topFrac: 0.65,
                rightFrac: 0.98,
                bottomFrac: 0.85,
              ),
            ],
          ),
        );

        final decoded = img.decodeImage(cleanedBytes)!;
        final logoPx = decoded.getPixel(172, 220);
        expect(logoPx.r.toInt(), greaterThan(245));
        expect(logoPx.g.toInt(), greaterThan(245));
        expect(logoPx.b.toInt(), greaterThan(245));

        final bodyPx = decoded.getPixel(100, 145);
        expect(bodyPx.b.toInt(), greaterThan(180));
        expect(bodyPx.r.toInt(), lessThan(80));
      },
    );

    test(
      'Zero-RAM Vector processPdfToDisk writes modified PDF via IOSink and cleans temp dir',
      () async {
        final tempRoot = Directory.systemTemp.createTempSync('hf_vec_test_');
        try {
          final inputPdf = File(p.join(tempRoot.path, 'input_multi.pdf'));
          final doc = sf.PdfDocument();
          final font = sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 12);
          final p1 = doc.pages.add();
          p1.graphics.drawString(
            'Page 1 Body',
            font,
            bounds: const ui.Rect.fromLTWH(40, 200, 300, 24),
          );
          final p2 = doc.pages.add();
          p2.graphics.drawString(
            'Page 2 Body',
            font,
            bounds: const ui.Rect.fromLTWH(40, 200, 300, 24),
          );
          await inputPdf.writeAsBytes(doc.saveSync(), flush: true);
          doc.dispose();

          final result = await service.processPdfToDisk(
            pdfPath: inputPdf.path,
            workRootDir: tempRoot,
            config: const HeaderFooterEditorConfig(
              mode: HeaderFooterActionMode.replace,
              topHeaderFraction: 0.08,
              bottomFooterFraction: 0.08,
              headerText: 'STREAMED DOC',
              footerText: 'Page {page} of {total}',
              scopeMode: PageScopeMode.customRange,
              customRangeExpression: '2',
            ),
            format: HeaderFooterOutputFormat.pdf,
          );

          expect(result.outputPdfFile, isNotNull);
          expect(await result.outputPdfFile!.exists(), isTrue);
          expect(result.pdfBytes, isNull); // Zero-RAM: no bytes cached on result
          expect(result.totalPages, 2);
          expect(result.editedPagesCount, 1);

          // Working dir should have been cleaned up in finally
          final leftoverWorkDirs = tempRoot
              .listSync()
              .whereType<Directory>()
              .where((d) => p.basename(d.path).startsWith('docforge_hf_work_'));
          expect(leftoverWorkDirs, isEmpty);

          final outBytes = await result.outputPdfFile!.readAsBytes();
          final loaded = sf.PdfDocument(inputBytes: outBytes);
          try {
            final ext = sf.PdfTextExtractor(loaded);
            final norm = RegExp(r'\s+');
            final txt1 = ext
                .extractText(startPageIndex: 0, endPageIndex: 0)
                .replaceAll(norm, ' ');
            final txt2 = ext
                .extractText(startPageIndex: 1, endPageIndex: 1)
                .replaceAll(norm, ' ');
            expect(txt1.contains('STREAMED DOC'), isFalse);
            expect(txt2, contains('STREAMED DOC'));
            expect(txt2, contains('Page 2 of 2'));
          } finally {
            loaded.dispose();
          }
        } finally {
          if (tempRoot.existsSync()) {
            tempRoot.deleteSync(recursive: true);
          }
        }
      },
    );

    test(
      'Zero-RAM processImageFilesToDisk cleans images 1-at-a-time and streams PDF to disk',
      () async {
        final tempRoot = Directory.systemTemp.createTempSync('hf_img_test_');
        try {
          final img1File = File(p.join(tempRoot.path, 'scan1.png'));
          final img2File = File(p.join(tempRoot.path, 'scan2.png'));
          await img1File.writeAsBytes(_createSyntheticPagePng(), flush: true);
          await img2File.writeAsBytes(_createSyntheticPagePng(), flush: true);

          final result = await service.processImageFilesToDisk(
            imageInputs: [
              (path: img1File.path, widthPt: 400, heightPt: 600),
              (path: img2File.path, widthPt: 400, heightPt: 600),
            ],
            workRootDir: tempRoot,
            config: const HeaderFooterEditorConfig(
              mode: HeaderFooterActionMode.replace,
              topHeaderFraction: 0.1,
              bottomFooterFraction: 0.1,
              removeWatermark: true,
              watermarkStrength: 0.55,
              headerText: 'CLEANED DISK PDF',
              footerText: 'Sheet {page}/{total}',
            ),
            format: HeaderFooterOutputFormat.pdf,
          );

          expect(result.outputPdfFile, isNotNull);
          expect(await result.outputPdfFile!.exists(), isTrue);
          expect(result.pdfBytes, isNull);
          expect(result.totalPages, 2);

          final leftoverWorkDirs = tempRoot
              .listSync()
              .whereType<Directory>()
              .where(
                (d) => p.basename(d.path).startsWith('docforge_hfi_work_'),
              );
          expect(leftoverWorkDirs, isEmpty);

          final loaded = sf.PdfDocument(
            inputBytes: await result.outputPdfFile!.readAsBytes(),
          );
          try {
            expect(loaded.pages.count, 2);
            final txt = sf.PdfTextExtractor(
              loaded,
            ).extractText().replaceAll(RegExp(r'\s+'), ' ');
            expect(txt, contains('CLEANED DISK PDF'));
            expect(txt, contains('Sheet 2/2'));
          } finally {
            loaded.dispose();
          }
        } finally {
          if (tempRoot.existsSync()) {
            tempRoot.deleteSync(recursive: true);
          }
        }
      },
    );
  });

  group('Header & Footer Editor catalog, route & widget tests', () {
    test('ToolCatalog includes header_footer_editor and AppRouter resolves route', () {
      final tool = ToolCatalog.all.firstWhere(
        (t) => t.id == 'header_footer_editor',
      );
      expect(tool.route, AppRoutes.headerFooterEditor);
      expect(tool.isReady, isTrue);

      final route = AppRouter.onGenerateRoute(
        const RouteSettings(name: AppRoutes.headerFooterEditor),
      );
      expect(route, isA<MaterialPageRoute<void>>());
    });

    testWidgets('HeaderFooterEditorScreen renders cleanly with controls', (
      tester,
    ) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: HeaderFooterEditorScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Header & Footer Editor'), findsOneWidget);
      expect(find.text('Pick PDF'), findsOneWidget);
      expect(find.text('Pick Images'), findsOneWidget);
    });
  });
}
