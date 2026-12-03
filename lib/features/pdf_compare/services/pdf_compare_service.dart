import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import '../../../core/utils/pdf_error_helper.dart';

/// Classification of a compared line between Version A and Version B PDFs.
enum DiffLineKind { unchanged, added, removed }

/// Single page-tagged line produced by PDF text extraction.
class PdfExtractedLine {
  const PdfExtractedLine({required this.pageNumber, required this.text});

  final int pageNumber;
  final String text;
}

/// Diff output line highlighting added, removed, or unchanged text.
class DiffLine {
  const DiffLine({
    required this.kind,
    required this.text,
    this.pageNumberA,
    this.pageNumberB,
  });

  final DiffLineKind kind;
  final String text;
  final int? pageNumberA;
  final int? pageNumberB;
}

/// Full comparison output between two local PDF documents.
class PdfCompareResult {
  const PdfCompareResult({
    required this.fileNameA,
    required this.fileNameB,
    required this.pageCountA,
    required this.pageCountB,
    required this.diffLines,
    required this.addedCount,
    required this.removedCount,
    required this.unchangedCount,
  });

  final String fileNameA;
  final String fileNameB;
  final int pageCountA;
  final int pageCountB;
  final List<DiffLine> diffLines;
  final int addedCount;
  final int removedCount;
  final int unchangedCount;

  bool get hasChanges => addedCount > 0 || removedCount > 0;
}

/// Extracted text payload for one PDF.
class ExtractedPdfTextPayload {
  const ExtractedPdfTextPayload({
    required this.pageCount,
    required this.lines,
  });

  final int pageCount;
  final List<PdfExtractedLine> lines;
}

/// Compares two PDF documents 100% offline using `syncfusion_flutter_pdf`
/// line extraction, pure-Dart LCS line diffing, and PDF summary export.
class PdfCompareService {
  /// Validates both files, extracts per-page lines inside isolates, and computes
  /// a structured line diff showing added (green) and removed (red) lines.
  Future<PdfCompareResult> compareFiles({
    required String pathA,
    required String pathB,
    required String nameA,
    required String nameB,
  }) async {
    await PdfErrorHelper.validatePdfFile(pathA);
    await PdfErrorHelper.validatePdfFile(pathB);

    final bytesA = await File(pathA).readAsBytes();
    final bytesB = await File(pathB).readAsBytes();

    final extractedA = await Isolate.run(() => extractLinesSync(bytesA));
    final extractedB = await Isolate.run(() => extractLinesSync(bytesB));

    return computeLineDiff(
      nameA: nameA,
      nameB: nameB,
      extractedA: extractedA,
      extractedB: extractedB,
    );
  }

  /// Extracts page-tagged lines synchronously from raw PDF bytes via Syncfusion.
  static ExtractedPdfTextPayload extractLinesSync(Uint8List pdfBytes) {
    final sf.PdfDocument doc;
    try {
      doc = sf.PdfDocument(inputBytes: pdfBytes);
    } catch (e) {
      throw StateError(PdfErrorHelper.friendlyMessage(e));
    }

    try {
      final pageCount = doc.pages.count;
      final extractor = sf.PdfTextExtractor(doc);
      final outLines = <PdfExtractedLine>[];

      for (var i = 0; i < pageCount; i++) {
        final pageNum = i + 1;
        final textLines = extractor.extractTextLines(
          startPageIndex: i,
          endPageIndex: i,
        );
        if (textLines.isNotEmpty) {
          for (final tl in textLines) {
            final clean = tl.text.replaceAll(RegExp(r'\s+'), ' ').trim();
            if (clean.isNotEmpty) {
              outLines.add(PdfExtractedLine(pageNumber: pageNum, text: clean));
            }
          }
        } else {
          final fallback = extractor.extractText(
            startPageIndex: i,
            endPageIndex: i,
          );
          for (final raw in fallback.split(RegExp(r'[\r\n]+'))) {
            final clean = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
            if (clean.isNotEmpty) {
              outLines.add(PdfExtractedLine(pageNumber: pageNum, text: clean));
            }
          }
        }
      }

      return ExtractedPdfTextPayload(pageCount: pageCount, lines: outLines);
    } finally {
      doc.dispose();
    }
  }

