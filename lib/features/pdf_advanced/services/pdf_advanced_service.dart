import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfx/pdfx.dart' as pdfx;

import '../../../core/utils/pdf_error_helper.dart';
import '../../pdf_toolkit/services/pdf_toolkit_service.dart';

/// Page item displayed in PDF Page Organizer (tracks order + rotation angle).
class PdfOrganizerPageItem {
  const PdfOrganizerPageItem({
    required this.originalPageNumber,
    required this.thumbnailBytes,
    this.rotationDegrees = 0,
  });

  final int originalPageNumber;
  final Uint8List? thumbnailBytes;

  /// Clockwise rotation in degrees: `0`, `90`, `180`, or `270`.
  final int rotationDegrees;

  PdfOrganizerPageItem copyWith({
    int? originalPageNumber,
    Uint8List? thumbnailBytes,
    int? rotationDegrees,
  }) {
    return PdfOrganizerPageItem(
      originalPageNumber: originalPageNumber ?? this.originalPageNumber,
      thumbnailBytes: thumbnailBytes ?? this.thumbnailBytes,
      rotationDegrees: (rotationDegrees ?? this.rotationDegrees) % 360,
    );
  }
}

/// Normalized blackout box (`0.0 .. 1.0` relative to page or image bounds).
class RedactionBox {
  const RedactionBox({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
    this.pageNumber = 1,
    this.colorValue = 0xFF000000,
  });

  final double left;
  final double top;
  final double width;
  final double height;
  final int pageNumber;
  final int colorValue;
}

/// N-Up booklet layout options.
enum NUpLayoutMode {
  twoInOne(2, label: '2-in-1 (Side-by-Side)'),
  fourInOne(4, label: '4-in-1 (2×2 Grid)');

  const NUpLayoutMode(this.pagesPerSheet, {required this.label});

  final int pagesPerSheet;
  final String label;
}

/// Placement options for "Page X of Y" numbering.
enum PageNumberPosition {
  bottomCenter('Bottom Center'),
  bottomRight('Bottom Right'),
  topRight('Top Right'),
  none('Hidden');

  const PageNumberPosition(this.label);

  final String label;
}

/// Configuration for Header, Footer & Page Numbers stamping.
class HeaderFooterConfig {
  const HeaderFooterConfig({
    this.headerLeft = '',
    this.headerCenter = '',
    this.headerRight = '',
    this.footerLeft = '',
    this.footerCenter = '',
    this.footerRight = '',
    this.pageNumberPosition = PageNumberPosition.bottomCenter,
    this.fontSize = 10,
    this.textColorValue = 0xFF1E293B,
    this.addSoftBand = true,
  });

  final String headerLeft;
  final String headerCenter;
  final String headerRight;
  final String footerLeft;
  final String footerCenter;
  final String footerRight;
  final PageNumberPosition pageNumberPosition;
  final double fontSize;
  final int textColorValue;
  final bool addSoftBand;
}

/// Offline Phase 8 PDF service: Organize, Redact, N-Up Booklet, Header/Footer.
class PdfAdvancedService {
  static const double _maxRenderDimension = 2800;

  /// Loads all pages from [pdfPath] sequentially and produces lightweight thumbnails.
  Future<List<PdfOrganizerPageItem>> inspectAllPages(
    String pdfPath, {
    void Function(int current, int total)? onProgress,
  }) async {
    await PdfErrorHelper.validatePdfFile(pdfPath);
    final doc = await pdfx.PdfDocument.openFile(pdfPath);
    final items = <PdfOrganizerPageItem>[];
    try {
      final total = doc.pagesCount;
      for (var p = 1; p <= total; p++) {
        final page = await doc.getPage(p);
        try {
          final scale = 220.0 / math.max(page.width, 1);
          final w = math.max(56.0, page.width * scale);
          final h = math.max(56.0, page.height * scale);
          final rendered = await page.render(
            width: w,
            height: h,
            format: pdfx.PdfPageImageFormat.jpeg,
            backgroundColor: '#FFFFFF',
            quality: 75,
          );
          items.add(
            PdfOrganizerPageItem(
              originalPageNumber: p,
              thumbnailBytes: rendered?.bytes,
            ),
          );
        } finally {
          await page.close();
        }
        onProgress?.call(p, total);
      }
      return items;
    } finally {
      await doc.close();
    }
  }

