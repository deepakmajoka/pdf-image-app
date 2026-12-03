import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:offlineerp/core/router/app_router.dart';
import 'package:offlineerp/core/router/app_routes.dart';
import 'package:offlineerp/features/pdf_annotator/presentation/pdf_annotator_screen.dart';
import 'package:offlineerp/features/pdf_annotator/services/pdf_annotator_service.dart';
import 'package:offlineerp/features/templates/presentation/templates_hub_screen.dart';
import 'package:offlineerp/features/templates/services/document_templates_service.dart';
import 'package:offlineerp/features/tools/domain/tool_definition.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

Uint8List _sampleWhitePageJpg() {
  final image = img.Image(width: 240, height: 320);
  img.fill(image, color: img.ColorRgb8(255, 255, 255));
  return Uint8List.fromList(img.encodeJpg(image, quality: 90));
}

Uint8List _sampleSigPng() {
  final sig = img.Image(width: 120, height: 40, numChannels: 4);
  img.fill(sig, color: img.ColorRgba8(0, 0, 0, 0));
  img.drawLine(
    sig,
    x1: 10,
    y1: 25,
    x2: 100,
    y2: 12,
    color: img.ColorRgba8(15, 23, 42, 255),
    thickness: 3,
  );
  return Uint8List.fromList(img.encodePng(sig));
}

