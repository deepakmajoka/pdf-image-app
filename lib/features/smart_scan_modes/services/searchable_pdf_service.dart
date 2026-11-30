import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Recognized text span in upright pixel coordinates of a scanned page.
class OcrPositionedSpan {
  const OcrPositionedSpan({
    required this.text,
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });

  final String text;
  final double left;
  final double top;
  final double width;
  final double height;
}

/// Prepared page input containing upright scan image bytes and OCR text boxes.
class SearchablePageInput {
  const SearchablePageInput({
    required this.imageBytes,
    required this.imageWidth,
    required this.imageHeight,
    required this.spans,
  });

  final Uint8List imageBytes;
  final int imageWidth;
  final int imageHeight;
  final List<OcrPositionedSpan> spans;

  String get combinedText => spans.map((s) => s.text).join('\n');
}

/// Page geometry options when assembling a Searchable PDF.
enum SearchablePageLayout {
  fitToImage('Fit Scan Ratio'),
  a4('Standard A4');

  const SearchablePageLayout(this.label);
  final String label;
}

/// Final generated PDF bytes and summary metrics.
class SearchablePdfResult {
  const SearchablePdfResult({
    required this.pdfBytes,
    required this.pageCount,
    required this.totalLinesEmbedded,
    required this.extractedPreviewText,
  });

  final Uint8List pdfBytes;
  final int pageCount;
  final int totalLinesEmbedded;
  final String extractedPreviewText;
}

typedef ImageOcrRecognizer =
    Future<List<OcrPositionedSpan>> Function(
      File uprightImageFile,
      TextRecognitionScript script,
    );

/// Builds multi-page Searchable PDFs where Google ML Kit OCR text is rendered
/// invisibly (`PdfColor(0, 0, 0, 0)`) at matching coordinates beneath the scan image.
class SearchablePdfService {
  SearchablePdfService({ImageOcrRecognizer? ocrRecognizer})
    : _ocrRecognizer = ocrRecognizer ?? _defaultMlKitRecognizer;

  static const int maxScanDimension = 2480;
  final ImageOcrRecognizer _ocrRecognizer;

  /// Normalizes EXIF orientation and runs ML Kit OCR sequentially per image
  /// to keep memory bounded even on large multi-page scans.
  Future<SearchablePdfResult> createSearchablePdf({
    required List<File> imageFiles,
    TextRecognitionScript script = TextRecognitionScript.latin,
    SearchablePageLayout layout = SearchablePageLayout.fitToImage,
    void Function(int current, int total, String message)? onProgress,
  }) async {
    if (imageFiles.isEmpty) {
      throw ArgumentError('Select at least one image to build a searchable PDF.');
    }

    final preparedPages = <SearchablePageInput>[];
    final tempDir = await getTemporaryDirectory();
    final workDir = Directory(p.join(tempDir.path, 'docforge_searchable_pdf'));
    if (!await workDir.exists()) {
      await workDir.create(recursive: true);
    }

    try {
      for (var i = 0; i < imageFiles.length; i++) {
        final index = i + 1;
        onProgress?.call(
          index,
          imageFiles.length,
          'Normalizing & running OCR on page $index of ${imageFiles.length}...',
        );
        await Future<void>.delayed(Duration.zero);

        final src = imageFiles[i];
        if (!await src.exists()) {
          throw ArgumentError('Image file for page $index no longer exists.');
        }

        final rawBytes = await src.readAsBytes();
        final normalized = await Isolate.run(
          () => _normalizeImageForOcr(rawBytes, maxScanDimension),
        );

        final uprightTempFile = File(
          p.join(
            workDir.path,
            'ocr_upright_${index}_${DateTime.now().microsecondsSinceEpoch}.jpg',
          ),
        );
        await uprightTempFile.writeAsBytes(normalized.jpegBytes, flush: true);

        final spans = await _ocrRecognizer(uprightTempFile, script);
        preparedPages.add(
          SearchablePageInput(
            imageBytes: normalized.jpegBytes,
            imageWidth: normalized.width,
            imageHeight: normalized.height,
            spans: spans,
          ),
        );
      }

      onProgress?.call(
        imageFiles.length,
        imageFiles.length,
        'Embedding invisible searchable text layer...',
      );
      await Future<void>.delayed(Duration.zero);

      final pdfBytes = await buildSearchablePdfBytes(
        preparedPages,
        layout: layout,
      );

      final totalLines = preparedPages.fold<int>(
        0,
        (sum, page) => sum + page.spans.length,
      );
      final previewText = preparedPages
          .map((p) => p.combinedText)
          .where((t) => t.trim().isNotEmpty)
          .join('\n\n---\n\n');

      return SearchablePdfResult(
        pdfBytes: pdfBytes,
        pageCount: preparedPages.length,
        totalLinesEmbedded: totalLines,
        extractedPreviewText: previewText,
      );
    } finally {
      if (await workDir.exists()) {
        await workDir.delete(recursive: true);
      }
    }
  }

