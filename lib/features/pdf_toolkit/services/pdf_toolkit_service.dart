import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfx/pdfx.dart' as pdfx;

import '../../../core/utils/pdf_error_helper.dart';

/// Represents a rasterized PDF page paired with its original point dimensions.
class PdfPageRaster {
  const PdfPageRaster({
    required this.pageNumber,
    required this.imageBytes,
    required this.widthPt,
    required this.heightPt,
  });

  final int pageNumber;
  final Uint8List imageBytes;
  final double widthPt;
  final double heightPt;
}

/// Metadata summary for a local PDF document.
class PdfInspectionResult {
  const PdfInspectionResult({
    required this.filePath,
    required this.pageCount,
    required this.thumbnails,
  });

  final String filePath;
  final int pageCount;
  final List<Uint8List?> thumbnails;
}

/// Configuration for diagonal text watermarks applied to PDF pages.
class WatermarkConfig {
  const WatermarkConfig({
    required this.text,
    this.opacity = 0.28,
    this.fontSize = 44,
    this.colorValue = 0xFF475569,
    this.tiled = false,
    this.targetPageNumber,
  });

  final String text;
  final double opacity;
  final double fontSize;
  final int colorValue;
  final bool tiled;

  /// Null applies watermark to all pages; otherwise applies only to this 1-based page.
  final int? targetPageNumber;
}

/// Configuration for placing a transparent PNG signature on a PDF page.
class SignaturePlacement {
  const SignaturePlacement({
    required this.pngBytes,
    required this.targetPageNumber,
    required this.xFraction,
    required this.yFraction,
    required this.widthFraction,
    required this.aspectRatio,
  });

  final Uint8List pngBytes;
  final int targetPageNumber;

  /// Normalized left coordinate (0.0 .. 1.0) on the target page.
  final double xFraction;

  /// Normalized top coordinate (0.0 .. 1.0) on the target page.
  final double yFraction;

  /// Normalized signature width (e.g. 0.28 = 28% of page width).
  final double widthFraction;

  /// Signature image width / height ratio.
  final double aspectRatio;
}

/// Offline PDF Toolkit service: Merge, Split/Extract, Watermark, and E-Sign.
class PdfToolkitService {
  static const double _maxRenderDimension = 2600;

  /// Parses page selections such as `1, 3, 5-8` into ordered unique 1-based page numbers.
  static List<int> parsePageSelection(String expression, int maxPages) {
    final ordered = <int>[];
    final seen = <int>{};
    for (final raw in expression.split(',')) {
      final token = raw.trim();
      if (token.isEmpty) continue;
      if (token.contains('-')) {
        final parts = token.split('-');
        if (parts.length != 2) continue;
        final start = int.tryParse(parts[0].trim());
        final end = int.tryParse(parts[1].trim());
        if (start == null || end == null) continue;
        final step = start <= end ? 1 : -1;
        for (var p = start; step > 0 ? p <= end : p >= end; p += step) {
          if (p >= 1 && p <= maxPages && seen.add(p)) {
            ordered.add(p);
          }
        }
      } else {
        final single = int.tryParse(token);
        if (single != null &&
            single >= 1 &&
            single <= maxPages &&
            seen.add(single)) {
          ordered.add(single);
        }
      }
    }
    return ordered;
  }

  /// Inspects page count and generates sequential preview thumbnails for a local PDF.
  Future<PdfInspectionResult> inspectPdf(
    String pdfPath, {
    int maxThumbnails = 40,
  }) async {
    await PdfErrorHelper.validatePdfFile(pdfPath);
    final doc = await pdfx.PdfDocument.openFile(pdfPath);
    try {
      final count = doc.pagesCount;
      final thumbs = <Uint8List?>[];
      final limit = math.min(count, maxThumbnails);
      for (var i = 1; i <= limit; i++) {
        final page = await doc.getPage(i);
        try {
          final scale = 200.0 / math.max(page.width, 1);
          final w = math.max(48.0, page.width * scale);
          final h = math.max(48.0, page.height * scale);
          final rendered = await page.render(
            width: w,
            height: h,
            format: pdfx.PdfPageImageFormat.jpeg,
            backgroundColor: '#FFFFFF',
            quality: 75,
          );
          thumbs.add(rendered?.bytes);
        } finally {
          await page.close();
        }
      }
      for (var i = limit + 1; i <= count; i++) {
        thumbs.add(null);
      }
      return PdfInspectionResult(
        filePath: pdfPath,
        pageCount: count,
        thumbnails: thumbs,
      );
    } finally {
      await doc.close();
    }
  }

