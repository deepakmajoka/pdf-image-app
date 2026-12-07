import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';

import 'pdf_to_word_service.dart';

/// Builds standards-compliant UTF-8 OpenXML (`.docx`) documents optimized
/// for dense Hindi (Devanagari) & English question papers with zero wasted
/// right-side whitespace, compact MCQ rows, and optional 2-column print layout.
class DocxBuilder {
  const DocxBuilder();

  static const int a4WidthTwips = 11906; // 8.27 in * 1440
  static const int a4HeightTwips = 16838; // 11.69 in * 1440

  /// Narrow print margin: 0.4 inches = 576 twips (`dxa`).
  static const int narrowMarginTwips = 576;

  /// Inter-column spacing in 2-column print mode: 0.25 inches = 360 twips.
  static const int twoColumnGapTwips = 360;

  /// Compact line spacing `1.08x` (`240 * 1.08 = 259`).
  static const int compactLineSpacing = 259;

  /// Space after paragraph: `3pt` (`3 * 20 = 60` twips).
  static const int compactAfterTwips = 60;

  /// Default body font size: `10.5pt` (`21` half-points).
  static const int compactFontSizeHalfPoints = 21;

  static const String documentXmlHeader =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
      '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">\n'
      '  <w:body>\n';

  static const String emptyFallbackParagraphXml =
      '<w:p><w:r><w:t xml:space="preserve">(No extractable text found on the selected PDF pages.)</w:t></w:r></w:p>';

  static const String contentTypesXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
  <Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>
</Types>''';

  static const String rootRelsXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
</Relationships>''';

