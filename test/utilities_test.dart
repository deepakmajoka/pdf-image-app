import 'dart:math';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:offlineerp/core/database/history_db.dart';
import 'package:offlineerp/core/services/file_save_service.dart';
import 'package:offlineerp/features/photo_resizer/presentation/batch_photo_compressor_screen.dart';
import 'package:offlineerp/features/photo_resizer/services/batch_photo_compressor_service.dart';
import 'package:offlineerp/features/photo_resizer/services/photo_resizer_service.dart';
import 'package:offlineerp/features/qr_tool/presentation/qr_barcode_screen.dart';
import 'package:offlineerp/features/qr_tool/services/qr_generator_service.dart';

Uint8List _noisyImage({int w = 360, int h = 260, int seed = 1}) {
  final image = img.Image(width: w, height: h);
  final rng = Random(seed);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      image.setPixelRgb(
        x,
        y,
        (x * 5 + rng.nextInt(140)) % 256,
        (y * 7 + rng.nextInt(140)) % 256,
        ((x + y) * 3 + rng.nextInt(140)) % 256,
      );
    }
  }
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  test(
    'BatchPhotoCompressorService compresses multiple images below target KB into a valid ZIP',
    () async {
      final batchService = BatchPhotoCompressorService(
        resizerService: PhotoResizerService(),
        fileSaveService: FileSaveService(historyDb: HistoryDb()),
      );

      final inputs = [
        (name: 'photo_one.png', bytes: _noisyImage(seed: 1)),
        (name: 'photo_two.png', bytes: _noisyImage(seed: 2)),
        (name: 'photo_one.png', bytes: _noisyImage(seed: 3)),
      ];

      const targetBytes = 20 * 1024;
      final res = await batchService.compressBuffers(
        inputs: inputs,
        format: PhotoOutputFormat.jpg,
        targetBytes: targetBytes,
        createZip: true,
      );

      expect(res.items.length, 3);
      for (final item in res.items) {
        expect(item.result.outputSizeBytes, lessThanOrEqualTo(targetBytes));
      }
      expect(res.zipBytes, isNotNull);

      final decodedZip = ZipDecoder().decodeBytes(res.zipBytes!);
      expect(decodedZip.files.length, 3);
      expect(decodedZip.files.map((f) => f.name).toSet().length, 3);
    },
  );

  test('QrGeneratorService renders crisp PNG bytes for offline QR', () async {
    final qrService = QrGeneratorService();
    final pngBytes = await qrService.generateQrPngBytes(
      data: 'https://docforge.offline/test',
      sizePx: 512,
    );

    expect(pngBytes.length, greaterThan(500));
    // PNG magic bytes: 0x89 0x50 0x4E 0x47
    expect(pngBytes.sublist(0, 4), <int>[0x89, 0x50, 0x4E, 0x47]);
  });

  testWidgets('BatchPhotoCompressorScreen and QrBarcodeScreen render cleanly', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: BatchPhotoCompressorScreen()),
      ),
    );
    expect(find.text('Batch Photo Compressor'), findsNWidgets(2));
    expect(find.text('Select Multiple Photos'), findsOneWidget);

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: QrBarcodeScreen(initialMode: QrToolMode.generate)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('QR & Barcode Tool'), findsOneWidget);
    expect(find.text('Save QR PNG to History'), findsOneWidget);
  });
}