  /// Computes a clean line-level diff between [extractedA] and [extractedB]
  /// using Myers/LCS dynamic programming with common prefix/suffix trimming.
  static PdfCompareResult computeLineDiff({
    required String nameA,
    required String nameB,
    required ExtractedPdfTextPayload extractedA,
    required ExtractedPdfTextPayload extractedB,
  }) {
    final a = extractedA.lines;
    final b = extractedB.lines;

    var prefix = 0;
    while (prefix < a.length &&
        prefix < b.length &&
        a[prefix].text == b[prefix].text) {
      prefix++;
    }

    var suffix = 0;
    while (suffix < (a.length - prefix) &&
        suffix < (b.length - prefix) &&
        a[a.length - 1 - suffix].text == b[b.length - 1 - suffix].text) {
      suffix++;
    }

    final midA = a.sublist(prefix, a.length - suffix);
    final midB = b.sublist(prefix, b.length - suffix);

    final diffLines = <DiffLine>[];

    for (var i = 0; i < prefix; i++) {
      diffLines.add(
        DiffLine(
          kind: DiffLineKind.unchanged,
          text: a[i].text,
          pageNumberA: a[i].pageNumber,
          pageNumberB: b[i].pageNumber,
        ),
      );
    }

    if (midA.isNotEmpty && midB.isNotEmpty) {
      if (midA.length * midB.length <= 350000) {
        diffLines.addAll(_lcsDiff(midA, midB));
      } else {
        diffLines.addAll(_chunkedDiff(midA, midB));
      }
    } else {
      for (final line in midA) {
        diffLines.add(
          DiffLine(
            kind: DiffLineKind.removed,
            text: line.text,
            pageNumberA: line.pageNumber,
          ),
        );
      }
      for (final line in midB) {
        diffLines.add(
          DiffLine(
            kind: DiffLineKind.added,
            text: line.text,
            pageNumberB: line.pageNumber,
          ),
        );
      }
    }

    for (var i = 0; i < suffix; i++) {
      final lineA = a[a.length - suffix + i];
      final lineB = b[b.length - suffix + i];
      diffLines.add(
        DiffLine(
          kind: DiffLineKind.unchanged,
          text: lineA.text,
          pageNumberA: lineA.pageNumber,
          pageNumberB: lineB.pageNumber,
        ),
      );
    }

    var added = 0;
    var removed = 0;
    var unchanged = 0;
    for (final d in diffLines) {
      switch (d.kind) {
        case DiffLineKind.added:
          added++;
          break;
        case DiffLineKind.removed:
          removed++;
          break;
        case DiffLineKind.unchanged:
          unchanged++;
          break;
      }
    }

    return PdfCompareResult(
      fileNameA: nameA,
      fileNameB: nameB,
      pageCountA: extractedA.pageCount,
      pageCountB: extractedB.pageCount,
      diffLines: diffLines,
      addedCount: added,
      removedCount: removed,
      unchangedCount: unchanged,
    );
  }

  static List<DiffLine> _lcsDiff(
    List<PdfExtractedLine> a,
    List<PdfExtractedLine> b,
  ) {
    final m = a.length;
    final n = b.length;
    final dp = List<List<int>>.generate(
      m + 1,
      (_) => List<int>.filled(n + 1, 0),
    );

    for (var i = m - 1; i >= 0; i--) {
      for (var j = n - 1; j >= 0; j--) {
        if (a[i].text == b[j].text) {
          dp[i][j] = 1 + dp[i + 1][j + 1];
        } else {
          dp[i][j] = math.max(dp[i + 1][j], dp[i][j + 1]);
        }
      }
    }

    final result = <DiffLine>[];
    var i = 0;
    var j = 0;
    while (i < m && j < n) {
      if (a[i].text == b[j].text) {
        result.add(
          DiffLine(
            kind: DiffLineKind.unchanged,
            text: a[i].text,
            pageNumberA: a[i].pageNumber,
            pageNumberB: b[j].pageNumber,
          ),
        );
        i++;
        j++;
      } else if (dp[i + 1][j] >= dp[i][j + 1]) {
        result.add(
          DiffLine(
            kind: DiffLineKind.removed,
            text: a[i].text,
            pageNumberA: a[i].pageNumber,
          ),
        );
        i++;
      } else {
        result.add(
          DiffLine(
            kind: DiffLineKind.added,
            text: b[j].text,
            pageNumberB: b[j].pageNumber,
          ),
        );
        j++;
      }
    }
    while (i < m) {
      result.add(
        DiffLine(
          kind: DiffLineKind.removed,
          text: a[i].text,
          pageNumberA: a[i].pageNumber,
        ),
      );
      i++;
    }
    while (j < n) {
      result.add(
        DiffLine(
          kind: DiffLineKind.added,
          text: b[j].text,
          pageNumberB: b[j].pageNumber,
        ),
      );
      j++;
    }
    return result;
  }

  /// Fallback windowed diff for massive (>600 line middle block) PDFs to prevent O(N*M) allocation.
  static List<DiffLine> _chunkedDiff(
    List<PdfExtractedLine> a,
    List<PdfExtractedLine> b,
  ) {
    final result = <DiffLine>[];
    const chunkSize = 250;
    final steps = math.max(
      (a.length / chunkSize).ceil(),
      (b.length / chunkSize).ceil(),
    );
    for (var s = 0; s < steps; s++) {
      final aStart = math.min(s * chunkSize, a.length);
      final aEnd = math.min((s + 1) * chunkSize, a.length);
      final bStart = math.min(s * chunkSize, b.length);
      final bEnd = math.min((s + 1) * chunkSize, b.length);
      result.addAll(_lcsDiff(a.sublist(aStart, aEnd), b.sublist(bStart, bEnd)));
    }
    return result;
  }