  /// Renders a single PDF page cleanly for interactive redaction or preview.
  Future<PdfPageRaster?> renderPageForEditor(
    String pdfPath,
    int pageNumber, {
    int dpi = 160,
  }) async {
    await PdfErrorHelper.validatePdfFile(pdfPath);
    final doc = await pdfx.PdfDocument.openFile(pdfPath);
    try {
      if (pageNumber < 1 || pageNumber > doc.pagesCount) return null;
      final page = await doc.getPage(pageNumber);
      try {
        return _renderPdfPage(page, pageNumber, dpi);
      } finally {
        await page.close();
      }
    } finally {
      await doc.close();
    }
  }

  /// Returns total page count of [pdfPath] after validating it.
  Future<int> getPageCount(String pdfPath) async {
    await PdfErrorHelper.validatePdfFile(pdfPath);
    final doc = await pdfx.PdfDocument.openFile(pdfPath);
    try {
      return doc.pagesCount;
    } finally {
      await doc.close();
    }
  }

  /// Rebuilds a PDF using [items] order, omitting deleted pages and applying rotations.
  Future<Uint8List> rebuildOrganizedPdf({
    required String pdfPath,
    required List<PdfOrganizerPageItem> items,
    int renderDpi = 175,
    void Function(int current, int total)? onProgress,
    String? title,
  }) async {
    if (items.isEmpty) {
      throw ArgumentError('Keep at least one page before saving.');
    }

    await PdfErrorHelper.validatePdfFile(pdfPath);
    final doc = await pdfx.PdfDocument.openFile(pdfPath);
    final rotatedPages = <(PdfPageRaster, int)>[];

    try {
      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        if (item.originalPageNumber < 1 ||
            item.originalPageNumber > doc.pagesCount) {
          continue;
        }
        final page = await doc.getPage(item.originalPageNumber);
        try {
          final raster = await _renderPdfPage(
            page,
            item.originalPageNumber,
            renderDpi,
          );
          if (raster != null) {
            rotatedPages.add((raster, item.rotationDegrees % 360));
          }
        } finally {
          await page.close();
        }
        onProgress?.call(i + 1, items.length);
      }
    } finally {
      await doc.close();
    }

