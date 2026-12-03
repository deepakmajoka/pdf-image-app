import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfx/pdfx.dart' as pdfx;

import '../../../core/utils/pdf_error_helper.dart';

/// Supported drawing & annotation tools on the PDF canvas.
enum PdfAnnotatorTool {
  highlighter('Highlight'),
  pen('Fine Pen'),
  callout('Sticky Note'),
  eraser('Eraser');

  const PdfAnnotatorTool(this.label);
  final String label;
}

/// Highlight swatch palette preserving text readability underneath ink.
enum HighlightColorPreset {
  yellow('Yellow', 0xFFFACC15),
  green('Green', 0xFF4ADE80),
  pink('Pink', 0xFFF472B6);

  const HighlightColorPreset(this.label, this.colorValue);
  final String label;
  final int colorValue;
}

/// Fine pen ink color presets.
enum PenColorPreset {
  ink('Black', 0xFF0F172A),
  indigo('Indigo', 0xFF4F46E5),
  crimson('Red', 0xFFE11D48);

  const PenColorPreset(this.label, this.colorValue);
  final String label;
  final int colorValue;
}

/// Normalized freehand ink or highlighter stroke (`0.0 .. 1.0` per page).
class AnnotationStroke {
  const AnnotationStroke({
    required this.points,
    required this.isHighlighter,
    required this.colorValue,
    required this.widthFraction,
  });

  final List<Offset> points;
  final bool isHighlighter;
  final int colorValue;
  final double widthFraction;
}

/// Sticky text callout placed at normalized `(xNorm, yNorm)` on a PDF page.
class StickyCallout {
  const StickyCallout({
    required this.id,
    required this.text,
    required this.xNorm,
    required this.yNorm,
    this.colorValue = 0xFFFEF08A,
  });

  final String id;
  final String text;
  final double xNorm;
  final double yNorm;
  final int colorValue;

  StickyCallout copyWith({
    String? id,
    String? text,
    double? xNorm,
    double? yNorm,
    int? colorValue,
  }) {
    return StickyCallout(
      id: id ?? this.id,
      text: text ?? this.text,
      xNorm: xNorm ?? this.xNorm,
      yNorm: yNorm ?? this.yNorm,
      colorValue: colorValue ?? this.colorValue,
    );
  }
}

/// Per-page raster payload supplied to the pure PDF flattener.
class AnnotatedPageInput {
  const AnnotatedPageInput({
    required this.imageBytes,
    required this.widthPt,
    required this.heightPt,
    this.strokes = const <AnnotationStroke>[],
    this.callouts = const <StickyCallout>[],
  });

  final Uint8List imageBytes;
  final double widthPt;
  final double heightPt;
  final List<AnnotationStroke> strokes;
  final List<StickyCallout> callouts;
}

/// Flattens PDF pages rendered via `pdfx` together with semi-transparent
/// highlighter strokes, fine pen ink, and sticky text callouts into a new PDF.
class PdfAnnotatorService {
  static const int _maxRenderDimension = 2600;

  /// Streams pages of [pdfPath] sequentially via `pdfx`, disposes each page
  /// immediately to prevent OOM, and embeds per-page strokes & sticky callouts.
  Future<Uint8List> exportAnnotatedPdf({
    required String pdfPath,
    required Map<int, List<AnnotationStroke>> strokesByPage,
    required Map<int, List<StickyCallout>> calloutsByPage,
    void Function(int currentPage, int totalPages)? onProgress,
  }) async {
    await PdfErrorHelper.validatePdfFile(pdfPath);

    final pdfx.PdfDocument doc;
    try {
      doc = await pdfx.PdfDocument.openFile(pdfPath);
    } catch (e) {
      throw StateError(PdfErrorHelper.friendlyMessage(e));
    }

    try {
      final pageCount = doc.pagesCount;
      final outPdf = pw.Document(
        title: 'DocForge Annotated PDF',
        creator: 'DocForge Offline',
      );

      for (var pNum = 1; pNum <= pageCount; pNum++) {
        onProgress?.call(pNum, pageCount);
        await Future<void>.delayed(Duration.zero);

        final page = await doc.getPage(pNum);
        final Uint8List pageJpg;
        final double widthPt;
        final double heightPt;

        try {
          widthPt = page.width > 0 ? page.width : PdfPageFormat.a4.width;
          heightPt = page.height > 0 ? page.height : PdfPageFormat.a4.height;

          final baseScale = 2.0;
          var targetW = math.max(1, (widthPt * baseScale).round());
          var targetH = math.max(1, (heightPt * baseScale).round());
          final maxSide = math.max(targetW, targetH);
          if (maxSide > _maxRenderDimension) {
            final ratio = _maxRenderDimension / maxSide;
            targetW = math.max(1, (targetW * ratio).round());
            targetH = math.max(1, (targetH * ratio).round());
          }

          final rendered = await page.render(
            width: targetW.toDouble(),
            height: targetH.toDouble(),
            format: pdfx.PdfPageImageFormat.jpeg,
            backgroundColor: '#FFFFFF',
          );
          if (rendered == null || rendered.bytes.isEmpty) {
            throw StateError('Failed to render PDF page $pNum.');
          }
          pageJpg = rendered.bytes;
        } finally {
          await page.close();
        }

        _addAnnotatedPageToDocument(
          outPdf,
          AnnotatedPageInput(
            imageBytes: pageJpg,
            widthPt: widthPt,
            heightPt: heightPt,
            strokes: strokesByPage[pNum] ?? const <AnnotationStroke>[],
            callouts: calloutsByPage[pNum] ?? const <StickyCallout>[],
          ),
        );
      }

      return Uint8List.fromList(await outPdf.save());
    } finally {
      await doc.close();
    }
  }

