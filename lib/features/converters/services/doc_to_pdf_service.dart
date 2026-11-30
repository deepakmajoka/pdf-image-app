import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Input document types supported by Text / Markdown / CSV -> PDF.
enum DocInputFormat {
  txt('Plain Text (.txt)', 'txt'),
  markdown('Markdown (.md)', 'md'),
  csv('CSV Table (.csv)', 'csv');

  const DocInputFormat(this.label, this.extension);
  final String label;
  final String extension;

  static DocInputFormat fromExtension(String ext) {
    final clean = ext.trim().toLowerCase().replaceAll('.', '');
    return switch (clean) {
      'md' || 'markdown' => DocInputFormat.markdown,
      'csv' => DocInputFormat.csv,
      _ => DocInputFormat.txt,
    };
  }
}

/// Converts `.txt`, `.md`, and `.csv` content into multi-page PDFs offline.
class DocToPdfService {
  /// Parses RFC-4180 CSV content into normalized rows with equal column count.
  static List<List<String>> parseCsv(String input) {
    final normalized = input.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    if (normalized.trim().isEmpty) return const <List<String>>[];

    final rows = <List<String>>[];
    var currentRow = <String>[];
    final cell = StringBuffer();
    var inQuotes = false;

    for (var i = 0; i < normalized.length; i++) {
      final ch = normalized[i];
      if (inQuotes) {
        if (ch == '"') {
          if (i + 1 < normalized.length && normalized[i + 1] == '"') {
            cell.write('"');
            i++;
          } else {
            inQuotes = false;
          }
        } else {
          cell.write(ch);
        }
      } else {
        if (ch == '"') {
          inQuotes = true;
        } else if (ch == ',') {
          currentRow.add(cell.toString().trim());
          cell.clear();
        } else if (ch == '\n') {
          currentRow.add(cell.toString().trim());
          cell.clear();
          if (currentRow.any((c) => c.isNotEmpty)) {
            rows.add(currentRow);
          }
          currentRow = <String>[];
        } else {
          cell.write(ch);
        }
      }
    }

    if (cell.isNotEmpty || currentRow.isNotEmpty) {
      currentRow.add(cell.toString().trim());
      if (currentRow.any((c) => c.isNotEmpty)) {
        rows.add(currentRow);
      }
    }

    if (rows.isEmpty) return const <List<String>>[];
    final maxCols = rows.fold<int>(0, (m, r) => math.max(m, r.length));
    return rows
        .map(
          (r) => List<String>.generate(
            maxCols,
            (index) => index < r.length ? _sanitizePdfText(r[index]) : '',
          ),
        )
        .toList(growable: false);
  }

  /// Generates a multi-page PDF for [content] in the specified [format].
  Future<Uint8List> buildPdf({
    required String content,
    required DocInputFormat format,
    required String title,
    double fontSize = 11.0,
    bool landscapeCsv = false,
  }) async {
    if (content.trim().isEmpty) {
      throw ArgumentError('Document content cannot be empty.');
    }

    final docTitle = title.trim().isNotEmpty ? title.trim() : 'Document';
    final doc = pw.Document(
      title: _sanitizePdfText(docTitle),
      creator: 'DocForge Offline',
    );

    switch (format) {
      case DocInputFormat.csv:
        _addCsvPages(
          doc: doc,
          content: content,
          title: docTitle,
          fontSize: fontSize,
          landscape: landscapeCsv,
        );
      case DocInputFormat.markdown:
        _addMarkdownPages(
          doc: doc,
          content: content,
          title: docTitle,
          fontSize: fontSize,
        );
      case DocInputFormat.txt:
        _addPlainTextPages(
          doc: doc,
          content: content,
          title: docTitle,
          fontSize: fontSize,
        );
    }

    return doc.save();
  }