    return buildOrganizedPdfFromRasters(rotatedPages, title: title);
  }

  /// Rotates rasters inside `Isolate.run` and builds an ordered PDF cleanly.
  Future<Uint8List> buildOrganizedPdfFromRasters(
    List<(PdfPageRaster raster, int rotationDegrees)> pages, {
    String? title,
  }) async {
    if (pages.isEmpty) {
      throw ArgumentError('No pages available to rebuild PDF.');
    }

    final doc = pw.Document(
      title: title?.trim().isNotEmpty == true ? title!.trim() : 'Organized PDF',
      creator: 'DocForge Offline',
    );

    for (final entry in pages) {
      final raster = entry.$1;
      final angle = ((entry.$2 % 360) + 360) % 360;

      Uint8List finalBytes = raster.imageBytes;
      double pageW = raster.widthPt;
      double pageH = raster.heightPt;

      if (angle != 0) {
        finalBytes = await Isolate.run(() {
          final decoded = img.decodeImage(raster.imageBytes);
          if (decoded == null) return raster.imageBytes;
          final rotated = img.copyRotate(decoded, angle: angle);
          return Uint8List.fromList(img.encodeJpg(rotated, quality: 91));
        });
        if (angle == 90 || angle == 270) {
          pageW = raster.heightPt;
          pageH = raster.widthPt;
        }
      }

      final memImg = pw.MemoryImage(finalBytes);
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat(pageW, pageH),
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Image(memImg, fit: pw.BoxFit.fill),
        ),
      );
    }

    return Uint8List.fromList(await doc.save());
  }

  /// Flattens solid blackout boxes directly onto image pixels so hidden details
  /// cannot be recovered or copied.
  Future<Uint8List> burnRedactionBoxesIntoImage({
    required Uint8List imageBytes,
    required List<RedactionBox> boxes,
    int jpgQuality = 93,
  }) async {
    if (imageBytes.isEmpty) {
      throw ArgumentError('Image bytes cannot be empty.');
    }
    if (boxes.isEmpty) {
      return imageBytes;
    }

    final boxSpecs = boxes
        .map(
          (b) => (
            left: b.left.clamp(0.0, 1.0),
            top: b.top.clamp(0.0, 1.0),
            width: b.width.clamp(0.0, 1.0),
            height: b.height.clamp(0.0, 1.0),
            r: (b.colorValue >> 16) & 0xff,
            g: (b.colorValue >> 8) & 0xff,
            b: b.colorValue & 0xff,
          ),
        )
        .toList();

    return Isolate.run(() {
      final decoded = img.decodeImage(imageBytes);
      if (decoded == null) {
        throw const FormatException('Unable to decode image for redaction.');
      }
      final canvas = img.bakeOrientation(decoded);
      final w = canvas.width;
      final h = canvas.height;

      for (final box in boxSpecs) {
        final x1 = (box.left * w).floor().clamp(0, w - 1);
        final y1 = (box.top * h).floor().clamp(0, h - 1);
        final x2 = ((box.left + box.width) * w).ceil().clamp(0, w - 1);
        final y2 = ((box.top + box.height) * h).ceil().clamp(0, h - 1);
        img.fillRect(
          canvas,
          x1: math.min(x1, x2),
          y1: math.min(y1, y2),
          x2: math.max(x1, x2),
          y2: math.max(y1, y2),
          color: img.ColorRgb8(box.r, box.g, box.b),
        );
      }

      return Uint8List.fromList(img.encodeJpg(canvas, quality: jpgQuality));
    });
  }

  /// Wraps a flattened redacted image inside a single-page PDF.
  Future<Uint8List> redactImageToPdf({
    required Uint8List imageBytes,
    required List<RedactionBox> boxes,
    String? title,
  }) async {
    final flattenedJpg = await burnRedactionBoxesIntoImage(
      imageBytes: imageBytes,
      boxes: boxes,
    );
    final dims = await Isolate.run(() {
      final decoded = img.decodeImage(flattenedJpg);
      return (decoded?.width ?? 1000, decoded?.height ?? 1400);
    });

    final doc = pw.Document(
      title: title?.trim().isNotEmpty == true ? title!.trim() : 'Redacted PDF',
      creator: 'DocForge Offline',
    );
    final memImg = pw.MemoryImage(flattenedJpg);
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat(dims.$1.toDouble(), dims.$2.toDouble()),
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Image(memImg, fit: pw.BoxFit.fill),
      ),
    );
    return Uint8List.fromList(await doc.save());
  }

  /// Renders all PDF pages sequentially, permanently burns redaction boxes into
  /// page rasters, and returns a flattened non-copyable PDF.
  Future<Uint8List> redactPdf({
    required String pdfPath,
    required Map<int, List<RedactionBox>> boxesByPage,
    int renderDpi = 190,
    void Function(int current, int total)? onProgress,
    String? title,
  }) async {
    final totalBoxes = boxesByPage.values.fold<int>(
      0,
      (sum, list) => sum + list.length,
    );
    if (totalBoxes == 0) {
      throw ArgumentError('Draw at least one blackout box before exporting.');
    }

    await PdfErrorHelper.validatePdfFile(pdfPath);
    final doc = await pdfx.PdfDocument.openFile(pdfPath);
    final outPdf = pw.Document(
      title: title?.trim().isNotEmpty == true ? title!.trim() : 'Redacted PDF',
      creator: 'DocForge Offline',
    );

    try {
      final total = doc.pagesCount;
      for (var p = 1; p <= total; p++) {
        final page = await doc.getPage(p);
        try {
          final raster = await _renderPdfPage(page, p, renderDpi);
          if (raster != null) {
            final pageBoxes = boxesByPage[p] ?? const <RedactionBox>[];
            final finalBytes = pageBoxes.isEmpty
                ? raster.imageBytes
                : await burnRedactionBoxesIntoImage(
                    imageBytes: raster.imageBytes,
                    boxes: pageBoxes,
                  );
            final memImg = pw.MemoryImage(finalBytes);
            outPdf.addPage(
              pw.Page(
                pageFormat: PdfPageFormat(raster.widthPt, raster.heightPt),
                margin: pw.EdgeInsets.zero,
                build: (_) => pw.Image(memImg, fit: pw.BoxFit.fill),
              ),
            );
          }
        } finally {
          await page.close();
        }
        onProgress?.call(p, total);
      }
    } finally {
      await doc.close();
    }

    return Uint8List.fromList(await outPdf.save());
  }

  /// Generates a 2-in-1 or 4-in-1 A4 booklet print PDF from [pdfPath].
  Future<Uint8List> buildBookletNUpPdf({
    required String pdfPath,
    required NUpLayoutMode layout,
    bool drawBorders = true,
    bool landscape = true,
    double spacingPt = 10,
    int renderDpi = 165,
    void Function(int current, int total)? onProgress,
    String? title,
  }) async {
    await PdfErrorHelper.validatePdfFile(pdfPath);
    final doc = await pdfx.PdfDocument.openFile(pdfPath);
    final rasters = <PdfPageRaster>[];

    try {
      final total = doc.pagesCount;
      for (var p = 1; p <= total; p++) {
        final page = await doc.getPage(p);
        try {
          final raster = await _renderPdfPage(page, p, renderDpi);
          if (raster != null) {
            rasters.add(raster);
          }
        } finally {
          await page.close();
        }
        onProgress?.call(p, total);
      }
    } finally {
      await doc.close();
    }

    return assembleBookletNUpPdf(
      pages: rasters,
      layout: layout,
      drawBorders: drawBorders,
      landscape: landscape,
      spacingPt: spacingPt,
      title: title,
    );
  }

  /// Combines [pages] into 2-in-1 or 4-in-1 A4 print sheets cleanly.
  Future<Uint8List> assembleBookletNUpPdf({
    required List<PdfPageRaster> pages,
    required NUpLayoutMode layout,
    bool drawBorders = true,
    bool landscape = true,
    double spacingPt = 10,
    String? title,
  }) async {
    if (pages.isEmpty) {
      throw ArgumentError('No pages available for booklet layout.');
    }

    final doc = pw.Document(
      title: title?.trim().isNotEmpty == true
          ? title!.trim()
          : 'Booklet N-Up PDF',
      creator: 'DocForge Offline',
    );

    final sheetFormat = landscape
        ? PdfPageFormat.a4.landscape
        : PdfPageFormat.a4;
    const sheetMargin = 18.0;
    final perSheet = layout.pagesPerSheet;
    final cols = layout == NUpLayoutMode.twoInOne
        ? (landscape ? 2 : 1)
        : 2;
    final rows = layout == NUpLayoutMode.twoInOne
        ? (landscape ? 1 : 2)
        : 2;

    for (var i = 0; i < pages.length; i += perSheet) {
      final chunk = pages.sublist(
        i,
        math.min(i + perSheet, pages.length),
      );
      final chunkImages = chunk
          .map((r) => pw.MemoryImage(r.imageBytes))
          .toList(growable: false);

      doc.addPage(
        pw.Page(
          pageFormat: sheetFormat,
          margin: const pw.EdgeInsets.all(sheetMargin),
          build: (_) {
            return pw.Column(
              children: List.generate(rows, (r) {
                return pw.Expanded(
                  child: pw.Padding(
                    padding: pw.EdgeInsets.only(
                      bottom: r == rows - 1 ? 0 : spacingPt,
                    ),
                    child: pw.Row(
                      children: List.generate(cols, (c) {
                        final cellIndex = r * cols + c;
                        final hasPage = cellIndex < chunkImages.length;
                        return pw.Expanded(
                          child: pw.Padding(
                            padding: pw.EdgeInsets.only(
                              right: c == cols - 1 ? 0 : spacingPt,
                            ),
                            child: hasPage
                                ? pw.Container(
                                    decoration: drawBorders
                                        ? pw.BoxDecoration(
                                            border: pw.Border.all(
                                              color: PdfColors.grey500,
                                              width: 0.75,
                                            ),
                                          )
                                        : null,
                                    padding: drawBorders
                                        ? const pw.EdgeInsets.all(2)
                                        : pw.EdgeInsets.zero,
                                    child: pw.Center(
                                      child: pw.Image(
                                        chunkImages[cellIndex],
                                        fit: pw.BoxFit.contain,
                                      ),
                                    ),
                                  )
                                : pw.SizedBox.expand(),
                          ),
                        );
                      }),
                    ),
                  ),
                );
              }),
            );
          },
        ),
      );
    }

    return Uint8List.fromList(await doc.save());
  }

  /// Stamps Header, Footer & "Page X of Y" onto every page of [pdfPath].
  Future<Uint8List> applyHeaderFooterAndPageNumbers({
    required String pdfPath,
    required HeaderFooterConfig config,
    int renderDpi = 180,
    void Function(int current, int total)? onProgress,
    String? title,
  }) async {
    await PdfErrorHelper.validatePdfFile(pdfPath);
    final doc = await pdfx.PdfDocument.openFile(pdfPath);
    final rasters = <PdfPageRaster>[];

    try {
      final total = doc.pagesCount;
      for (var p = 1; p <= total; p++) {
        final page = await doc.getPage(p);
        try {
          final raster = await _renderPdfPage(page, p, renderDpi);
          if (raster != null) {
            rasters.add(raster);
          }
        } finally {
          await page.close();
        }
        onProgress?.call(p, total);
      }
    } finally {
      await doc.close();
    }

    return assembleHeaderFooterPdf(
      pages: rasters,
      config: config,
      title: title,
    );
  }

  /// Stamps [config] header/footer text and "Page X of Y" onto [pages].
  Future<Uint8List> assembleHeaderFooterPdf({
    required List<PdfPageRaster> pages,
    required HeaderFooterConfig config,
    String? title,
  }) async {
    if (pages.isEmpty) {
      throw ArgumentError('No pages available to stamp.');
    }

    final doc = pw.Document(
      title: title?.trim().isNotEmpty == true
          ? title!.trim()
          : 'Numbered PDF',
      creator: 'DocForge Offline',
    );
    final total = pages.length;
    final textColor = PdfColor.fromInt(config.textColorValue);
    final textStyle = pw.TextStyle(
      fontSize: config.fontSize.clamp(7.0, 20.0),
      color: textColor,
      fontWeight: pw.FontWeight.bold,
    );

    final hLeft = _sanitizeAscii(config.headerLeft.trim());
    final hCenter = _sanitizeAscii(config.headerCenter.trim());
    final hRightRaw = _sanitizeAscii(config.headerRight.trim());
    final fLeft = _sanitizeAscii(config.footerLeft.trim());
    final fCenterRaw = _sanitizeAscii(config.footerCenter.trim());
    final fRightRaw = _sanitizeAscii(config.footerRight.trim());

    for (var i = 0; i < total; i++) {
      final raster = pages[i];
      final pageNum = i + 1;
      final pageLabel = 'Page $pageNum of $total';
      final pageImg = pw.MemoryImage(raster.imageBytes);

      final headerRight =
          config.pageNumberPosition == PageNumberPosition.topRight
          ? (hRightRaw.isEmpty ? pageLabel : '$hRightRaw  •  $pageLabel')
          : hRightRaw;
      final footerCenter =
          config.pageNumberPosition == PageNumberPosition.bottomCenter
          ? (fCenterRaw.isEmpty ? pageLabel : '$fCenterRaw  •  $pageLabel')
          : fCenterRaw;
      final footerRight =
          config.pageNumberPosition == PageNumberPosition.bottomRight
          ? (fRightRaw.isEmpty ? pageLabel : '$fRightRaw  •  $pageLabel')
          : fRightRaw;

      final hasHeader =
          hLeft.isNotEmpty || hCenter.isNotEmpty || headerRight.isNotEmpty;
      final hasFooter =
          fLeft.isNotEmpty || footerCenter.isNotEmpty || footerRight.isNotEmpty;

      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat(raster.widthPt, raster.heightPt),
          margin: pw.EdgeInsets.zero,
          build: (_) {
            return pw.Stack(
              children: [
                pw.Positioned.fill(
                  child: pw.Image(pageImg, fit: pw.BoxFit.fill),
                ),
                if (hasHeader)
                  pw.Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: pw.Container(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 10,
                      ),
                      color: config.addSoftBand
                          ? const PdfColor(1, 1, 1, 0.85)
                          : null,
                      child: pw.Row(
                        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                        children: [
                          pw.Expanded(
                            child: pw.Text(hLeft, style: textStyle),
                          ),
                          pw.Expanded(
                            child: pw.Text(
                              hCenter,
                              style: textStyle,
                              textAlign: pw.TextAlign.center,
                            ),
                          ),
                          pw.Expanded(
                            child: pw.Text(
                              headerRight,
                              style: textStyle,
                              textAlign: pw.TextAlign.right,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (hasFooter)
                  pw.Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    child: pw.Container(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 10,
                      ),
                      color: config.addSoftBand
                          ? const PdfColor(1, 1, 1, 0.85)
                          : null,
                      child: pw.Row(
                        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                        children: [
                          pw.Expanded(
                            child: pw.Text(fLeft, style: textStyle),
                          ),
                          pw.Expanded(
                            child: pw.Text(
                              footerCenter,
                              style: textStyle,
                              textAlign: pw.TextAlign.center,
                            ),
                          ),
                          pw.Expanded(
                            child: pw.Text(
                              footerRight,
                              style: textStyle,
                              textAlign: pw.TextAlign.right,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      );
    }

    return Uint8List.fromList(await doc.save());
  }

  Future<PdfPageRaster?> _renderPdfPage(
    pdfx.PdfPage page,
    int pageNumber,
    int dpi,
  ) async {
    var targetW = page.width * dpi / 72.0;
    var targetH = page.height * dpi / 72.0;
    final largest = math.max(targetW, targetH);
    if (largest > _maxRenderDimension) {
      final scale = _maxRenderDimension / largest;
      targetW *= scale;
      targetH *= scale;
    }

    final rendered = await page.render(
      width: targetW.roundToDouble(),
      height: targetH.roundToDouble(),
      format: pdfx.PdfPageImageFormat.jpeg,
      backgroundColor: '#FFFFFF',
      quality: 90,
      forPrint: true,
    );
    if (rendered == null) return null;

    return PdfPageRaster(
      pageNumber: pageNumber,
      imageBytes: rendered.bytes,
      widthPt: page.width,
      heightPt: page.height,
    );
  }

  static String _sanitizeAscii(String text) {
    return text.replaceAll(RegExp(r'[^\x20-\xFF]'), '?');
  }
}

final pdfAdvancedServiceProvider = Provider<PdfAdvancedService>((ref) {
  return PdfAdvancedService();
});