  static const String documentRelsXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
</Relationships>''';

  /// Effective printable width in twips inside current margins & column count.
  static int effectivePrintableWidthTwips(PdfToWordConfig config) {
    final margin = config.marginTwips.clamp(288, 1440);
    final totalPrintable = a4WidthTwips - (margin * 2);
    if (config.twoColumnPrintLayout) {
      return (totalPrintable - twoColumnGapTwips) ~/ 2;
    }
    return totalPrintable;
  }

  /// Renders a single [ReconstructedWordParagraph] into OOXML `<w:p>` XML.
  static String paragraphToOoxml(
    ReconstructedWordParagraph para, {
    required PdfToWordConfig config,
  }) {
    final afterTwips = config.paragraphAfterTwips.clamp(0, 240);
    final lineSpacing = config.lineSpacing240ths.clamp(200, 480);

    final buf = StringBuffer('<w:p><w:pPr>');
    buf.write('<w:pStyle w:val="Normal"/>');
    buf.write(
      '<w:spacing w:after="$afterTwips" w:line="$lineSpacing" w:lineRule="auto"/>',
    );

    if (para.segments.length > 1) {
      final usableWidth = effectivePrintableWidthTwips(config);
      buf.write('<w:tabs>');
      for (var i = 1; i < para.segments.length; i++) {
        final tabTwips = (para.segments[i].relativeLeft * usableWidth)
            .round()
            .clamp(540, usableWidth - 240);
        buf.write('<w:tab w:val="left" w:pos="$tabTwips"/>');
      }
      buf.write('</w:tabs>');
    }
    buf.write('</w:pPr>');

    final fontEsc = xmlEscape(config.primaryFontName);
    final csFontEsc = xmlEscape(config.complexScriptFontName);
    final sz = config.fontSizeHalfPoints.clamp(14, 48);

    for (var i = 0; i < para.segments.length; i++) {
      final seg = para.segments[i];
      if (i > 0) {
        buf.write('<w:r><w:tab/></w:r>');
      }
      buf.write('<w:r><w:rPr>');
      buf.write(
        '<w:rFonts w:ascii="$fontEsc" w:hAnsi="$fontEsc" w:cs="$csFontEsc" w:eastAsia="$fontEsc"/>',
      );
      if (seg.isBold || para.isBoldParagraph) {
        // Both <w:b/> and <w:bCs/> are required so Devanagari complex script bolds cleanly.
        buf.write('<w:b/><w:bCs/>');
      }
      buf.write('<w:sz w:val="$sz"/><w:szCs w:val="$sz"/>');
      buf.write('</w:rPr>');
      buf.write('<w:t xml:space="preserve">${xmlEscape(seg.text)}</w:t>');
      buf.write('</w:r>');
    }
    buf.write('</w:p>');
    return buf.toString();
  }

  /// Section properties (`<w:sectPr>`) with narrow 0.4in (`576 dxa`) print
  /// margins and optional `<w:cols w:num="2" w:space="360"/>` layout.
  static String buildSectionPropertiesXml(PdfToWordConfig config) {
    final margin = config.marginTwips.clamp(288, 1440);
    final colsXml = config.twoColumnPrintLayout
        ? '\n      <w:cols w:num="2" w:space="$twoColumnGapTwips"/>'
        : '';
    return '    <w:sectPr>\n'
        '      <w:pgSz w:w="$a4WidthTwips" w:h="$a4HeightTwips"/>\n'
        '      <w:pgMar w:top="$margin" w:right="$margin" w:bottom="$margin" w:left="$margin" w:header="360" w:footer="360" w:gutter="0"/>'
        '$colsXml\n'
        '    </w:sectPr>';
  }

  static String buildDocumentXmlFooter(PdfToWordConfig config) {
    return '\n${buildSectionPropertiesXml(config)}\n  </w:body>\n</w:document>';
  }

  static String buildDocumentXml(
    String bodyInnerXml, {
    required PdfToWordConfig config,
  }) {
    return '$documentXmlHeader$bodyInnerXml${buildDocumentXmlFooter(config)}';
  }

  static String buildStylesXml(PdfToWordConfig config) {
    final fontEsc = xmlEscape(config.primaryFontName);
    final csFontEsc = xmlEscape(config.complexScriptFontName);
    final sz = config.fontSizeHalfPoints.clamp(14, 48);
    final afterTwips = config.paragraphAfterTwips.clamp(0, 240);
    final lineSpacing = config.lineSpacing240ths.clamp(200, 480);

    return '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:docDefaults>
    <w:rPrDefault>
      <w:rPr>
        <w:rFonts w:ascii="$fontEsc" w:hAnsi="$fontEsc" w:cs="$csFontEsc" w:eastAsia="$fontEsc"/>
        <w:sz w:val="$sz"/>
        <w:szCs w:val="$sz"/>
        <w:lang w:val="hi-IN"/>
      </w:rPr>
    </w:rPrDefault>
    <w:pPrDefault>
      <w:pPr>
        <w:spacing w:after="$afterTwips" w:line="$lineSpacing" w:lineRule="auto"/>
      </w:pPr>
    </w:pPrDefault>
  </w:docDefaults>
  <w:style w:type="paragraph" w:default="1" w:styleId="Normal">
    <w:name w:val="Normal"/>
    <w:qFormat/>
  </w:style>
</w:styles>''';
  }

  /// In-memory `.docx` ZIP builder for tiny test payloads.
  static Uint8List buildDocxBytesFromBodyXml(
    String bodyXml, {
    required PdfToWordConfig config,
  }) {
    final documentXml = buildDocumentXml(bodyXml, config: config);
    final stylesXml = buildStylesXml(config);
    final archive = Archive()
      ..addFile(utf8ArchiveFile('[Content_Types].xml', contentTypesXml))
      ..addFile(utf8ArchiveFile('_rels/.rels', rootRelsXml))
      ..addFile(utf8ArchiveFile('word/_rels/document.xml.rels', documentRelsXml))
      ..addFile(utf8ArchiveFile('word/styles.xml', stylesXml))
      ..addFile(utf8ArchiveFile('word/document.xml', documentXml));
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  /// Disk-backed `.docx` ZIP packing via `ZipFileEncoder` inside `Isolate.run()`.
  static void packDocxWithZipFileEncoderSync({
    required String outputDocxPath,
    required String documentXmlFilePath,
    required String stylesXml,
  }) {
    final outFile = File(outputDocxPath);
    if (!outFile.parent.existsSync()) {
      outFile.parent.createSync(recursive: true);
    }
    final encoder = ZipFileEncoder();
    encoder.create(outputDocxPath);
    try {
      encoder.addArchiveFile(
        utf8ArchiveFile('[Content_Types].xml', contentTypesXml),
      );
      encoder.addArchiveFile(utf8ArchiveFile('_rels/.rels', rootRelsXml));
      encoder.addArchiveFile(
        utf8ArchiveFile('word/_rels/document.xml.rels', documentRelsXml),
      );
      encoder.addArchiveFile(utf8ArchiveFile('word/styles.xml', stylesXml));
      encoder.addFileSync(File(documentXmlFilePath), 'word/document.xml');
    } finally {
      encoder.closeSync();
    }
  }

  static ArchiveFile utf8ArchiveFile(String name, String xml) {
    final bytes = Uint8List.fromList(utf8.encode(xml));
    return ArchiveFile(name, bytes.length, bytes);
  }

  static String xmlEscape(String input) {
    final buf = StringBuffer();
    for (final rune in input.runes) {
      if (rune < 0x20 && rune != 0x09 && rune != 0x0A && rune != 0x0D) {
        continue;
      }
      switch (rune) {
        case 0x26:
          buf.write('&amp;');
        case 0x3C:
          buf.write('&lt;');
        case 0x3E:
          buf.write('&gt;');
        case 0x22:
          buf.write('&quot;');
        case 0x27:
          buf.write('&apos;');
        default:
          buf.writeCharCode(rune);
      }
    }
    return buf.toString();
  }
}
