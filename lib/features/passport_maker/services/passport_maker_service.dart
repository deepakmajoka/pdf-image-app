import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:image_cropper/image_cropper.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../photo_resizer/services/photo_resizer_service.dart';
import '../domain/govt_exam_preset.dart';

/// Generated A4 printable passport photo sheet (PDF + 300 DPI JPG).
class PassportSheetOutput {
  const PassportSheetOutput({
    required this.pdfBytes,
    required this.jpgBytes,
    required this.copyCount,
    required this.drawCuttingGuides,
  });

  final Uint8List pdfBytes;
  final Uint8List jpgBytes;
  final PassportCopyCount copyCount;
  final bool drawCuttingGuides;
}

/// Service handling Govt Exam photo/signature optimization and A4 passport sheets.
class PassportMakerService {
  PassportMakerService({
    PhotoResizerService? resizerService,
    ImageCropper? imageCropper,
  }) : _resizerService = resizerService ?? PhotoResizerService(),
       _imageCropper = imageCropper ?? ImageCropper();

  final PhotoResizerService _resizerService;
  final ImageCropper _imageCropper;

  /// Standard Indian passport photo size on paper (3.5 × 4.5 cm).
  static const double passportWidthCm = 3.5;
  static const double passportHeightCm = 4.5;
  static const double tileGapCm = 0.45;

  /// Crops a photo using arbitrary ratio from a [GovtExamPreset] or passport ratio.
  Future<File?> cropForRatio(
    File sourceFile, {
    required double ratioX,
    required double ratioY,
    required String title,
    required Color primaryColor,
  }) async {
    final cropped = await _imageCropper.cropImage(
      sourcePath: sourceFile.path,
      aspectRatio: CropAspectRatio(ratioX: ratioX, ratioY: ratioY),
      compressFormat: ImageCompressFormat.png,
      compressQuality: 100,
      uiSettings: [
        AndroidUiSettings(
          toolbarTitle: title,
          toolbarColor: primaryColor,
          toolbarWidgetColor: Colors.white,
          activeControlsWidgetColor: primaryColor,
          lockAspectRatio: true,
        ),
        IOSUiSettings(
          title: title,
          aspectRatioLockEnabled: true,
          resetAspectRatioEnabled: false,
        ),
      ],
    );
    if (cropped == null) return null;
    return File(cropped.path);
  }

  /// Optimizes an image strictly to the chosen [preset] dimensions and KB bounds.
  Future<PhotoResizeResult> optimizeForPreset({
    required Uint8List sourceBytes,
    required GovtExamPreset preset,
    int? targetKbOverride,
  }) async {
    final targetKb = (targetKbOverride ?? preset.defaultTargetKb).clamp(
      preset.minKb,
      preset.maxKb,
    );
    return _resizerService.compressToTarget(
      sourceBytes: sourceBytes,
      format: PhotoOutputFormat.jpg,
      targetWidth: preset.recommendedWidthPx,
      targetHeight: preset.recommendedHeightPx,
      targetBytes: targetKb * 1024,
    );
  }

