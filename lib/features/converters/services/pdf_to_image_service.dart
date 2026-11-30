import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdfx/pdfx.dart';

import '../../../core/utils/pdf_error_helper.dart';

/// Supported output image formats for PDF -> Images.
enum PdfToImageFormat {
  jpg('JPG', 'jpg', PdfPageImageFormat.jpeg),
  png('PNG', 'png', PdfPageImageFormat.png);

  const PdfToImageFormat(this.label, this.extension, this.pdfxFormat);
  final String label;
  final String extension;
  final PdfPageImageFormat pdfxFormat;
}

/// High-DPI presets for rendering PDF pages offline.
enum PdfRenderDpi {
  dpi200('200 DPI', 200),
  dpi250('250 DPI', 250),
  dpi300('300 DPI', 300);

  const PdfRenderDpi(this.label, this.dpi);
  final String label;
  final int dpi;
}

/// Result of a single rendered PDF page.
class RenderedPdfPage {
  const RenderedPdfPage({
    required this.pageNumber,
    required this.bytes,
    required this.width,
    required this.height,
  });

  final int pageNumber;
  final Uint8List bytes;
  final int width;
  final int height;
}

/// Renders local PDF pages offline at high DPI via `pdfx`.
class PdfToImageService {
  static const double _maxRenderDimension = 3508;

  /// Parses a page selection expression like `1-3, 5` into sorted 1-based page numbers.
  static Set<int> parsePageRange(String expression, int maxPages) {
    final result = <int>{};
    final parts = expression.split(',');
    for (final rawPart in parts) {
      final part = rawPart.trim();
      if (part.isEmpty) continue;
      if (part.contains('-')) {
        final bounds = part.split('-');
        if (bounds.length != 2) continue;
        final start = int.tryParse(bounds[0].trim());
        final end = int.tryParse(bounds[1].trim());
        if (start == null || end == null) continue;
        final lo = math.max(1, math.min(start, end));
        final hi = math.min(maxPages, math.max(start, end));
        for (var p = lo; p <= hi; p++) {
          result.add(p);
        }
      } else {
        final single = int.tryParse(part);
        if (single != null && single >= 1 && single <= maxPages) {
          result.add(single);
        }
      }
    }
    return result;
  }

  /// Opens a local PDF to inspect page count and generate lightweight thumbnails sequentially.
  Future<({int pageCount, List<Uint8List?> thumbnails})> loadPdfSummary(
    String pdfPath, {
    int maxPreviewThumbnails = 40,
  }) async {
    await PdfErrorHelper.validatePdfFile(pdfPath);
    final doc = await PdfDocument.openFile(pdfPath);
    try {
      final count = doc.pagesCount;
      final thumbs = <Uint8List?>[];
      final previewLimit = math.min(count, maxPreviewThumbnails);

      for (var i = 1; i <= previewLimit; i++) {
        final page = await doc.getPage(i);
        try {
          final scale = 180.0 / math.max(page.width, 1);
          final w = math.max(40.0, page.width * scale);
          final h = math.max(40.0, page.height * scale);
          final rendered = await page.render(
            width: w,
            height: h,
            format: PdfPageImageFormat.jpeg,
            backgroundColor: '#FFFFFF',
            quality: 75,
          );
          thumbs.add(rendered?.bytes);
        } finally {
          await page.close();
        }
      }
      for (var i = previewLimit + 1; i <= count; i++) {
        thumbs.add(null);
      }
      return (pageCount: count, thumbnails: thumbs);
    } finally {
      await doc.close();
    }
  }

  /// Renders [pageNumbers] sequentially at [dpi] (200–300 DPI) in [format].
  Future<List<RenderedPdfPage>> renderSelectedPages({
    required String pdfPath,
    required List<int> pageNumbers,
    required int dpi,
    required PdfToImageFormat format,
    void Function(int completed, int total)? onProgress,
  }) async {
    final results = <RenderedPdfPage>[];
    await renderPagesStreamed(
      pdfPath: pdfPath,
      pageNumbers: pageNumbers,
      dpi: dpi,
      format: format,
      onProgress: onProgress,
      onPageRendered: (page) async => results.add(page),
    );
    return results;
  }

  /// Renders [pageNumbers] one page at a time and yields each via [onPageRendered]
  /// so large PDFs (e.g. 30+ pages at 300 DPI) can be saved to disk without OOM.
  Future<void> renderPagesStreamed({
    required String pdfPath,
    required List<int> pageNumbers,
    required int dpi,
    required PdfToImageFormat format,
    required Future<void> Function(RenderedPdfPage page) onPageRendered,
    void Function(int completed, int total)? onProgress,
  }) async {
    if (pageNumbers.isEmpty) {
      throw ArgumentError('Select at least one page to render.');
    }

    await PdfErrorHelper.validatePdfFile(pdfPath);
    final sortedPages = pageNumbers.toSet().toList()..sort();
    final doc = await PdfDocument.openFile(pdfPath);

    try {
      for (var i = 0; i < sortedPages.length; i++) {
        final pageNum = sortedPages[i];
        if (pageNum < 1 || pageNum > doc.pagesCount) continue;

        final page = await doc.getPage(pageNum);
        RenderedPdfPage? renderedPage;
        try {
          var targetW = page.width * dpi / 72.0;
          var targetH = page.height * dpi / 72.0;
          final largest = math.max(targetW, targetH);
          if (largest > _maxRenderDimension) {
            final clampScale = _maxRenderDimension / largest;
            targetW *= clampScale;
            targetH *= clampScale;
          }

          final rendered = await page.render(
            width: targetW.roundToDouble(),
            height: targetH.roundToDouble(),
            format: format.pdfxFormat,
            backgroundColor: '#FFFFFF',
            quality: 95,
            forPrint: true,
          );

          if (rendered != null) {
            renderedPage = RenderedPdfPage(
              pageNumber: pageNum,
              bytes: rendered.bytes,
              width: rendered.width ?? targetW.round(),
              height: rendered.height ?? targetH.round(),
            );
          }
        } finally {
          await page.close();
        }

        if (renderedPage != null) {
          await onPageRendered(renderedPage);
        }
        onProgress?.call(i + 1, sortedPages.length);
      }
    } finally {
      await doc.close();
    }
  }
}

final pdfToImageServiceProvider = Provider<PdfToImageService>((ref) {
  return PdfToImageService();
});
