import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive_io.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:offlineerp/core/router/app_router.dart';
import 'package:offlineerp/core/router/app_routes.dart';
import 'package:offlineerp/features/header_footer_editor/services/header_footer_editor_service.dart';
import 'package:offlineerp/features/pdf_to_word/presentation/pdf_to_word_screen.dart';
import 'package:offlineerp/features/pdf_to_word/services/pdf_to_word_service.dart';
import 'package:offlineerp/features/tools/domain/tool_definition.dart';
import 'package:path/path.dart' as p;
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

String _readXmlEntry(Uint8List? docxBytes, String entryName) {
  expect(docxBytes, isNotNull);
  final archive = ZipDecoder().decodeBytes(docxBytes!);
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

    test(
      'Zero-RAM convertPdfToDisk streams document_body.xml via IOSink, zips with ZipFileEncoder, and deletes temp dir',
      () async {
        final tempRoot = Directory.systemTemp.createTempSync('p2w_disk_test_');
        try {
          final pdfFile = File(p.join(tempRoot.path, 'digital_exam.pdf'));
          await pdfFile.writeAsBytes(_buildDigitalEnglishPdfBytes(), flush: true);

          final res = await service.convertPdfToDisk(
            pdfPath: pdfFile.path,
            workRootDir: tempRoot,
            config: const PdfToWordConfig(
              engine: WordExtractionEngine.digitalUnicode,
              columnMode: WordColumnMode.singleColumn,
              ignoreHeaderFooter: true,
              topIgnoreFraction: 0.08,
              bottomIgnoreFraction: 0.08,
              insertPageBreaks: true,
            ),
          );

          expect(res.outputDocxFile, isNotNull);
          expect(await res.outputDocxFile!.exists(), isTrue);
          expect(res.docxBytes, isNull); // Zero-RAM: no bytes retained on result
          expect(res.pageCount, 2);

          final leftoverWorkDirs = tempRoot
              .listSync()
              .whereType<Directory>()
              .where(
                (d) => p.basename(d.path).startsWith('docforge_p2w_work_'),
              );
          expect(leftoverWorkDirs, isEmpty);

          final docxBytes = await res.readDocxBytes();
          final docXml = _readXmlEntry(docxBytes, 'word/document.xml');
          _readXmlEntry(docxBytes, 'word/styles.xml');
          _readXmlEntry(docxBytes, '[Content_Types].xml');
          expect(docXml.contains('Header Text Top Margin'), isFalse);
          expect(docXml, contains('Q. 1. Capital of India?'));
          expect(docXml, contains('<w:br w:type="page"/>'));
          expect(docXml, contains('Q. 2. National River?'));
        } finally {
          if (tempRoot.existsSync()) {
            tempRoot.deleteSync(recursive: true);
          }
        }
      },
    );

    test(
      'Zero-RAM convertCleanedPagePathsToDisk processes 1 page at a time via Devanagari OCR callback and ZipFileEncoder',
      () async {
        final tempRoot = Directory.systemTemp.createTempSync('p2w_ocr_test_');
        try {
          final blankImg = img.Image(width: 400, height: 600);
          img.fill(blankImg, color: img.ColorRgb8(255, 255, 255));
          final p1File = File(p.join(tempRoot.path, 'clean_0001.jpg'));
          final p2File = File(p.join(tempRoot.path, 'clean_0002.jpg'));
          await p1File.writeAsBytes(img.encodeJpg(blankImg), flush: true);
          await p2File.writeAsBytes(img.encodeJpg(blankImg), flush: true);

          var callIdx = 0;
          final ocrService = PdfToWordService(
            ocrRecognizer: (file) async {
              callIdx++;
              if (callIdx == 1) {
                return const [
                  WordLineElement(
                    text: 'प्रश्न 1. गंगा नदी',
                    left: 30,
                    top: 120,
                    width: 240,
                    height: 22,
                  ),
                ];
              }
              return const [
                WordLineElement(
                  text: 'प्रश्न 2. यमुना नदी',
                  left: 30,
                  top: 120,
                  width: 240,
                  height: 22,
                ),
              ];
            },
          );

          final res = await ocrService.convertCleanedPagePathsToDisk(
            cleanedPageFiles: [
              (pageNumber: 1, imagePath: p1File.path),
              (pageNumber: 2, imagePath: p2File.path),
            ],
            workRootDir: tempRoot,
            config: const PdfToWordConfig(
              ignoreHeaderFooter: false,
              insertPageBreaks: true,
            ),
          );

          expect(res.outputDocxFile, isNotNull);
          expect(await res.outputDocxFile!.exists(), isTrue);
          expect(res.ocrPageCount, 2);

          final docXml = _readXmlEntry(
            await res.readDocxBytes(),
            'word/document.xml',
          );
          expect(docXml, contains('प्रश्न 1. गंगा नदी'));
          expect(docXml, contains('<w:br w:type="page"/>'));
          expect(docXml, contains('प्रश्न 2. यमुना नदी'));
        } finally {
          if (tempRoot.existsSync()) {
            tempRoot.deleteSync(recursive: true);
          }
        }
      },
    );

    test(
      'Smart Paragraph Reflow merges broken question/translation lines across full width & breaks at question/script/option changes',
      () {
        const page = WordPageExtraction(
          pageNumber: 1,
          pageWidth: 600,
          pageHeight: 840,
          usedOcr: false,
          lines: [
            WordLineElement(
              text: '1. Which river originates from the govern-',
              left: 40,
              top: 80,
              width: 240,
              height: 14,
            ),
            WordLineElement(
              text: 'ment protected Gangotri glacier?',
              left: 40,
              top: 98,
              width: 220,
              height: 14,
            ),
            WordLineElement(
              text: 'सरकार द्वारा संरक्षित गंगोत्री हिमनद से',
              left: 40,
              top: 118,
              width: 230,
              height: 14,
            ),
            WordLineElement(
              text: 'कौन सी नदी निकलती है?',
              left: 40,
              top: 136,
              width: 200,
              height: 14,
            ),
            WordLineElement(
              text: '2. Second question starts cleanly.',
              left: 40,
              top: 158,
              width: 220,
              height: 14,
            ),
          ],
        );

        final res = service.buildDocxFromPages(
          pages: const [page],
          config: const PdfToWordConfig(
            ignoreHeaderFooter: false,
            smartParagraphReflow: true,
          ),
        );

        final docXml = _readXmlEntry(res.docxBytes, 'word/document.xml');
        expect(res.paragraphCount, 3);
        expect(
          docXml,
          contains(
            '1. Which river originates from the government protected Gangotri glacier?',
          ),
        );
        expect(
          docXml,
          contains(
            'सरकार द्वारा संरक्षित गंगोत्री हिमनद से कौन सी नदी निकलती है?',
          ),
        );
        expect(docXml, contains('2. Second question starts cleanly.'));
      },
    );

    test(
      'Compact MCQ Options consolidates 4 short options (<18 chars) into ONE tab-spaced row while keeping long options separate',
      () {
        const shortPage = WordPageExtraction(
          pageNumber: 1,
          pageWidth: 600,
          pageHeight: 840,
          usedOcr: false,
          lines: [
            WordLineElement(
              text: 'Q. 1. Capital of India?',
              left: 40,
              top: 80,
              width: 220,
              height: 14,
            ),
            WordLineElement(
              text: '(a) New Delhi',
              left: 40,
              top: 105,
              width: 110,
              height: 14,
            ),
            WordLineElement(
              text: '(b) Mumbai',
              left: 200,
              top: 106,
              width: 110,
              height: 14,
            ),
            WordLineElement(
              text: '(c) Chennai',
              left: 40,
              top: 130,
              width: 110,
              height: 14,
            ),
            WordLineElement(
              text: '(d) Kolkata',
              left: 200,
              top: 131,
              width: 110,
              height: 14,
            ),
          ],
        );

        final compactRes = service.buildDocxFromPages(
          pages: const [shortPage],
          config: const PdfToWordConfig(
            ignoreHeaderFooter: false,
            compactMcqRows: true,
          ),
        );

        // Q.1 paragraph + 1 single combined 4-option row = 2 paragraphs total!
        expect(compactRes.paragraphCount, 2);
        final compactXml = _readXmlEntry(
          compactRes.docxBytes,
          'word/document.xml',
        );
        expect(compactXml, contains('(a) New Delhi'));
        expect(compactXml, contains('(d) Kolkata'));
        expect(
          RegExp(r'<w:tab/>').allMatches(compactXml).length,
          3, // 3 tabs separating 4 options on 1 row
        );

        const longPage = WordPageExtraction(
          pageNumber: 1,
          pageWidth: 600,
          pageHeight: 840,
          usedOcr: false,
          lines: [
            WordLineElement(
              text: '(a) Very Long Geographical Description',
              left: 40,
              top: 105,
              width: 350,
              height: 14,
            ),
            WordLineElement(
              text: '(b) Another Very Long Option Here',
              left: 40,
              top: 130,
              width: 350,
              height: 14,
            ),
            WordLineElement(
              text: '(c) Third Very Long Option Text',
              left: 40,
              top: 155,
              width: 350,
              height: 14,
            ),
            WordLineElement(
              text: '(d) Fourth Very Long Option Text',
              left: 40,
              top: 180,
              width: 350,
              height: 14,
            ),
          ],
        );

        final longRes = service.buildDocxFromPages(
          pages: const [longPage],
          config: const PdfToWordConfig(
            ignoreHeaderFooter: false,
            compactMcqRows: true,
          ),
        );
        expect(longRes.paragraphCount, 4);
      },
    );

    test(
      'Print Layout & Page-Saver emits 0.4in (576 dxa) margins, 1.08x/3pt spacing, 10.5pt font, and <w:cols w:num="2" w:space="360"/> toggle',
      () {
        const page = WordPageExtraction(
          pageNumber: 1,
          pageWidth: 600,
          pageHeight: 840,
          usedOcr: false,
          lines: [
            WordLineElement(
              text: '1. Sample Question',
              left: 40,
              top: 100,
              width: 200,
              height: 14,
            ),
          ],
        );

        final singlePrint = service.buildDocxFromPages(
          pages: const [page],
          config: const PdfToWordConfig(
            ignoreHeaderFooter: false,
            twoColumnPrintLayout: false,
          ),
        );
        final singleDoc = _readXmlEntry(
          singlePrint.docxBytes,
          'word/document.xml',
        );
        final styles = _readXmlEntry(singlePrint.docxBytes, 'word/styles.xml');
        expect(
          singleDoc,
          contains(
            '<w:pgMar w:top="576" w:right="576" w:bottom="576" w:left="576"',
          ),
        );
        expect(
          singleDoc,
          contains('<w:spacing w:after="60" w:line="259" w:lineRule="auto"/>'),
        );
        expect(singleDoc, contains('<w:sz w:val="21"/><w:szCs w:val="21"/>'));
        expect(styles, contains('<w:sz w:val="21"/>'));
        expect(singleDoc.contains('<w:cols'), isFalse);

        final twoColPrint = service.buildDocxFromPages(
          pages: const [page],
          config: const PdfToWordConfig(
            ignoreHeaderFooter: false,
            twoColumnPrintLayout: true,
          ),
        );
        final twoColDoc = _readXmlEntry(
          twoColPrint.docxBytes,
          'word/document.xml',
        );
        expect(twoColDoc, contains('<w:cols w:num="2" w:space="360"/>'));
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
