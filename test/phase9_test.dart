import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:offlineerp/core/database/history_db.dart';
import 'package:offlineerp/core/services/file_save_service.dart';
import 'package:offlineerp/features/batch_compressor/presentation/batch_compressor_screen.dart';
import 'package:offlineerp/features/batch_compressor/services/batch_zip_service.dart';
import 'package:offlineerp/features/pdf_security/presentation/pdf_security_screen.dart';
import 'package:offlineerp/features/pdf_security/services/pdf_security_service.dart';
import 'package:offlineerp/features/photo_resizer/services/batch_photo_compressor_service.dart';
import 'package:offlineerp/features/photo_resizer/services/photo_resizer_service.dart';
import 'package:offlineerp/features/tools/domain/tool_definition.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

Uint8List _testImageBytes(int seed) {
  final image = img.Image(width: 480, height: 360);
  for (int y = 0; y < image.height; y++) {
    for (int x = 0; x < image.width; x++) {
      image.setPixelRgb(
        x,
        y,
        (x * 3 + seed) % 255,
        (y * 5 + seed) % 255,
        ((x + y) * 7) % 255,
      );
    }
  }
  return Uint8List.fromList(img.encodeJpg(image, quality: 92));
}

Future<Uint8List> _samplePdfBytes() async {
  final doc = pw.Document();
  doc.addPage(
    pw.Page(
      build: (_) => pw.Center(child: pw.Text('DocForge Confidential Page 1')),
    ),
  );
  doc.addPage(
    pw.Page(
      build: (_) => pw.Center(child: pw.Text('DocForge Confidential Page 2')),
    ),
  );
  return Uint8List.fromList(await doc.save());
}

void main() {
  test('PdfSecurityService encrypts PDF with password and unlocks permanently', () async {
    final service = PdfSecurityService();
    final plainPdf = await _samplePdfBytes();

    expect(await service.isPdfLocked(plainPdf), isFalse);

    final lockedPdf = await service.protectPdf(
      pdfBytes: plainPdf,
      openPassword: 'Secret@2026',
      strength: PdfEncryptionStrength.aes256,
    );
    expect(await service.isPdfLocked(lockedPdf), isTrue);

    // Wrong password must fail cleanly.
    await expectLater(
      service.unlockPdf(pdfBytes: lockedPdf, currentPassword: 'WrongPassword'),
      throwsA(isA<PdfSecurityException>()),
    );

    // Correct password removes encryption permanently.
    final unlockedPdf = await service.unlockPdf(
      pdfBytes: lockedPdf,
      currentPassword: 'Secret@2026',
    );
    expect(await service.isPdfLocked(unlockedPdf), isFalse);

    final verifiedDoc = sf.PdfDocument(inputBytes: unlockedPdf);
    expect(verifiedDoc.pages.count, 2);
    verifiedDoc.dispose();
  });

  test('BatchZipService enforces 25-image cap and zips compressed outputs cleanly', () async {
    final fakeFiles = List.generate(30, (i) => File('/tmp/photo_$i.jpg'));
    final merged = BatchZipService.mergeWithCap(const [], fakeFiles);
    expect(merged.merged.length, BatchZipService.maxImages);
    expect(merged.droppedCount, 5);

    final resizer = PhotoResizerService();
    final db = HistoryDb();
    final fileSave = FileSaveService(historyDb: db);
    final coreBatch = BatchPhotoCompressorService(
      resizerService: resizer,
      fileSaveService: fileSave,
    );
    final zipService = BatchZipService(
      coreService: coreBatch,
      fileSaveService: fileSave,
    );

    final progressLog = <int>[];
    final out = await zipService.compressBuffers(
      inputs: [
        (name: 'id_one.jpg', bytes: _testImageBytes(10)),
        (name: 'id_two.jpg', bytes: _testImageBytes(70)),
      ],
      format: PhotoOutputFormat.jpg,
      targetBytes: 50 * 1024,
      createZip: true,
      onProgress: (current, total, _) => progressLog.add(current),
    );

    expect(progressLog, [1, 2]);
    expect(out.items.length, 2);
    for (final item in out.items) {
      expect(item.result.outputSizeBytes, lessThanOrEqualTo(50 * 1024));
    }
    expect(out.zipBytes, isNotNull);
    final archive = ZipDecoder().decodeBytes(out.zipBytes!);
    expect(archive.files.length, 2);
  });

  testWidgets('Phase 9 screens render cleanly and catalog activates Lock/Unlock PDF', (
    tester,
  ) async {
    expect(ToolCatalog.all.any((t) => t.id == 'pdf_security' && t.isReady), isTrue);

    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: PdfSecurityScreen())),
    );
    expect(find.text('Lock / Unlock PDF'), findsOneWidget);
    expect(find.text('Lock PDF'), findsOneWidget);
    expect(find.text('Unlock PDF'), findsOneWidget);

    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: BatchCompressorScreen())),
    );
    expect(find.text('Batch Compressor & Zipper'), findsOneWidget);
    expect(find.text('Select Photos (Up to 25)'), findsOneWidget);
  });
}