  void _addCsvPages({
    required pw.Document doc,
    required String content,
    required String title,
    required double fontSize,
    required bool landscape,
  }) {
    final rows = parseCsv(content);
    if (rows.isEmpty) {
      throw ArgumentError('No valid CSV rows found.');
    }

    final colCount = rows.first.length;
    final useLandscape = landscape || colCount > 6;
    final pageFormat = useLandscape
        ? PdfPageFormat.a4.landscape
        : PdfPageFormat.a4;

    final headers = rows.first;
    final dataRows = rows.length > 1 ? rows.sublist(1) : const <List<String>>[];
    final tableFontSize = (fontSize - 1.5).clamp(7.5, 11.5);

    doc.addPage(
      pw.MultiPage(
        pageFormat: pageFormat,
        maxPages: 250,
        margin: const pw.EdgeInsets.fromLTRB(24, 28, 24, 28),
        header: (context) => _pageHeader(title, context),
        footer: (context) => _pageFooter(context),
        build: (_) => [
          pw.TableHelper.fromTextArray(
            headers: headers,
            data: dataRows,
            headerCount: 1,
            headerStyle: pw.TextStyle(
              fontWeight: pw.FontWeight.bold,
              fontSize: tableFontSize,
              color: PdfColors.white,
            ),
            headerDecoration: const pw.BoxDecoration(
              color: PdfColor.fromInt(0xFF312E81),
            ),
            cellStyle: pw.TextStyle(fontSize: tableFontSize, lineSpacing: 1.8),
            cellPadding: const pw.EdgeInsets.symmetric(
              horizontal: 6,
              vertical: 5,
            ),
            oddRowDecoration: const pw.BoxDecoration(
              color: PdfColor.fromInt(0xFFF8FAFC),
            ),
            border: pw.TableBorder.all(
              color: PdfColors.grey300,
              width: 0.6,
            ),
            cellAlignment: pw.Alignment.centerLeft,
          ),
        ],
      ),
    );
  }