void main() {
  test('PdfAnnotatorService embeds highlights, ink strokes & sticky callouts in PDF', () async {
    final pdfBytes = await PdfAnnotatorService.buildAnnotatedPdfFromInputs([
      AnnotatedPageInput(
        imageBytes: _sampleWhitePageJpg(),
        widthPt: 595,
        heightPt: 842,
        strokes: [
          AnnotationStroke(
            points: const [Offset(0.1, 0.2), Offset(0.6, 0.2)],
            isHighlighter: true,
            colorValue: HighlightColorPreset.yellow.colorValue,
            widthFraction: 0.03,
          ),
          AnnotationStroke(
            points: const [Offset(0.2, 0.5), Offset(0.5, 0.6)],
            isHighlighter: false,
            colorValue: PenColorPreset.indigo.colorValue,
            widthFraction: 0.005,
          ),
        ],
        callouts: const [
          StickyCallout(
            id: 'note_1',
            text: 'Verify Clause 4B',
            xNorm: 0.3,
            yNorm: 0.4,
          ),
        ],
      ),
    ]);

    expect(ascii.decode(pdfBytes.take(5).toList()), '%PDF-');
    final loaded = sf.PdfDocument(inputBytes: pdfBytes);
    expect(loaded.pages.count, 1);
    final extracted = sf.PdfTextExtractor(loaded)
        .extractText()
        .replaceAll(RegExp(r'\s+'), ' ');
    loaded.dispose();
    expect(extracted, contains('Verify Clause 4B'));
  });

  test('DocumentTemplatesService computes GST, INR words & builds GST/HRA/Resume PDFs', () async {
    final words = DocumentTemplatesService.amountToWordsInr(123456.50);
    expect(words, 'One Lakh Twenty Three Thousand Four Hundred Fifty Six Rupees and Fifty Paise Only');

    final service = DocumentTemplatesService();

    // 1. GST Invoice (Intrastate CGST + SGST + Signature PNG)
    final gstData = GstInvoiceData(
      invoiceNumber: 'INV-88',
      invoiceDate: DateTime(2026, 12, 3),
      sellerName: 'Vertex Tech Solutions Pvt Ltd',
      sellerGstin: '07AAACV1234F1Z5',
      sellerAddress: 'Connaught Place, New Delhi',
      buyerName: 'Bharat Traders',
      buyerGstin: '09AAACB5678G1Z2',
      buyerAddress: 'Noida Sector 18',
      items: const [
        GstLineItem(
          description: 'Cloud Migration Audit',
          hsnSac: '998313',
          quantity: 2,
          rate: 5000,
          gstPercent: 18,
        ),
      ],
      signatureBytes: _sampleSigPng(),
    );
    final totals = DocumentTemplatesService.computeGstTotals(gstData);
    expect(totals.taxableSubtotal, 10000);
    expect(totals.cgst, 900);
    expect(totals.sgst, 900);
    expect(totals.igst, 0);
    expect(totals.grandTotal, 11800);

    final gstPdf = await service.buildGstInvoicePdf(gstData);
    expect(ascii.decode(gstPdf.take(5).toList()), '%PDF-');
    final loadedGst = sf.PdfDocument(inputBytes: gstPdf);
    final gstText = sf.PdfTextExtractor(loadedGst)
        .extractText()
        .replaceAll(RegExp(r'\s+'), ' ');
    loadedGst.dispose();
    expect(gstText, contains('TAX INVOICE'));
    expect(gstText, contains('11800.00'));
    expect(gstText, contains('Eleven Thousand Eight Hundred Rupees Only'));

    // 2. HRA Rent Receipt
    final hraPdf = await service.buildHraRentReceiptPdf(
      HraRentReceiptData(
        receiptNumber: 'HRA-12',
        receiptDate: DateTime(2026, 12, 1),
        tenantName: 'Ananya Verma',
        landlordName: 'Ramesh Gupta',
        landlordPan: 'ABCDE1234F',
        propertyAddress: 'Flat 402, Saket, New Delhi',
        monthlyRent: 24000,
        periodLabel: 'November 2026',
      ),
    );
    final loadedHra = sf.PdfDocument(inputBytes: hraPdf);
    final hraText = sf.PdfTextExtractor(loadedHra)
        .extractText()
        .replaceAll(RegExp(r'\s+'), ' ');
    loadedHra.dispose();
    expect(hraText, contains('RENT RECEIPT'));
    expect(hraText, contains('ABCDE1234F'));
    expect(hraText, contains('Revenue Stamp'));

    // 3. ATS Resume
    final resPdf = await service.buildAtsResumePdf(
      const ResumeTemplateData(
        fullName: 'Vikram Mehta',
        headline: 'Mobile Systems Architect',
        email: 'vikram@example.com',
        phone: '+91 98111 22334',
        location: 'Bengaluru',
        summary: '10 years building offline-first Flutter and Android apps.',
        skills: ['Flutter', 'Dart', 'SQLite', 'Kotlin'],
        experiences: [
          ResumeExperienceItem(
            role: 'Staff Engineer',
            company: 'FinEdge Labs',
            period: '2021 - Present',
            bullets: ['Architected local encryption vault with zero cloud dependency.'],
          ),
        ],
        education: [
          ResumeEducationItem(
            degree: 'B.Tech CSE',
            institution: 'IIT Kanpur',
            year: '2016',
          ),
        ],
      ),
    );
    final loadedRes = sf.PdfDocument(inputBytes: resPdf);
    final resText = sf.PdfTextExtractor(loadedRes)
        .extractText()
        .replaceAll(RegExp(r'\s+'), ' ');
    loadedRes.dispose();
    expect(resText, contains('Vikram Mehta'));
    expect(resText, contains('PROFESSIONAL SUMMARY'));
    expect(resText, contains('EXPERIENCE'));
  });

  testWidgets('Phase 17 screens render cleanly & routes resolve in AppRouter', (
    tester,
  ) async {
    expect(ToolCatalog.byRoute(AppRoutes.pdfAnnotator), isNotNull);
    expect(ToolCatalog.byRoute(AppRoutes.documentTemplates), isNotNull);

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          onGenerateRoute: AppRouter.onGenerateRoute,
          home: PdfAnnotatorScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('PDF Highlighter & Markup'), findsOneWidget);

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          onGenerateRoute: AppRouter.onGenerateRoute,
          home: TemplatesHubScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Instant Document Templates'), findsOneWidget);
    expect(find.text('GST Invoice'), findsOneWidget);
    expect(find.text('HRA Receipt'), findsOneWidget);
    expect(find.text('ATS Resume'), findsOneWidget);

    await tester.tap(find.text('HRA Receipt'));
    await tester.pumpAndSettle();
    expect(find.text('HRA Rent Receipt Details'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Generate HRA Rent Receipt PDF'),
      300,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Generate HRA Rent Receipt PDF'), findsOneWidget);

    await tester.tap(find.text('ATS Resume'));
    await tester.pumpAndSettle();
    expect(find.text('Personal & Contact Details'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Generate ATS Resume PDF'),
      300,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Generate ATS Resume PDF'), findsOneWidget);
  });
}