  /// Pure-Dart flattener taking pre-rendered page rasters + vector annotations.
  static Future<Uint8List> buildAnnotatedPdfFromInputs(
    List<AnnotatedPageInput> pages,
  ) async {
    if (pages.isEmpty) {
      throw ArgumentError('At least one page is required.');
    }
    final outPdf = pw.Document(
      title: 'DocForge Annotated PDF',
      creator: 'DocForge Offline',
    );
    for (final page in pages) {
      _addAnnotatedPageToDocument(outPdf, page);
    }
    return Uint8List.fromList(await outPdf.save());
  }

  static void _addAnnotatedPageToDocument(
    pw.Document outPdf,
    AnnotatedPageInput input,
  ) {
    final pageW = math.max(100.0, input.widthPt);
    final pageH = math.max(100.0, input.heightPt);
    final memImg = pw.MemoryImage(input.imageBytes);

    outPdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat(pageW, pageH),
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.SizedBox(
          width: pageW,
          height: pageH,
          child: pw.Stack(
            children: [
              // 1. Base rendered PDF page
              pw.Positioned.fill(
                child: pw.Image(memImg, fit: pw.BoxFit.fill),
              ),

              // 2. Semi-transparent Highlighter + Opaque Fine Pen vector paths
              if (input.strokes.isNotEmpty)
                pw.Positioned.fill(
                  child: pw.CustomPaint(
                    size: PdfPoint(pageW, pageH),
                    painter: (PdfGraphics canvas, PdfPoint size) {
                      for (final stroke in input.strokes) {
                        if (stroke.points.isEmpty) continue;
                        canvas.saveContext();
                        if (stroke.isHighlighter) {
                          canvas.setGraphicState(
                            const PdfGraphicState(opacity: 0.38),
                          );
                        }
                        canvas.setStrokeColor(PdfColor.fromInt(stroke.colorValue));
                        canvas.setLineCap(PdfLineCap.round);
                        canvas.setLineJoin(PdfLineJoin.round);
                        canvas.setLineWidth(
                          (stroke.widthFraction * pageW).clamp(1.2, 42.0),
                        );

                        final first = stroke.points.first;
                        canvas.moveTo(
                          first.dx * pageW,
                          pageH - first.dy * pageH,
                        );
                        if (stroke.points.length == 1) {
                          canvas.lineTo(
                            first.dx * pageW + 0.2,
                            pageH - first.dy * pageH + 0.2,
                          );
                        } else {
                          for (var i = 1; i < stroke.points.length; i++) {
                            final pt = stroke.points[i];
                            canvas.lineTo(
                              pt.dx * pageW,
                              pageH - pt.dy * pageH,
                            );
                          }
                        }
                        canvas.strokePath();
                        canvas.restoreContext();
                      }
                    },
                  ),
                ),

              // 3. Sticky text callouts placed on top
              for (final callout in input.callouts)
                pw.Positioned(
                  left: (callout.xNorm.clamp(0.02, 0.72)) * pageW,
                  top: (callout.yNorm.clamp(0.02, 0.85)) * pageH,
                  child: pw.Container(
                    constraints: pw.BoxConstraints(
                      minWidth: 74,
                      maxWidth: math.min(180.0, pageW * 0.34),
                    ),
                    padding: const pw.EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    decoration: pw.BoxDecoration(
                      color: PdfColor.fromInt(callout.colorValue),
                      borderRadius: pw.BorderRadius.circular(5),
                      border: pw.Border.all(
                        color: PdfColor.fromInt(0xFFD97706),
                        width: 0.8,
                      ),
                    ),
                    child: pw.Text(
                      _asciiSafe(callout.text),
                      style: pw.TextStyle(
                        fontSize: (pageW * 0.017).clamp(8.5, 11.5),
                        color: PdfColor.fromInt(0xFF1E293B),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  static String _asciiSafe(String raw) {
    final buf = StringBuffer();
    for (final rune in raw.runes) {
      if (rune == 0x0A ||
          (rune >= 0x20 && rune <= 0x7E) ||
          (rune >= 0xA0 && rune <= 0xFF)) {
        buf.writeCharCode(rune);
      } else {
        buf.write(' ');
      }
    }
    return buf.toString().trim();
  }
}

final pdfAnnotatorServiceProvider = Provider<PdfAnnotatorService>((ref) {
  return PdfAnnotatorService();
});