  /// Builds an A4 Comparison Summary PDF highlighting added (+) lines in green
  /// and removed (-) lines in red.
  Future<Uint8List> buildComparisonSummaryPdf(
    PdfCompareResult result, {
    bool changesOnly = false,
  }) async {
    final doc = pw.Document(
      title: 'PDF Comparison Summary',
      creator: 'DocForge Offline',
    );

    final displayed = changesOnly
        ? result.diffLines
              .where((d) => d.kind != DiffLineKind.unchanged)
              .toList(growable: false)
        : result.diffLines;

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(26),
        build: (_) => [
          pw.Container(
            padding: const pw.EdgeInsets.all(14),
            decoration: pw.BoxDecoration(
              color: PdfColor.fromInt(0xFF4F46E5),
              borderRadius: pw.BorderRadius.circular(8),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  'Offline PDF Comparison Summary',
                  style: pw.TextStyle(
                    color: PdfColors.white,
                    fontSize: 16,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.SizedBox(height: 4),
                pw.Text(
                  'Version A: ${_asciiSafe(result.fileNameA)} (${result.pageCountA} pages)',
                  style: const pw.TextStyle(
                    color: PdfColors.white,
                    fontSize: 9.5,
                  ),
                ),
                pw.Text(
                  'Version B: ${_asciiSafe(result.fileNameB)} (${result.pageCountB} pages)',
                  style: const pw.TextStyle(
                    color: PdfColors.white,
                    fontSize: 9.5,
                  ),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 10),
          pw.Row(
            children: [
              _badge(
                'Added: +${result.addedCount}',
                PdfColor.fromInt(0xFFDCFCE7),
                PdfColor.fromInt(0xFF166534),
              ),
              pw.SizedBox(width: 8),
              _badge(
                'Removed: -${result.removedCount}',
                PdfColor.fromInt(0xFFFEE2E2),
                PdfColor.fromInt(0xFF991B1B),
              ),
              pw.SizedBox(width: 8),
              _badge(
                'Unchanged: ${result.unchangedCount}',
                PdfColor.fromInt(0xFFF1F5F9),
                PdfColor.fromInt(0xFF334155),
              ),
            ],
          ),
          pw.SizedBox(height: 12),
          if (displayed.isEmpty)
            pw.Text(
              result.hasChanges
                  ? 'No lines match the selected filter.'
                  : 'Both PDFs contain identical extracted text.',
              style: const pw.TextStyle(fontSize: 11),
            )
          else
            for (final line in displayed)
              pw.Container(
                margin: const pw.EdgeInsets.only(bottom: 3),
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 4,
                ),
                decoration: pw.BoxDecoration(
                  color: switch (line.kind) {
                    DiffLineKind.added => PdfColor.fromInt(0xFFDCFCE7),
                    DiffLineKind.removed => PdfColor.fromInt(0xFFFEE2E2),
                    DiffLineKind.unchanged => PdfColors.white,
                  },
                  borderRadius: pw.BorderRadius.circular(3),
                ),
                child: pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.SizedBox(
                      width: 44,
                      child: pw.Text(
                        switch (line.kind) {
                          DiffLineKind.added => '+ P${line.pageNumberB ?? 1}',
                          DiffLineKind.removed => '- P${line.pageNumberA ?? 1}',
                          DiffLineKind.unchanged => '  P${line.pageNumberB ?? line.pageNumberA ?? 1}',
                        },
                        style: pw.TextStyle(
                          fontSize: 8.5,
                          fontWeight: pw.FontWeight.bold,
                          color: switch (line.kind) {
                            DiffLineKind.added => PdfColor.fromInt(0xFF166534),
                            DiffLineKind.removed => PdfColor.fromInt(0xFF991B1B),
                            DiffLineKind.unchanged => PdfColors.grey600,
                          },
                        ),
                      ),
                    ),
                    pw.Expanded(
                      child: pw.Text(
                        _asciiSafe(line.text),
                        style: pw.TextStyle(
                          fontSize: 9.2,
                          color: switch (line.kind) {
                            DiffLineKind.added => PdfColor.fromInt(0xFF14532D),
                            DiffLineKind.removed => PdfColor.fromInt(0xFF7F1D1D),
                            DiffLineKind.unchanged => PdfColor.fromInt(0xFF334155),
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );

    return Uint8List.fromList(await doc.save());
  }

  static pw.Widget _badge(String text, PdfColor bg, PdfColor fg) {
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: pw.BoxDecoration(
        color: bg,
        borderRadius: pw.BorderRadius.circular(999),
      ),
      child: pw.Text(
        text,
        style: pw.TextStyle(
          color: fg,
          fontSize: 9.5,
          fontWeight: pw.FontWeight.bold,
        ),
      ),
    );
  }

  static String _asciiSafe(String raw) {
    final buf = StringBuffer();
    for (final rune in raw.runes) {
      if ((rune >= 0x20 && rune <= 0x7E) || (rune >= 0xA0 && rune <= 0xFF)) {
        buf.writeCharCode(rune);
      } else {
        buf.write(' ');
      }
    }
    return buf.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }
}

final pdfCompareServiceProvider = Provider<PdfCompareService>(
  (ref) => PdfCompareService(),
);