  void _addPlainTextPages({
    required pw.Document doc,
    required String content,
    required String title,
    required double fontSize,
  }) {
    final lines = _sanitizePdfText(
      content.replaceAll('\r\n', '\n').replaceAll('\r', '\n'),
    ).split('\n');

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        maxPages: 250,
        margin: const pw.EdgeInsets.fromLTRB(36, 36, 36, 36),
        header: (context) => _pageHeader(title, context),
        footer: (context) => _pageFooter(context),
        build: (_) => [
          for (final line in lines)
            if (line.trim().isEmpty)
              pw.SizedBox(height: fontSize * 0.7)
            else
              pw.Padding(
                padding: const pw.EdgeInsets.only(bottom: 3),
                child: pw.Text(
                  line,
                  style: pw.TextStyle(
                    fontSize: fontSize,
                    lineSpacing: 3.0,
                    color: PdfColors.grey900,
                  ),
                ),
              ),
        ],
      ),
    );
  }

  void _addMarkdownPages({
    required pw.Document doc,
    required String content,
    required String title,
    required double fontSize,
  }) {
    final widgets = _parseMarkdownToWidgets(content, fontSize: fontSize);

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        maxPages: 250,
        margin: const pw.EdgeInsets.fromLTRB(36, 36, 36, 36),
        header: (context) => _pageHeader(title, context),
        footer: (context) => _pageFooter(context),
        build: (_) => widgets,
      ),
    );
  }

  List<pw.Widget> _parseMarkdownToWidgets(
    String rawMarkdown, {
    required double fontSize,
  }) {
    final lines = rawMarkdown
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .split('\n');

    final widgets = <pw.Widget>[];
    var inCodeBlock = false;
    final codeBuffer = StringBuffer();
    var i = 0;

    while (i < lines.length) {
      final line = lines[i];
      final trimmed = line.trim();

      if (trimmed.startsWith('```')) {
        if (!inCodeBlock) {
          inCodeBlock = true;
          codeBuffer.clear();
        } else {
          inCodeBlock = false;
          widgets.add(_codeBlockWidget(codeBuffer.toString(), fontSize));
        }
        i++;
        continue;
      }

      if (inCodeBlock) {
        codeBuffer.writeln(_sanitizePdfText(line));
        i++;
        continue;
      }

      if (trimmed.isEmpty) {
        widgets.add(pw.SizedBox(height: fontSize * 0.55));
        i++;
        continue;
      }

      // Horizontal rule
      if (RegExp(r'^([-*_])\1{2,}$').hasMatch(trimmed)) {
        widgets.add(
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 8),
            child: pw.Divider(color: PdfColors.grey400, thickness: 0.8),
          ),
        );
        i++;
        continue;
      }

      // Headings (# to ####)
      final headingMatch = RegExp(r'^(#{1,4})\s+(.+)$').firstMatch(trimmed);
      if (headingMatch != null) {
        final level = headingMatch.group(1)!.length;
        final headingText = headingMatch.group(2)!;
        final headingSize = switch (level) {
          1 => fontSize + 8,
          2 => fontSize + 5,
          3 => fontSize + 2.5,
          _ => fontSize + 1,
        };
        widgets.add(
          pw.Padding(
            padding: pw.EdgeInsets.only(
              top: level == 1 ? 10 : 7,
              bottom: 4,
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                _inlineRichText(
                  headingText,
                  baseSize: headingSize,
                  forceBold: true,
                  color: const PdfColor.fromInt(0xFF1E1B4B),
                ),
                if (level <= 2) ...[
                  pw.SizedBox(height: 2),
                  pw.Divider(color: PdfColors.grey300, thickness: 0.6),
                ],
              ],
            ),
          ),
        );
        i++;
        continue;
      }

      // Markdown Pipe Table
      if (trimmed.startsWith('|') &&
          i + 1 < lines.length &&
          RegExp(r'^\|?[\s:-]+\|').hasMatch(lines[i + 1].trim())) {
        final tableRows = <List<String>>[];
        while (i < lines.length && lines[i].trim().startsWith('|')) {
          final rowLine = lines[i].trim();
          final isSeparator = RegExp(r'^\|[\s:|-]+\|?$').hasMatch(rowLine);
          if (!isSeparator) {
            final cells = rowLine
                .split('|')
                .where((c) => c.trim().isNotEmpty)
                .map((c) => _sanitizePdfText(c.trim()))
                .toList();
            if (cells.isNotEmpty) {
              tableRows.add(cells);
            }
          }
          i++;
        }
        if (tableRows.isNotEmpty) {
          widgets.add(
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(vertical: 6),
              child: pw.TableHelper.fromTextArray(
                headers: tableRows.first,
                data: tableRows.length > 1
                    ? tableRows.sublist(1)
                    : const <List<String>>[],
                headerStyle: pw.TextStyle(
                  fontWeight: pw.FontWeight.bold,
                  fontSize: fontSize - 1,
                  color: PdfColors.white,
                ),
                headerDecoration: const pw.BoxDecoration(
                  color: PdfColor.fromInt(0xFF4F46E5),
                ),
                cellStyle: pw.TextStyle(fontSize: fontSize - 1),
                border: pw.TableBorder.all(
                  color: PdfColors.grey300,
                  width: 0.6,
                ),
              ),
            ),
          );
        }
        continue;
      }

      // Blockquote
      if (trimmed.startsWith('>')) {
        final quoteText = trimmed.replaceFirst(RegExp(r'^>\s*'), '');
        widgets.add(
          pw.Container(
            margin: const pw.EdgeInsets.symmetric(vertical: 4),
            padding: const pw.EdgeInsets.fromLTRB(10, 6, 8, 6),
            decoration: const pw.BoxDecoration(
              color: PdfColor.fromInt(0xFFF1F5F9),
              border: pw.Border(
                left: pw.BorderSide(
                  color: PdfColor.fromInt(0xFF4F46E5),
                  width: 3,
                ),
              ),
            ),
            child: _inlineRichText(
              quoteText,
              baseSize: fontSize,
              color: PdfColors.grey800,
            ),
          ),
        );
        i++;
        continue;
      }

      // Bullet list
      final bulletMatch = RegExp(r'^[-*+]\s+(.+)$').firstMatch(trimmed);
      if (bulletMatch != null) {
        widgets.add(
          pw.Padding(
            padding: const pw.EdgeInsets.only(left: 10, bottom: 3),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  '-  ',
                  style: pw.TextStyle(
                    fontSize: fontSize,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.Expanded(
                  child: _inlineRichText(
                    bulletMatch.group(1)!,
                    baseSize: fontSize,
                  ),
                ),
              ],
            ),
          ),
        );
        i++;
        continue;
      }

      // Numbered list
      final numberedMatch = RegExp(r'^(\d+\.)\s+(.+)$').firstMatch(trimmed);
      if (numberedMatch != null) {
        widgets.add(
          pw.Padding(
            padding: const pw.EdgeInsets.only(left: 8, bottom: 3),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.SizedBox(
                  width: 22,
                  child: pw.Text(
                    numberedMatch.group(1)!,
                    style: pw.TextStyle(
                      fontSize: fontSize,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ),
                pw.Expanded(
                  child: _inlineRichText(
                    numberedMatch.group(2)!,
                    baseSize: fontSize,
                  ),
                ),
              ],
            ),
          ),
        );
        i++;
        continue;
      }

      // Regular paragraph line
      widgets.add(
        pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 4),
          child: _inlineRichText(trimmed, baseSize: fontSize),
        ),
      );
      i++;
    }

    if (inCodeBlock && codeBuffer.isNotEmpty) {
      widgets.add(_codeBlockWidget(codeBuffer.toString(), fontSize));
    }

    return widgets;
  }

  pw.Widget _codeBlockWidget(String code, double fontSize) {
    return pw.Container(
      width: double.infinity,
      margin: const pw.EdgeInsets.symmetric(vertical: 6),
      padding: const pw.EdgeInsets.all(10),
      decoration: pw.BoxDecoration(
        color: const PdfColor.fromInt(0xFFF1F5F9),
        border: pw.Border.all(color: PdfColors.grey300, width: 0.6),
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
      ),
      child: pw.Text(
        code.trimRight(),
        style: pw.TextStyle(
          font: pw.Font.courier(),
          fontSize: (fontSize - 1.5).clamp(8.0, 12.0),
          color: PdfColors.grey900,
        ),
      ),
    );
  }

  pw.Widget _inlineRichText(
    String text, {
    required double baseSize,
    bool forceBold = false,
    PdfColor color = PdfColors.grey900,
  }) {
    final sanitized = _sanitizePdfText(text);
    final spans = <pw.TextSpan>[];
    final tokenRegex = RegExp(r'(\*\*[^*]+\*\*|\*[^*]+\*|`[^`]+`)');

    var cursor = 0;
    for (final match in tokenRegex.allMatches(sanitized)) {
      if (match.start > cursor) {
        spans.add(pw.TextSpan(text: sanitized.substring(cursor, match.start)));
      }
      final token = match.group(0)!;
      if (token.startsWith('**') && token.endsWith('**')) {
        spans.add(
          pw.TextSpan(
            text: token.substring(2, token.length - 2),
            style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
          ),
        );
      } else if (token.startsWith('*') && token.endsWith('*')) {
        spans.add(
          pw.TextSpan(
            text: token.substring(1, token.length - 1),
            style: pw.TextStyle(fontStyle: pw.FontStyle.italic),
          ),
        );
      } else if (token.startsWith('`') && token.endsWith('`')) {
        spans.add(
          pw.TextSpan(
            text: token.substring(1, token.length - 1),
            style: pw.TextStyle(
              font: pw.Font.courier(),
              background: const pw.BoxDecoration(
                color: PdfColor.fromInt(0xFFE2E8F0),
              ),
            ),
          ),
        );
      }
      cursor = match.end;
    }

    if (cursor < sanitized.length) {
      spans.add(pw.TextSpan(text: sanitized.substring(cursor)));
    }

    return pw.RichText(
      text: pw.TextSpan(
        style: pw.TextStyle(
          fontSize: baseSize,
          lineSpacing: 2.5,
          fontWeight: forceBold ? pw.FontWeight.bold : pw.FontWeight.normal,
          color: color,
        ),
        children: spans,
      ),
    );
  }

  pw.Widget _pageHeader(String title, pw.Context context) {
    if (context.pageNumber == 1) {
      return pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 10),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              _sanitizePdfText(title),
              style: pw.TextStyle(
                fontSize: 10,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.grey700,
              ),
            ),
            pw.Text(
              'DocForge Offline',
              style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey500),
            ),
          ],
        ),
      );
    }
    return pw.SizedBox.shrink();
  }

  pw.Widget _pageFooter(pw.Context context) {
    return pw.Container(
      alignment: pw.Alignment.centerRight,
      padding: const pw.EdgeInsets.only(top: 8),
      child: pw.Text(
        'Page ${context.pageNumber} of ${context.pagesCount}',
        style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey600),
      ),
    );
  }

  static String _sanitizePdfText(String input) {
    return input
        .replaceAll('\u2018', "'")
        .replaceAll('\u2019', "'")
        .replaceAll('\u201C', '"')
        .replaceAll('\u201D', '"')
        .replaceAll('\u2013', '-')
        .replaceAll('\u2014', '--')
        .replaceAll('\u2026', '...')
        .replaceAll('\u2022', '-')
        .replaceAll('\t', '  ')
        .replaceAll(RegExp(r'[^\x0A\x20-\xFF]'), '?');
  }
}

final docToPdfServiceProvider = Provider<DocToPdfService>((ref) {
  return DocToPdfService();
});