  /// Generates an A4 Portrait printable PDF with [copyCount] copies of [photoBytes].
  Future<Uint8List> buildA4PassportPdf({
    required Uint8List photoBytes,
    required PassportCopyCount copyCount,
    bool drawCuttingGuides = true,
    bool centerOnSheet = true,
  }) async {
    if (photoBytes.isEmpty) {
      throw ArgumentError('Passport photo bytes cannot be empty.');
    }

    // Center-crop / normalize input image aspect ratio (3.5:4.5) in Isolate so tiles
    // never look stretched when printed at physical 3.5 × 4.5 cm scale.
    final normalizedJpg = await Isolate.run(() {
      final decoded = img.decodeImage(photoBytes);
      if (decoded == null) {
        throw const FormatException('Unable to decode selected image.');
      }
      final oriented = img.bakeOrientation(decoded);
      final cropped = _cropToAspect(oriented, passportWidthCm / passportHeightCm);
      final resized = cropped.width > 900
          ? img.copyResize(
              cropped,
              width: 826, // 2x 300 DPI print buffer for crisp PDF output
              height: 1062,
              interpolation: img.Interpolation.cubic,
            )
          : cropped;
      return Uint8List.fromList(img.encodeJpg(resized, quality: 94));
    });

    final pdfImage = pw.MemoryImage(normalizedJpg);
    final doc = pw.Document(
      title: 'Passport Photo Sheet (${copyCount.count} copies)',
      creator: 'DocForge Offline',
    );

    final tileW = passportWidthCm * PdfPageFormat.cm;
    final tileH = passportHeightCm * PdfPageFormat.cm;
    final gap = tileGapCm * PdfPageFormat.cm;

    final cols = copyCount.columns;
    final rows = copyCount.rows;

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(1.2 * PdfPageFormat.cm),
        build: (pw.Context context) {
          final grid = pw.Column(
            mainAxisSize: pw.MainAxisSize.min,
            children: List.generate(rows, (r) {
              return pw.Padding(
                padding: pw.EdgeInsets.only(bottom: r == rows - 1 ? 0 : gap),
                child: pw.Row(
                  mainAxisSize: pw.MainAxisSize.min,
                  children: List.generate(cols, (c) {
                    return pw.Padding(
                      padding: pw.EdgeInsets.only(right: c == cols - 1 ? 0 : gap),
                      child: pw.Container(
                        width: tileW,
                        height: tileH,
                        decoration: drawCuttingGuides
                            ? pw.BoxDecoration(
                                border: pw.Border.all(
                                  color: PdfColors.grey700,
                                  width: 0.75,
                                ),
                              )
                            : null,
                        child: pw.Image(pdfImage, fit: pw.BoxFit.cover),
                      ),
                    );
                  }),
                ),
              );
            }),
          );

          return centerOnSheet
              ? pw.Center(child: grid)
              : pw.Align(alignment: pw.Alignment.topCenter, child: grid);
        },
      ),
    );

    return Uint8List.fromList(await doc.save());
  }

  /// Generates a 300 DPI A4 Portrait printable JPG (`2480 × 3508 px`).
  Future<Uint8List> buildA4PassportJpg({
    required Uint8List photoBytes,
    required PassportCopyCount copyCount,
    bool drawCuttingGuides = true,
  }) async {
    if (photoBytes.isEmpty) {
      throw ArgumentError('Passport photo bytes cannot be empty.');
    }

    final cols = copyCount.columns;
    final rows = copyCount.rows;

    return Isolate.run(() {
      final decoded = img.decodeImage(photoBytes);
      if (decoded == null) {
        throw const FormatException('Unable to decode selected image.');
      }

      // 300 DPI A4 Portrait canvas: 21.0 × 29.7 cm -> 2480 × 3508 px
      const sheetW = 2480;
      const sheetH = 3508;
      // 3.5 × 4.5 cm at 300 DPI -> 413 × 531 px
      const tileW = 413;
      const tileH = 531;
      const gapPx = 53; // ~0.45 cm

      final oriented = img.bakeOrientation(decoded);
      final cropped = _cropToAspect(oriented, passportWidthCm / passportHeightCm);
      final tile = img.copyResize(
        cropped,
        width: tileW,
        height: tileH,
        interpolation: img.Interpolation.cubic,
      );

      final sheet = img.Image(width: sheetW, height: sheetH, numChannels: 3);
      img.fill(sheet, color: img.ColorRgb8(255, 255, 255));

      final gridW = cols * tileW + (cols - 1) * gapPx;
      final gridH = rows * tileH + (rows - 1) * gapPx;
      final startX = ((sheetW - gridW) / 2).round();
      final startY = ((sheetH - gridH) / 2).round();

      final borderColor = img.ColorRgb8(110, 110, 110);

      for (int r = 0; r < rows; r++) {
        for (int c = 0; c < cols; c++) {
          final x = startX + c * (tileW + gapPx);
          final y = startY + r * (tileH + gapPx);
          img.compositeImage(sheet, tile, dstX: x, dstY: y);
          if (drawCuttingGuides) {
            img.drawRect(
              sheet,
              x1: x - 1,
              y1: y - 1,
              x2: x + tileW,
              y2: y + tileH,
              color: borderColor,
              thickness: 2,
            );
          }
        }
      }

      return Uint8List.fromList(img.encodeJpg(sheet, quality: 93));
    });
  }

  /// Generates both PDF and 300 DPI JPG sheets in one call.
  Future<PassportSheetOutput> generateSheet({
    required Uint8List photoBytes,
    required PassportCopyCount copyCount,
    bool drawCuttingGuides = true,
  }) async {
    final pdfBytes = await buildA4PassportPdf(
      photoBytes: photoBytes,
      copyCount: copyCount,
      drawCuttingGuides: drawCuttingGuides,
    );
    final jpgBytes = await buildA4PassportJpg(
      photoBytes: photoBytes,
      copyCount: copyCount,
      drawCuttingGuides: drawCuttingGuides,
    );
    return PassportSheetOutput(
      pdfBytes: pdfBytes,
      jpgBytes: jpgBytes,
      copyCount: copyCount,
      drawCuttingGuides: drawCuttingGuides,
    );
  }

  static img.Image _cropToAspect(img.Image source, double targetAspect) {
    final srcAspect = source.width / source.height;
    if ((srcAspect - targetAspect).abs() < 0.01) {
      return source;
    }
    if (srcAspect > targetAspect) {
      final newW = (source.height * targetAspect).round().clamp(1, source.width);
      final xOffset = ((source.width - newW) / 2).round();
      return img.copyCrop(
        source,
        x: xOffset,
        y: 0,
        width: newW,
        height: source.height,
      );
    } else {
      final newH = (source.width / targetAspect).round().clamp(1, source.height);
      final yOffset = ((source.height - newH) / 2).round();
      return img.copyCrop(
        source,
        x: 0,
        y: yOffset,
        width: source.width,
        height: newH,
      );
    }
  }
}

final passportMakerServiceProvider = Provider<PassportMakerService>((ref) {
  return PassportMakerService(
    resizerService: ref.watch(photoResizerServiceProvider),
  );
});
