import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:offlineerp/core/utils/pdf_error_helper.dart';
import 'package:offlineerp/core/widgets/empty_state_view.dart';
import 'package:offlineerp/core/widgets/progress_overlay.dart';
import 'package:offlineerp/features/converters/services/image_to_pdf_service.dart';

Uint8List _makePng({int w = 120, int h = 90}) {
  final image = img.Image(width: w, height: h);
  img.fill(image, color: img.ColorRgb8(79, 70, 229));
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  test('PdfErrorHelper validates PDF header and translates locked/corrupt errors', () async {
    final tempDir = await Directory.systemTemp.createTemp('docforge_pdf_val_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final emptyFile = File('${tempDir.path}/empty.pdf')..writeAsBytesSync(<int>[]);
    await expectLater(
      PdfErrorHelper.validatePdfFile(emptyFile.path),
      throwsA(isA<PdfValidationException>()),
    );

    final corruptFile = File('${tempDir.path}/corrupt.pdf')
      ..writeAsStringSync('NOT_A_PDF_HEADER');
    await expectLater(
      PdfErrorHelper.validatePdfFile(corruptFile.path),
      throwsA(isA<PdfValidationException>()),
    );

    final validFile = File('${tempDir.path}/valid.pdf')
      ..writeAsStringSync('%PDF-1.4\n%%EOF');
    await PdfErrorHelper.validatePdfFile(validFile.path);

    expect(
      PdfErrorHelper.friendlyMessage(
        PlatformException(code: 'SECURITY_ERROR', message: 'Password required'),
      ),
      contains('password-protected'),
    );
    expect(
      PdfErrorHelper.friendlyMessage(Exception('Invalid EOF corrupt stream')),
      contains('corrupted'),
    );
  });

  test('ImageToPdfService reports sequential progress across 20 images', () async {
    final service = ImageToPdfService();
    final sample = _makePng();
    final buffers = List<Uint8List>.filled(20, sample);
    final progressTicks = <int>[];

    final pdfBytes = await service.buildPdfFromBytes(
      imageBuffers: buffers,
      pageSize: PdfPageSizeOption.a4,
      margin: PdfMarginOption.small,
      orientation: PdfOrientationOption.portrait,
      onProgress: (current, total) {
        expect(total, 20);
        progressTicks.add(current);
      },
    );

    expect(progressTicks.length, 20);
    expect(progressTicks.first, 1);
    expect(progressTicks.last, 20);
    expect(ascii.decode(pdfBytes.sublist(0, 5)), '%PDF-');
  });

  testWidgets('EmptyStateView and ProgressOverlay render cleanly', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              EmptyStateView(
                icon: Icons.search_off_rounded,
                title: 'No matching files',
                subtitle: 'Clear filters to view all documents.',
                actionLabel: 'Clear Search & Filters',
                onAction: () {},
              ),
              const ProgressOverlay(
                message: 'Processing page 3 of 15...',
                current: 3,
                total: 15,
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.text('No matching files'), findsOneWidget);
    expect(find.text('Clear Search & Filters'), findsOneWidget);
    expect(find.text('Processing page 3 of 15...'), findsOneWidget);
    expect(find.text('20%'), findsOneWidget);
  });
}
