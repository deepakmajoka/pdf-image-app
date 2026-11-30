import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:offlineerp/features/pdf_toolkit/presentation/pdf_merge_screen.dart';
import 'package:offlineerp/features/pdf_toolkit/presentation/pdf_sign_watermark_screen.dart';
import 'package:offlineerp/features/pdf_toolkit/presentation/pdf_split_screen.dart';
import 'package:offlineerp/features/pdf_toolkit/services/pdf_toolkit_service.dart';
import 'package:offlineerp/features/pdf_toolkit/services/signature_storage_service.dart';

Uint8List _sampleImg({int w = 180, int h = 240, bool transparent = false}) {
  final image = img.Image(width: w, height: h, numChannels: 4);
  if (!transparent) {
    img.fill(image, color: img.ColorRgba8(248, 250, 252, 255));
  } else {
    img.fill(image, color: img.ColorRgba8(0, 0, 0, 0));
    img.drawLine(
      image,
      x1: 10,
      y1: h ~/ 2,
      x2: w - 10,
      y2: h ~/ 3,
      color: img.ColorRgba8(15, 23, 42, 255),
    );
  }
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  test('PdfToolkitService.parsePageSelection handles ranges and duplicates', () {
    expect(
      PdfToolkitService.parsePageSelection('1, 3, 5-8, 3', 10),
      <int>[1, 3, 5, 6, 7, 8],
    );
    expect(PdfToolkitService.parsePageSelection('0, 15, abc', 10), isEmpty);
  });

  test('SignatureStorageService saves, lists, and deletes transparent PNGs', () async {
    final tempDir = await Directory.systemTemp.createTemp('docforge_sigs_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final storage = SignatureStorageService(baseDirProvider: () async => tempDir);
    final sigBytes = _sampleImg(w: 200, h: 80, transparent: true);

    final saved = await storage.saveSignature(sigBytes, label: 'My Signature');
    expect(await saved.file.exists(), isTrue);

    final list = await storage.listSignatures();
    expect(list.length, 1);
    expect(list.first.name, 'My_Signature');

    await storage.deleteSignature(saved);
    expect(await storage.listSignatures(), isEmpty);
  });

  test('PdfToolkitService.composeOverlayPdf builds valid PDF with watermark and signature', () async {
    final toolkit = PdfToolkitService();
    final pageImg = _sampleImg(w: 300, h: 420);
    final sigImg = _sampleImg(w: 160, h: 60, transparent: true);

    final pdfBytes = await toolkit.composeOverlayPdf(
      pages: [
        PdfPageRaster(
          pageNumber: 1,
          imageBytes: pageImg,
          widthPt: 595,
          heightPt: 842,
        ),
        PdfPageRaster(
          pageNumber: 2,
          imageBytes: pageImg,
          widthPt: 595,
          heightPt: 842,
        ),
      ],
      watermark: const WatermarkConfig(
        text: 'CONFIDENTIAL',
        opacity: 0.3,
        tiled: true,
      ),
      signature: SignaturePlacement(
        pngBytes: sigImg,
        targetPageNumber: 2,
        xFraction: 0.55,
        yFraction: 0.75,
        widthFraction: 0.3,
        aspectRatio: 160 / 60,
      ),
      title: 'Signed Test',
    );

    expect(pdfBytes.length, greaterThan(600));
    expect(ascii.decode(pdfBytes.sublist(0, 5)), '%PDF-');
  });

  testWidgets('Phase 5 toolkit screens render cleanly', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: PdfMergeScreen())),
    );
    expect(find.text('Merge PDFs'), findsOneWidget);

    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: PdfSplitScreen())),
    );
    expect(find.text('Split & Extract PDF'), findsOneWidget);

    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: PdfSignWatermarkScreen())),
    );
    expect(find.text('E-Sign PDF'), findsOneWidget);
    expect(find.text('Draw New'), findsOneWidget);
  });
}
