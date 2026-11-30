import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../converters/services/doc_to_pdf_service.dart';

/// Renders clean multi-page PDFs from Unicode (Hindi, Marathi, Tamil, etc.)
/// or Latin Markdown/Plain Text safely across Android and iOS.
abstract final class UnicodePdfHelper {
  static final RegExp _nonLatinRegex = RegExp(r'[^\x00-\xFF]');

  /// Returns `true` when [text] contains non-Latin-1 characters (e.g. Devanagari, Tamil).
  static bool containsNonLatin(String text) => _nonLatinRegex.hasMatch(text);

  /// Builds a clean multi-page PDF. Uses Markdown vector formatting via
  /// [DocToPdfService] for Latin text, and high-DPI native `dart:ui` text layout
  /// pages for non-Latin Unicode scripts so glyphs render accurately on-device.
  static Future<Uint8List> buildReadablePdf({
    required String title,
    required String content,
    DocInputFormat latinFormat = DocInputFormat.markdown,
  }) async {
    final trimmed = content.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('Cannot build a PDF from empty text.');
    }

    if (!containsNonLatin(title) && !containsNonLatin(trimmed)) {
      return DocToPdfService().buildPdf(
        content: trimmed,
        format: latinFormat,
        title: title,
      );
    }

    // Render crisp A4 pages at ~150 DPI using the platform's system fonts so
    // Devanagari, Tamil, Telugu, Bengali, Gujarati, etc. shape properly.
    const pageW = 1240;
    const pageH = 1754;
    const padX = 88.0;
    const padY = 96.0;
    final contentWidth = pageW - padX * 2;
    final usableHeight = pageH - padY * 2;

    final chunks = _splitIntoPageChunks(
      title: title.trim(),
      body: trimmed,
      maxCharsPerPage: 1650,
    );

    final doc = pw.Document(creator: 'DocForge Offline');

    for (var i = 0; i < chunks.length; i++) {
      final pageText = chunks[i];
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawRect(
        ui.Rect.fromLTWH(0, 0, pageW.toDouble(), pageH.toDouble()),
        ui.Paint()..color = const ui.Color(0xFFFFFFFF),
      );

      final builder = ui.ParagraphBuilder(
        ui.ParagraphStyle(
          textDirection: ui.TextDirection.ltr,
          fontSize: 28,
          height: 1.48,
        ),
      )..pushStyle(ui.TextStyle(color: const ui.Color(0xFF0F172A)));
      builder.addText(pageText);

      final paragraph = builder.build();
      paragraph.layout(ui.ParagraphConstraints(width: contentWidth));
      canvas.drawParagraph(paragraph, const ui.Offset(padX, padY));

      // Footer page number
      final footerBuilder = ui.ParagraphBuilder(
        ui.ParagraphStyle(textAlign: ui.TextAlign.right, fontSize: 20),
      )..pushStyle(ui.TextStyle(color: const ui.Color(0xFF64748B)));
      footerBuilder.addText('Page ${i + 1} of ${chunks.length}');
      final footer = footerBuilder.build();
      footer.layout(ui.ParagraphConstraints(width: contentWidth));
      canvas.drawParagraph(
        footer,
        ui.Offset(padX, padY + usableHeight + 16),
      );

      final picture = recorder.endRecording();
      final uiImage = await picture.toImage(pageW, pageH);
      final pngBytes = await uiImage.toByteData(format: ui.ImageByteFormat.png);
      uiImage.dispose();

      if (pngBytes != null) {
        final memImg = pw.MemoryImage(pngBytes.buffer.asUint8List());
        doc.addPage(
          pw.Page(
            pageFormat: PdfPageFormat.a4,
            margin: pw.EdgeInsets.zero,
            build: (_) => pw.Image(memImg, fit: pw.BoxFit.fill),
          ),
        );
      }
    }

    return Uint8List.fromList(await doc.save());
  }

  static List<String> _splitIntoPageChunks({
    required String title,
    required String body,
    required int maxCharsPerPage,
  }) {
    final full = title.isEmpty ? body : '$title\n\n$body';
    final paragraphs = full.split(RegExp(r'\n{2,}'));
    final chunks = <String>[];
    final current = StringBuffer();

    for (final rawPara in paragraphs) {
      final para = rawPara.trim();
      if (para.isEmpty) continue;

      if (current.length + para.length + 2 > maxCharsPerPage &&
          current.isNotEmpty) {
        chunks.add(current.toString().trim());
        current.clear();
      }

      if (para.length > maxCharsPerPage) {
        for (var offset = 0; offset < para.length; offset += maxCharsPerPage) {
          final end = (offset + maxCharsPerPage).clamp(0, para.length);
          chunks.add(para.substring(offset, end));
        }
      } else {
        if (current.isNotEmpty) current.write('\n\n');
        current.write(para);
      }
    }

    if (current.isNotEmpty) {
      chunks.add(current.toString().trim());
    }
    return chunks.isEmpty ? <String>[full] : chunks;
  }
}
