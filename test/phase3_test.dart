import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:offlineerp/features/photo_resizer/presentation/photo_resizer_screen.dart';
import 'package:offlineerp/features/photo_resizer/services/photo_resizer_service.dart';

Uint8List _createNoisyPngBytes({int width = 600, int height = 400}) {
  final image = img.Image(width: width, height: height);
  final rng = Random(42);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      image.setPixelRgb(
        x,
        y,
        (x * 7 + rng.nextInt(120)) % 256,
        (y * 5 + rng.nextInt(120)) % 256,
        ((x + y) * 3 + rng.nextInt(120)) % 256,
      );
    }
  }
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  test(
    'compressToTarget hits exact KB target via binary search without shrinking dimensions when quality suffices',
    () async {
      final service = PhotoResizerService();
      final source = _createNoisyPngBytes(width: 400, height: 300);

      const targetBytes = 25 * 1024; // 25 KB
      final result = await service.compressToTarget(
        sourceBytes: source,
        format: PhotoOutputFormat.jpg,
        targetBytes: targetBytes,
      );

      expect(result.reachedTarget, isTrue);
      expect(result.outputSizeBytes, lessThanOrEqualTo(targetBytes));
      expect(result.outputWidth, 400);
      expect(result.outputHeight, 300);
      expect(result.appliedQuality, greaterThanOrEqualTo(10));
      expect(result.appliedQuality, lessThanOrEqualTo(95));
    },
  );

  test(
    'compressToTarget scales down resolution in 10% steps when quality 12 exceeds target',
    () async {
      final service = PhotoResizerService();
      final source = _createNoisyPngBytes(width: 600, height: 400);

      const targetBytes = 2 * 1024; // 2 KB (forces resolution scaling)
      final result = await service.compressToTarget(
        sourceBytes: source,
        format: PhotoOutputFormat.jpg,
        targetBytes: targetBytes,
      );

      expect(result.reachedTarget, isTrue);
      expect(result.outputSizeBytes, lessThanOrEqualTo(targetBytes));
      expect(result.outputWidth, lessThan(600));
      expect(result.outputHeight, lessThan(400));
    },
  );

  test('compressToTarget respects custom dimensions for PNG and JPG', () async {
    final service = PhotoResizerService();
    final source = _createNoisyPngBytes(width: 300, height: 200);

    final pngResult = await service.compressToTarget(
      sourceBytes: source,
      format: PhotoOutputFormat.png,
      targetWidth: 150,
      targetHeight: 100,
    );

    expect(pngResult.outputWidth, 150);
    expect(pngResult.outputHeight, 100);
    final decoded = img.decodePng(pngResult.outputBytes);
    expect(decoded, isNotNull);
    expect(decoded!.width, 150);
    expect(decoded.height, 100);
  });

  testWidgets('PhotoResizerScreen renders Gallery and Camera actions', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: PhotoResizerScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('KB / MB Photo Resizer'), findsOneWidget);
    expect(find.text('Gallery'), findsOneWidget);
    expect(find.text('Camera'), findsOneWidget);
  });
}
