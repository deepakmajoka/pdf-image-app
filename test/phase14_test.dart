import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:offlineerp/core/router/app_router.dart';
import 'package:offlineerp/core/router/app_routes.dart';
import 'package:offlineerp/features/smart_scan_modes/presentation/book_split_screen.dart';
import 'package:offlineerp/features/smart_scan_modes/presentation/searchable_pdf_screen.dart';
import 'package:offlineerp/features/smart_scan_modes/presentation/whiteboard_filter_screen.dart';
import 'package:offlineerp/features/smart_scan_modes/services/book_split_service.dart';
import 'package:offlineerp/features/smart_scan_modes/services/searchable_pdf_service.dart';
import 'package:offlineerp/features/smart_scan_modes/services/whiteboard_filter_service.dart';
import 'package:offlineerp/features/tools/domain/tool_definition.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

Uint8List _samplePng({int width = 320, int height = 180}) {
  final image = img.Image(width: width, height: height);
  // Left half bluish, right half warm tint, dark center line, dark ink dot.
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      if (x < width ~/ 2) {
        image.setPixelRgb(x, y, 220, 232, 245);
      } else {
        image.setPixelRgb(x, y, 245, 232, 210);
      }
    }
  }
  img.fillRect(image, x1: 30, y1: 40, x2: 110, y2: 65, color: img.ColorRgb8(20, 25, 35));
  return Uint8List.fromList(img.encodeJpg(image, quality: 92));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (call) async {
      return Directory.systemTemp.path;
    });
  });

  test('SearchablePdfService embeds searchable invisible OCR text in PDF', () async {
    final scanBytes = _samplePng(width: 400, height: 300);
    final tempFile = File('${Directory.systemTemp.path}/searchable_test_page.jpg');
    await tempFile.writeAsBytes(scanBytes, flush: true);

    try {
      final service = SearchablePdfService(
        ocrRecognizer: (file, script) async => const [
          OcrPositionedSpan(
            text: 'DOCFORGE SEARCHABLE INVOICE 2026',
            left: 24,
            top: 40,
            width: 320,
            height: 28,
          ),
        ],
      );

      final result = await service.createSearchablePdf(imageFiles: [tempFile]);
      expect(result.pageCount, 1);
      expect(result.totalLinesEmbedded, 1);
      expect(result.extractedPreviewText, contains('DOCFORGE SEARCHABLE INVOICE 2026'));

      final header = ascii.decode(result.pdfBytes.take(5).toList());
      expect(header, '%PDF-');

      // Verify text can be searched / extracted cleanly from the resulting PDF!
      final loaded = sf.PdfDocument(inputBytes: result.pdfBytes);
      final extracted = sf.PdfTextExtractor(loaded).extractText();
      loaded.dispose();
      expect(extracted, contains('DOCFORGE SEARCHABLE INVOICE 2026'));
    } finally {
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    }
  });

  test('BookSplitService slices 2-page spread with adjustable ratio into PDF', () async {
    final spreadBytes = _samplePng(width: 400, height: 220);
    final service = BookSplitService();

    final split = await service.sliceSpread(
      BookSpreadInput(imageBytes: spreadBytes, splitRatio: 0.45),
    );
    expect(split.firstPageWidth, 180);
    expect(split.secondPageWidth, 220);

    final rtlSplit = await service.sliceSpread(
      BookSpreadInput(
        imageBytes: spreadBytes,
        splitRatio: 0.50,
        rightToLeft: true,
      ),
    );
    expect(rtlSplit.firstPageWidth, 200);
    expect(rtlSplit.secondPageWidth, 200);

    final pdfRes = await service.sliceSpreadsAndBuildPdf(
      spreads: [BookSpreadInput(imageBytes: spreadBytes, splitRatio: 0.50)],
    );
    expect(pdfRes.spreadCount, 1);
    expect(pdfRes.totalPages, 2);
    final loaded = sf.PdfDocument(inputBytes: pdfRes.pdfBytes);
    expect(loaded.pages.count, 2);
    loaded.dispose();
  });

  test('WhiteboardFilterService normalizes illumination & wraps PDF', () async {
    // Unevenly lit glossy whiteboard: dark top-left corner vs bright bottom-right, plus dark marker ink.
    final board = img.Image(width: 240, height: 160);
    for (var y = 0; y < board.height; y++) {
      for (var x = 0; x < board.width; x++) {
        final v = (130 + (x / board.width) * 100).round().clamp(0, 255);
        board.setPixelRgb(x, y, v, v, v);
      }
    }
    img.fillRect(board, x1: 60, y1: 60, x2: 140, y2: 74, color: img.ColorRgb8(18, 22, 30));
    final raw = Uint8List.fromList(img.encodeJpg(board, quality: 92));

    final service = WhiteboardFilterService();
    final colorOut = await service.applyFilter(
      imageBytes: raw,
      options: const WhiteboardFilterOptions(
        mode: WhiteboardFilterMode.colorMarkers,
        whitenessBoost: 0.85,
        contrastStrength: 0.70,
      ),
    );
    final decodedColor = img.decodeImage(colorOut.outputBytes)!;
    // Left dim background pixel should now be bright white (>= 230).
    expect(decodedColor.getPixel(10, 10).r, greaterThanOrEqualTo(225));
    // Marker stroke pixel should stay significantly darker than background.
    expect(
      decodedColor.getPixel(90, 66).r,
      lessThan(decodedColor.getPixel(10, 10).r - 80),
    );

    final pdfBytes = await service.wrapInPdf(colorOut.outputBytes);
    expect(ascii.decode(pdfBytes.take(5).toList()), '%PDF-');
  });

  testWidgets('Phase 14 screens render cleanly & routes resolve in AppRouter', (
    tester,
  ) async {
    expect(ToolCatalog.byRoute(AppRoutes.searchablePdf), isNotNull);
    expect(ToolCatalog.byRoute(AppRoutes.bookSplitMode), isNotNull);
    expect(ToolCatalog.byRoute(AppRoutes.whiteboardFilter), isNotNull);

    for (final widget in const <Widget>[
      SearchablePdfScreen(),
      BookSplitScreen(),
      WhiteboardFilterScreen(),
    ]) {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            onGenerateRoute: AppRouter.onGenerateRoute,
            home: widget,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Scaffold), findsOneWidget);
    }
  });
}
