import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offlineerp/core/router/app_router.dart';
import 'package:offlineerp/core/router/app_routes.dart';
import 'package:offlineerp/features/header_footer_editor/services/header_footer_editor_service.dart';
import 'package:offlineerp/features/pdf_to_word/presentation/pdf_to_word_screen.dart';
import 'package:offlineerp/features/pdf_to_word/services/pdf_to_word_service.dart';
import 'package:offlineerp/features/tools/domain/tool_definition.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

Uint8List _buildDigitalEnglishPdfBytes() {
  final doc = sf.PdfDocument();
  final font = sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 12);

  final p1 = doc.pages.add();
  p1.graphics.drawString(
    'Header Text Top Margin',
    font,
    bounds: const ui.Rect.fromLTWH(40, 18, 400, 20),
  );
  p1.graphics.drawString(
    'Q. 1. Capital of India?',
    font,
    bounds: const ui.Rect.fromLTWH(40, 120, 400, 20),
  );
  p1.graphics.drawString(
    '(A) New Delhi',
    font,
    bounds: const ui.Rect.fromLTWH(40, 155, 160, 20),
  );
  p1.graphics.drawString(
    '(B) Mumbai',
    font,
    bounds: const ui.Rect.fromLTWH(280, 155, 160, 20),
  );
  p1.graphics.drawString(
    'Footer Page 1 of 2',
    font,
    bounds: const ui.Rect.fromLTWH(40, 810, 400, 20),
  );

  final p2 = doc.pages.add();
  p2.graphics.drawString(
    'Q. 2. National River?',
    font,
    bounds: const ui.Rect.fromLTWH(40, 120, 400, 20),
  );
  final bytes = Uint8List.fromList(doc.saveSync());
  doc.dispose();
  return bytes;
}

String _readXmlEntry(Uint8List docxBytes, String entryName) {
  final archive = ZipDecoder().decodeBytes(docxBytes);
  final file = archive.findFile(entryName);
  expect(file, isNotNull, reason: 'Missing $entryName in .docx archive');
  return utf8.decode(file!.content as List<int>);
}