  /// Renders a single PDF page cleanly for interactive signature/watermark preview.
  Future<PdfPageRaster?> renderSinglePagePreview(
    String pdfPath,
    int pageNumber, {
    int dpi = 150,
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

  /// Merges 2 or more PDFs in order into a single offline PDF.
  Future<Uint8List> mergePdfs({
    required List<String> pdfPaths,
    int renderDpi = 180,
    void Function(int currentPage, int totalPages)? onProgress,
    String? title,
  }) async {
    if (pdfPaths.length < 2) {
      throw ArgumentError('Select at least 2 PDF files to merge.');
    }

    final pageCounts = <int>[];
    var totalPages = 0;
    for (final path in pdfPaths) {
      await PdfErrorHelper.validatePdfFile(path);
      final doc = await pdfx.PdfDocument.openFile(path);
      try {
        pageCounts.add(doc.pagesCount);
        totalPages += doc.pagesCount;
      } finally {
        await doc.close();
      }
    }

    final rasters = <PdfPageRaster>[];
    var completed = 0;

    for (final path in pdfPaths) {
      final doc = await pdfx.PdfDocument.openFile(path);
      try {
        for (var p = 1; p <= doc.pagesCount; p++) {
          final page = await doc.getPage(p);
          try {
            final raster = await _renderPdfPage(page, p, renderDpi);
            if (raster != null) {
              rasters.add(raster);
            }
          } finally {
            await page.close();
          }
          completed++;
          onProgress?.call(completed, totalPages);
        }
      } finally {
        await doc.close();
      }
    }

    return assemblePagesToPdf(
      rasters,
      title: title ?? 'Merged PDF',
    );
  }

  /// Extracts [pageNumbers] from [pdfPath] into a new offline PDF.
  Future<Uint8List> extractPages({
    required String pdfPath,
    required List<int> pageNumbers,
    int renderDpi = 180,
    void Function(int current, int total)? onProgress,
    String? title,
  }) async {
    if (pageNumbers.isEmpty) {
      throw ArgumentError('Select at least one page to extract.');
    }

    await PdfErrorHelper.validatePdfFile(pdfPath);
    final doc = await pdfx.PdfDocument.openFile(pdfPath);
    final rasters = <PdfPageRaster>[];

    try {
      for (var i = 0; i < pageNumbers.length; i++) {
        final pageNum = pageNumbers[i];
        if (pageNum < 1 || pageNum > doc.pagesCount) continue;

        final page = await doc.getPage(pageNum);
        try {
          final raster = await _renderPdfPage(page, pageNum, renderDpi);
          if (raster != null) {
            rasters.add(raster);
          }
        } finally {
          await page.close();
        }
        onProgress?.call(i + 1, pageNumbers.length);
      }
    } finally {
      await doc.close();
    }

    return assemblePagesToPdf(
      rasters,
      title: title ?? 'Extracted Pages',
    );
  }

  /// Applies [watermark] and/or [signature] onto [pdfPath] and returns PDF bytes.
  Future<Uint8List> applyWatermarkAndSignature({
    required String pdfPath,
    WatermarkConfig? watermark,
    SignaturePlacement? signature,
    int renderDpi = 180,
    void Function(int current, int total)? onProgress,
    String? title,
  }) async {
    if ((watermark == null || watermark.text.trim().isEmpty) &&
        signature == null) {
      throw ArgumentError('Add a signature or watermark text before exporting.');
    }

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

    return composeOverlayPdf(
      pages: rasters,
      watermark: watermark,
      signature: signature,
      title: title ?? 'Signed PDF',
    );
  }

  /// Assembles [pages] into a PDF preserving each page's exact dimensions.
  Future<Uint8List> assemblePagesToPdf(
    List<PdfPageRaster> pages, {
    String? title,
  }) async {
    return composeOverlayPdf(pages: pages, title: title);
  }

  /// Builds a PDF from [pages] with optional [watermark] and [signature] overlays.
  Future<Uint8List> composeOverlayPdf({
    required List<PdfPageRaster> pages,
    WatermarkConfig? watermark,
    SignaturePlacement? signature,
    String? title,
  }) async {
    if (pages.isEmpty) {
      throw ArgumentError('No pages available to build PDF.');
    }

    final doc = pw.Document(
      title: title?.trim().isNotEmpty == true ? title!.trim() : 'DocForge PDF',
      creator: 'DocForge Offline',
    );

    final signatureImage = signature != null
        ? pw.MemoryImage(signature.pngBytes)
        : null;

    for (var idx = 0; idx < pages.length; idx++) {
      final pageRaster = pages[idx];
      final oneBasedPage = idx + 1;
      final pageFormat = PdfPageFormat(pageRaster.widthPt, pageRaster.heightPt);
      final baseImage = pw.MemoryImage(pageRaster.imageBytes);

      final applyWatermarkHere =
          watermark != null &&
          watermark.text.trim().isNotEmpty &&
          (watermark.targetPageNumber == null ||
              watermark.targetPageNumber == oneBasedPage);

      final applySignatureHere =
          signature != null &&
          signatureImage != null &&
          signature.targetPageNumber == oneBasedPage;

      doc.addPage(
        pw.Page(
          pageFormat: pageFormat,
          margin: pw.EdgeInsets.zero,
          build: (_) {
            final children = <pw.Widget>[
              pw.Positioned.fill(
                child: pw.Image(baseImage, fit: pw.BoxFit.fill),
              ),
            ];

            if (applyWatermarkHere) {
              children.add(
                _buildWatermarkLayer(
                  watermark: watermark,
                  widthPt: pageRaster.widthPt,
                  heightPt: pageRaster.heightPt,
                ),
              );
            }

            if (applySignatureHere) {
              final sigW =
                  (signature.widthFraction.clamp(0.08, 0.85)) *
                  pageRaster.widthPt;
              final sigH = sigW / math.max(signature.aspectRatio, 0.25);
              final left = (signature.xFraction.clamp(0.0, 0.95)) *
                  pageRaster.widthPt;
              final top = (signature.yFraction.clamp(0.0, 0.95)) *
                  pageRaster.heightPt;

              children.add(
                pw.Positioned(
                  left: left,
                  top: top,
                  child: pw.SizedBox(
                    width: sigW,
                    height: sigH,
                    child: pw.Image(signatureImage, fit: pw.BoxFit.contain),
                  ),
                ),
              );
            }

            return pw.Stack(children: children);
          },
        ),
      );
    }

    return doc.save();
  }

  pw.Widget _buildWatermarkLayer({
    required WatermarkConfig watermark,
    required double widthPt,
    required double heightPt,
  }) {
    final safeText = _sanitizeAscii(watermark.text.trim());
    final color = PdfColor.fromInt(watermark.colorValue);

    if (!watermark.tiled) {
      return pw.Positioned.fill(
        child: pw.Center(
          child: pw.Opacity(
            opacity: watermark.opacity.clamp(0.05, 0.9),
            child: pw.Transform.rotate(
              angle: -math.pi / 4,
              child: pw.Text(
                safeText,
                style: pw.TextStyle(
                  fontSize: watermark.fontSize,
                  fontWeight: pw.FontWeight.bold,
                  color: color,
                  letterSpacing: 2.0,
                ),
              ),
            ),
          ),
        ),
      );
    }

    // Tiled diagonal grid across page
    final tileItems = <pw.Widget>[];
    for (var row = 0; row < 4; row++) {
      for (var col = 0; col < 2; col++) {
        tileItems.add(
          pw.Positioned(
            left: widthPt * (0.1 + col * 0.45),
            top: heightPt * (0.12 + row * 0.23),
            child: pw.Opacity(
              opacity: watermark.opacity.clamp(0.05, 0.9),
              child: pw.Transform.rotate(
                angle: -math.pi / 4,
                child: pw.Text(
                  safeText,
                  style: pw.TextStyle(
                    fontSize: (watermark.fontSize * 0.65).clamp(14.0, 40.0),
                    fontWeight: pw.FontWeight.bold,
                    color: color,
                    letterSpacing: 1.5,
                  ),
                ),
              ),
            ),
          ),
        );
      }
    }
    return pw.Positioned.fill(child: pw.Stack(children: tileItems));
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

final pdfToolkitServiceProvider = Provider<PdfToolkitService>((ref) {
  return PdfToolkitService();
});
