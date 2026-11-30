import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:offlineerp/features/id_card/presentation/id_card_maker_screen.dart';
import 'package:offlineerp/features/id_card/services/id_card_pdf_service.dart';
import 'package:offlineerp/features/scanner/presentation/document_scanner_screen.dart';
import 'package:offlineerp/features/scanner/services/document_scanner_service.dart';

Uint8List _createSamplePngBytes({int width = 120, int height = 80}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(79, 70, 229));
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  test('IdCardPdfService builds valid A4 portrait PDF from front and back', () async {
    final service = IdCardPdfService();
    final frontBytes = _createSamplePngBytes(width: 300, height: 190);
    final backBytes = _createSamplePngBytes(width: 300, height: 190);

    final pdfBytes = await service.buildA4PortraitPdfFromBytes(
      frontBytes: frontBytes,
      backBytes: backBytes,
      title: 'Test ID Card',
      printSize: IdCardPrintSize.standard,
    );

    expect(pdfBytes.length, greaterThan(500));
    expect(ascii.decode(pdfBytes.sublist(0, 5)), '%PDF-');
  });

  test('DocumentScannerService merges pages to PDF and encodes JPG', () async {
    final tempDir = await Directory.systemTemp.createTemp('docforge_test_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final pngBytes = _createSamplePngBytes(width: 200, height: 280);
    final page1 = File('${tempDir.path}/p1.png')..writeAsBytesSync(pngBytes);
    final page2 = File('${tempDir.path}/p2.png')..writeAsBytesSync(pngBytes);

    final scannerService = DocumentScannerService();
    final pdfBytes = await scannerService.buildMergedPdf(
      <File>[page1, page2],
      documentTitle: 'Multi Page Scan',
    );
    expect(ascii.decode(pdfBytes.sublist(0, 5)), '%PDF-');

    final jpgBytes = await scannerService.encodeAsJpg(page1);
    expect(jpgBytes.length, greaterThan(100));
    expect(jpgBytes[0], 0xFF);
    expect(jpgBytes[1], 0xD8);
  });

  testWidgets('DocumentScannerScreen renders empty scanner prompt', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: DocumentScannerScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Document Scanner'), findsOneWidget);
    expect(find.text('Smart Multi-Page Scanner'), findsOneWidget);
    expect(find.text('Start Scanning Documents'), findsOneWidget);
  });

  testWidgets('IdCardMakerScreen renders Front and Back side slots', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: IdCardMakerScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('ID Card (Front + Back)'), findsOneWidget);
    expect(find.text('Scan/Pick Front Side'), findsOneWidget);
    expect(find.text('Scan/Pick Back Side'), findsOneWidget);
  });
}