void main() {
  group('PdfToWordService layout, Hindi & OpenXML tests', () {
    final service = PdfToWordService();

    test(
      'Single Column sorts Y strictly, keeps 6px lines together with tab stops, ignores margins, and preserves UTF-8 Hindi',
      () {
        const page = WordPageExtraction(
          pageNumber: 1,
          pageWidth: 600,
          pageHeight: 840,
          usedOcr: true,
          lines: [
            WordLineElement(
              text: 'Footer Page 1',
              left: 220,
              top: 805,
              width: 120,
              height: 16,
            ),
            WordLineElement(
              text: '(B) मुंबई',
              left: 300,
              top: 203,
              width: 110,
              height: 18,
            ),
            WordLineElement(
              text: 'Header Exam Name',
              left: 200,
              top: 15,
              width: 180,
              height: 16,
            ),
            WordLineElement(
              text: '(A) दिल्ली',
              left: 50,
              top: 200,
              width: 110,
              height: 18,
            ),
            WordLineElement(
              text: 'प्रश्न 1. भारत की राजधानी क्या है?',
              left: 50,
              top: 140,
              width: 340,
              height: 20,
            ),
            WordLineElement(
              text: 'उत्तर: (A)',
              left: 50,
              top: 245,
              width: 120,
              height: 18,
            ),
          ],
        );

        final res = service.buildDocxFromPages(
          pages: const [page],
          config: const PdfToWordConfig(
            columnMode: WordColumnMode.singleColumn,
            ignoreHeaderFooter: true,
            topIgnoreFraction: 0.08,
            bottomIgnoreFraction: 0.08,
          ),
        );

        final docXml = _readXmlEntry(res.docxBytes, 'word/document.xml');
        final stylesXml = _readXmlEntry(res.docxBytes, 'word/styles.xml');
        _readXmlEntry(res.docxBytes, '[Content_Types].xml');
        _readXmlEntry(res.docxBytes, '_rels/.rels');
        _readXmlEntry(res.docxBytes, 'word/_rels/document.xml.rels');

        // Margin noise stripped
        expect(docXml.contains('Header Exam Name'), isFalse);
        expect(docXml.contains('Footer Page 1'), isFalse);

        // Strict reading order & tab alignment
        final qIdx = docXml.indexOf('प्रश्न 1. भारत की राजधानी क्या है?');
        final aIdx = docXml.indexOf('(A) दिल्ली');
        final bIdx = docXml.indexOf('(B) मुंबई');
        final ansIdx = docXml.indexOf('उत्तर: (A)');
        expect(qIdx, greaterThan(0));
        expect(qIdx, lessThan(aIdx));
        expect(aIdx, lessThan(bIdx));
        expect(bIdx, lessThan(ansIdx));
        expect(docXml, contains('<w:tab/>'));
        expect(docXml, contains('<w:b/><w:bCs/>'));
        expect(stylesXml, contains('Noto Sans Devanagari'));
        expect(stylesXml, contains('Mangal'));
      },
    );

    test(
      '2-Column Exam Paper splits X < 48% left first then X >= 48% right without interleaving',
      () {
        const page = WordPageExtraction(
          pageNumber: 1,
          pageWidth: 600,
          pageHeight: 840,
          usedOcr: false,
          lines: [
            WordLineElement(
              text: 'प्रश्न 2. दायां स्तंभ सवाल?',
              left: 320,
              top: 100,
              width: 220,
              height: 18,
            ),
            WordLineElement(
              text: 'प्रश्न 1. बायां स्तंभ सवाल?',
              left: 40,
              top: 100,
              width: 220,
              height: 18,
            ),
            WordLineElement(
              text: '(A) बायां विकल्प',
              left: 40,
              top: 140,
              width: 180,
              height: 18,
            ),
            WordLineElement(
              text: '(A) दायां विकल्प',
              left: 320,
              top: 140,
              width: 180,
              height: 18,
            ),
          ],
        );

        final res = service.buildDocxFromPages(
          pages: const [page],
          config: const PdfToWordConfig(
            columnMode: WordColumnMode.twoColumnExam,
            ignoreHeaderFooter: false,
          ),
        );

        final docXml = _readXmlEntry(res.docxBytes, 'word/document.xml');
        final q1 = docXml.indexOf('प्रश्न 1. बायां स्तंभ सवाल?');
        final a1 = docXml.indexOf('(A) बायां विकल्प');
        final q2 = docXml.indexOf('प्रश्न 2. दायां स्तंभ सवाल?');
        final a2 = docXml.indexOf('(A) दायां विकल्प');

        expect(q1, greaterThan(0));
        expect(q1, lessThan(a1));
        expect(a1, lessThan(q2));
        expect(q2, lessThan(a2));
      },
    );

    test(
      'Page-by-Page isolation inserts explicit <w:br w:type="page"/> between pages',
      () {
        final pdfBytes = _buildDigitalEnglishPdfBytes();
        final extracted = PdfToWordService.extractDigitalUnicodePagesSync(
          pdfBytes,
        );
        expect(extracted.length, 2);

        final res = service.buildDocxFromPages(
          pages: extracted,
          config: const PdfToWordConfig(
            ignoreHeaderFooter: true,
            topIgnoreFraction: 0.08,
            bottomIgnoreFraction: 0.08,
            insertPageBreaks: true,
          ),
        );

        final docXml = _readXmlEntry(res.docxBytes, 'word/document.xml');
        expect(docXml.contains('Header Text Top Margin'), isFalse);
        expect(docXml.contains('Footer Page 1 of 2'), isFalse);
        expect(docXml, contains('Q. 1. Capital of India?'));
        expect(docXml, contains('<w:br w:type="page"/>'));
        expect(docXml, contains('Q. 2. National River?'));
        expect(res.boldQuestionCount, greaterThanOrEqualTo(2));
      },
    );

    test(
      'looksLikeLegacyHindiFontOrGarbled distinguishes Unicode Devanagari vs KrutiDev',
      () {
        expect(
          PdfToWordService.looksLikeLegacyHindiFontOrGarbled(const [
            WordLineElement(
              text: 'प्रश्न 1. भारत की राजधानी',
              left: 20,
              top: 40,
              width: 200,
              height: 16,
            ),
          ]),
          isFalse,
        );

        expect(
          PdfToWordService.looksLikeLegacyHindiFontOrGarbled(const [
            WordLineElement(
              text: "iz'u 1- Hkkjr dh jkt/kkuh",
              left: 20,
              top: 40,
              width: 200,
              height: 16,
            ),
          ]),
          isTrue,
        );
      },
    );

    test(
      'Custom ManualBlankBox filters out stamped box text during Word reconstruction',
      () {
        const page = WordPageExtraction(
          pageNumber: 1,
          pageWidth: 500,
          pageHeight: 800,
          usedOcr: false,
          lines: [
            WordLineElement(
              text: 'COACHING LOGO',
              left: 360,
              top: 320,
              width: 100,
              height: 20,
            ),
            WordLineElement(
              text: '1. Real Question Here',
              left: 40,
              top: 200,
              width: 200,
              height: 18,
            ),
          ],
        );

        final res = service.buildDocxFromPages(
          pages: const [page],
          config: const PdfToWordConfig(
            ignoreHeaderFooter: false,
            manualBlankBoxes: [
              ManualBlankBox(
                leftFrac: 0.65,
                topFrac: 0.35,
                rightFrac: 0.96,
                bottomFrac: 0.48,
              ),
            ],
          ),
        );

        final docXml = _readXmlEntry(res.docxBytes, 'word/document.xml');
        expect(docXml.contains('COACHING LOGO'), isFalse);
        expect(docXml, contains('1. Real Question Here'));
      },
    );
  });

  group('PDF to Word catalog, route & widget tests', () {
    test('ToolCatalog includes pdf_to_word and AppRouter resolves route', () {
      final tool = ToolCatalog.all.firstWhere((t) => t.id == 'pdf_to_word');
      expect(tool.route, AppRoutes.pdfToWord);
      expect(tool.isReady, isTrue);

      final route = AppRouter.onGenerateRoute(
        const RouteSettings(name: AppRoutes.pdfToWord),
      );
      expect(route, isA<MaterialPageRoute<void>>());
    });

    testWidgets('PdfToWordScreen renders cleanly with controls', (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: PdfToWordScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('PDF to Hindi Word (.docx)'), findsOneWidget);
      expect(find.text('Pick PDF'), findsOneWidget);
    });
  });
}
