import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:offlineerp/core/utils/network_guard.dart';
import 'package:offlineerp/features/bg_remover/presentation/bg_remover_screen.dart';
import 'package:offlineerp/features/bg_remover/services/bg_remover_service.dart';
import 'package:offlineerp/features/passport_maker/domain/govt_exam_preset.dart';
import 'package:offlineerp/features/passport_maker/presentation/passport_maker_screen.dart';
import 'package:offlineerp/features/passport_maker/services/passport_maker_service.dart';

Uint8List _samplePortraitPng() {
  final image = img.Image(width: 450, height: 580, numChannels: 4);
  img.fill(image, color: img.ColorRgba8(0, 0, 0, 0));
  img.fillRect(
    image,
    x1: 100,
    y1: 80,
    x2: 350,
    y2: 500,
    color: img.ColorRgba8(40, 110, 200, 255),
  );
  return Uint8List.fromList(img.encodePng(image));
}

Uint8List _samplePhotoJpg({int width = 700, int height = 900}) {
  final image = img.Image(width: width, height: height);
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      image.setPixelRgb(x, y, (x * 5) % 255, (y * 3) % 255, ((x + y) * 7) % 255);
    }
  }
  return Uint8List.fromList(img.encodeJpg(image, quality: 92));
}

void main() {
  test('NetworkGuard.hasInternet returns false when ConnectivityResult is none', () async {
    final online = await NetworkGuard.hasInternet(
      connectivityChecker: () async => [ConnectivityResult.none],
      reachabilityChecker: () async => true,
    );
    expect(online, isFalse);
  });

  test('NetworkGuard.hasInternet respects reachability check when connected', () async {
    final offlineNoDns = await NetworkGuard.hasInternet(
      connectivityChecker: () async => [ConnectivityResult.wifi],
      reachabilityChecker: () async => false,
    );
    final onlineWithDns = await NetworkGuard.hasInternet(
      connectivityChecker: () async => [ConnectivityResult.wifi],
      reachabilityChecker: () async => true,
    );
    expect(offlineNoDns, isFalse);
    expect(onlineWithDns, isTrue);
  });

  testWidgets('requireInternet shows Material 3 dialog and handles Retry + Settings', (
    tester,
  ) async {
    bool isOnline = false;
    bool openedSettings = false;
    bool? result;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await requireInternet(
                    context,
                    featureName: 'Cloud Sync',
                    checkInternet: () async => isOnline,
                    openInternetSettings: () async {
                      openedSettings = true;
                    },
                  );
                },
                child: const Text('Run'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Run'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Internet Required: Please turn on Mobile Data or Wi-Fi to use Cloud Sync',
      ),
      findsOneWidget,
    );
    expect(find.text('Open Internet Settings'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);

    await tester.tap(find.text('Open Internet Settings'));
    await tester.pump();
    expect(openedSettings, isTrue);

    // Retry while online -> resolves true cleanly and closes dialog.
    isOnline = true;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });

  test('BgRemoverService composites solid color and transparent PNG correctly', () async {
    final service = BgRemoverService();
    final transparentSample = _samplePortraitPng();

    final skyBluePng = await service.compositeBackground(
      foregroundPngBytes: transparentSample,
      backgroundColor: BgFillPreset.passportSkyBlue.color,
      format: BgExportFormat.png,
    );
    final decodedBlue = img.decodePng(skyBluePng)!;
    // Corner pixel should be solid Sky Blue (#CBE4F9 -> 203, 228, 249).
    final cornerPixel = decodedBlue.getPixel(5, 5);
    expect(cornerPixel.r.toInt(), 203);
    expect(cornerPixel.g.toInt(), 228);
    expect(cornerPixel.b.toInt(), 249);
    // Subject center pixel remains intact.
    final centerPixel = decodedBlue.getPixel(225, 290);
    expect(centerPixel.r.toInt(), 40);
    expect(centerPixel.g.toInt(), 110);

    final keptTransparent = await service.compositeBackground(
      foregroundPngBytes: transparentSample,
      backgroundColor: null,
      format: BgExportFormat.png,
    );
    expect(img.decodePng(keptTransparent)!.getPixel(5, 5).a.toInt(), 0);
  });

  test('PassportMakerService generates A4 PDF and 300 DPI JPG sheets + Exam Presets', () async {
    final service = PassportMakerService();
    final photo = _samplePhotoJpg();

    for (final count in PassportCopyCount.values) {
      final sheet = await service.generateSheet(
        photoBytes: photo,
        copyCount: count,
        drawCuttingGuides: true,
      );
      expect(String.fromCharCodes(sheet.pdfBytes.take(5)), '%PDF-');
      final decodedSheet = img.decodeJpg(sheet.jpgBytes);
      expect(decodedSheet, isNotNull);
      expect(decodedSheet!.width, 2480);
      expect(decodedSheet.height, 3508);
    }

    final examResult = await service.optimizeForPreset(
      sourceBytes: photo,
      preset: GovtExamPreset.sscUpscPhoto,
    );
    expect(examResult.outputWidth, GovtExamPreset.sscUpscPhoto.recommendedWidthPx);
    expect(examResult.outputHeight, GovtExamPreset.sscUpscPhoto.recommendedHeightPx);
    expect(
      examResult.outputSizeBytes,
      lessThanOrEqualTo(GovtExamPreset.sscUpscPhoto.maxKb * 1024),
    );
  });

  testWidgets('BgRemoverScreen and PassportMakerScreen render cleanly', (
    tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: BgRemoverScreen()),
      ),
    );
    expect(find.text('Offline BG Remover'), findsOneWidget);
    expect(find.text('Pick Photo'), findsOneWidget);

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: PassportMakerScreen()),
      ),
    );
    expect(find.text('Passport & Govt Exam'), findsOneWidget);
    expect(find.text('A4 Photo Sheet'), findsOneWidget);
    expect(find.text('Govt Exam Presets'), findsOneWidget);

    await tester.tap(find.text('Govt Exam Presets'));
    await tester.pumpAndSettle();
    expect(find.text('SSC / UPSC / IBPS Photo'), findsOneWidget);
    expect(find.text('20–50 KB'), findsOneWidget);
  });
}