  /// Pure PDF assembly function taking normalized page images + OCR spans.
  /// Renders invisible transparent text (`PdfColor(0, 0, 0, 0)`) at scaled
  /// coordinates underneath the visible scan image (`pw.Stack`).
  static Future<Uint8List> buildSearchablePdfBytes(
    List<SearchablePageInput> pages, {
    SearchablePageLayout layout = SearchablePageLayout.fitToImage,
  }) async {
    if (pages.isEmpty) {
      throw ArgumentError('At least one page is required.');
    }

    final doc = pw.Document(
      title: 'DocForge Searchable PDF',
      creator: 'DocForge Offline',
    );
    const invisibleColor = PdfColor(0, 0, 0, 0);

    for (final page in pages) {
      final imgW = math.max(1, page.imageWidth).toDouble();
      final imgH = math.max(1, page.imageHeight).toDouble();
      final PdfPageFormat format;
      if (layout == SearchablePageLayout.a4) {
        format = imgW > imgH ? PdfPageFormat.a4.landscape : PdfPageFormat.a4;
      } else {
        const targetWidthPt = 595.28; // A4 width in PDF points (72 DPI)
        final ratio = imgH / imgW;
        format = PdfPageFormat(
          targetWidthPt,
          (targetWidthPt * ratio).clamp(140.0, 2200.0),
        );
      }

      final pageW = format.width;
      final pageH = format.height;
      final scale = math.min(pageW / imgW, pageH / imgH);
      final drawW = imgW * scale;
      final drawH = imgH * scale;
      final offsetX = (pageW - drawW) / 2.0;
      final offsetY = (pageH - drawH) / 2.0;

      final memImage = pw.MemoryImage(page.imageBytes);

      doc.addPage(
        pw.Page(
          pageFormat: format,
          margin: pw.EdgeInsets.zero,
          build: (pw.Context context) {
            final pdfFont = pw.Font.helvetica().getFont(context);
            return pw.SizedBox(
              width: pageW,
              height: pageH,
              child: pw.Stack(
                children: [
                  // 1. Invisible OCR text layer rendered UNDERNEATH the scan image
                  //    using transparent fill color + PdfTextRenderingMode.invisible.
                  pw.CustomPaint(
                    size: PdfPoint(pageW, pageH),
                    painter: (PdfGraphics canvas, PdfPoint size) {
                      canvas.setFillColor(invisibleColor);
                      for (final span in page.spans) {
                        final clean = _sanitizeForPdfStream(span.text);
                        if (clean.isEmpty ||
                            span.width <= 0 ||
                            span.height <= 0) {
                          continue;
                        }
                        final boxW = math.max(4.0, span.width * scale);
                        final boxH = math.max(4.0, span.height * scale);
                        final unitWidth = pdfFont.stringMetrics(clean).width;
                        final fontSize = (unitWidth > 0
                                ? math.min(boxH * 0.85, boxW / unitWidth)
                                : boxH * 0.80)
                            .clamp(2.0, 96.0);
                        final x = offsetX + span.left * scale;
                        final boxBottom =
                            pageH - (offsetY + (span.top + span.height) * scale);
                        final baselineY = boxBottom + boxH * 0.18;
                        canvas.drawString(
                          pdfFont,
                          fontSize,
                          clean,
                          x,
                          baselineY,
                          mode: PdfTextRenderingMode.invisible,
                        );
                      }
                    },
                  ),

                  // 2. Visible scanned page drawn ON TOP of the invisible text.
                  pw.Positioned(
                    left: offsetX,
                    top: offsetY,
                    child: pw.Image(
                      memImage,
                      width: drawW,
                      height: drawH,
                      fit: pw.BoxFit.fill,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      );
    }

    return Uint8List.fromList(await doc.save());
  }

  /// Extracts line-level bounding boxes from ML Kit [RecognizedText], falling back
  /// to block bounding boxes if a block has no child lines.
  static List<OcrPositionedSpan> extractSpans(RecognizedText recognized) {
    final spans = <OcrPositionedSpan>[];
    for (final block in recognized.blocks) {
      if (block.lines.isEmpty) {
        final rect = block.boundingBox;
        if (block.text.trim().isNotEmpty && rect.width > 0 && rect.height > 0) {
          spans.add(
            OcrPositionedSpan(
              text: block.text.trim(),
              left: rect.left,
              top: rect.top,
              width: rect.width,
              height: rect.height,
            ),
          );
        }
        continue;
      }
      for (final line in block.lines) {
        final rect = line.boundingBox;
        final text = line.text.trim();
        if (text.isEmpty || rect.width <= 0 || rect.height <= 0) continue;
        spans.add(
          OcrPositionedSpan(
            text: text,
            left: rect.left,
            top: rect.top,
            width: rect.width,
            height: rect.height,
          ),
        );
      }
    }
    return spans;
  }

  static Future<List<OcrPositionedSpan>> _defaultMlKitRecognizer(
    File uprightImageFile,
    TextRecognitionScript script,
  ) async {
    final recognizer = TextRecognizer(script: script);
    try {
      final input = InputImage.fromFilePath(uprightImageFile.path);
      final recognized = await recognizer.processImage(input);
      return extractSpans(recognized);
    } finally {
      await recognizer.close();
    }
  }

  static String _sanitizeForPdfStream(String raw) {
    final normalized = raw
        .replaceAll('\r', ' ')
        .replaceAll('\n', ' ')
        .replaceAll('“', '"')
        .replaceAll('”', '"')
        .replaceAll('’', "'")
        .replaceAll('‘', "'")
        .replaceAll('–', '-')
        .replaceAll('—', '-')
        .trim();
    if (normalized.isEmpty) return '';

    final buf = StringBuffer();
    for (final rune in normalized.runes) {
      // Standard printable Latin-1 subset supported natively by PDF Helvetica.
      if ((rune >= 0x20 && rune <= 0x7E) || (rune >= 0xA0 && rune <= 0xFF)) {
        buf.writeCharCode(rune);
      } else {
        buf.write(' ');
      }
    }
    return buf.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }
}

class _NormalizedScanImage {
  const _NormalizedScanImage({
    required this.jpegBytes,
    required this.width,
    required this.height,
  });

  final Uint8List jpegBytes;
  final int width;
  final int height;
}

_NormalizedScanImage _normalizeImageForOcr(
  Uint8List rawBytes,
  int maxDimension,
) {
  final decoded = img.decodeImage(rawBytes);
  if (decoded == null) {
    throw StateError('Unable to decode image for OCR.');
  }
  var oriented = img.bakeOrientation(decoded);
  final maxSide = math.max(oriented.width, oriented.height);
  if (maxSide > maxDimension) {
    final scale = maxDimension / maxSide;
    oriented = img.copyResize(
      oriented,
      width: math.max(1, (oriented.width * scale).round()),
      height: math.max(1, (oriented.height * scale).round()),
      interpolation: img.Interpolation.linear,
    );
  }
  final jpg = Uint8List.fromList(img.encodeJpg(oriented, quality: 90));
  return _NormalizedScanImage(
    jpegBytes: jpg,
    width: oriented.width,
    height: oriented.height,
  );
}

final searchablePdfServiceProvider = Provider<SearchablePdfService>((ref) {
  return SearchablePdfService();
});
