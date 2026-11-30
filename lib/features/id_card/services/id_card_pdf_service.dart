import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Print size presets for ID Card A4 layout.
enum IdCardPrintSize {
  standard('Standard (85.6 × 54 mm)', 85.6, 53.98),
  large('Large Print (120 × 76 mm)', 120.0, 75.7);

  const IdCardPrintSize(this.label, this.widthMm, this.heightMm);

  final String label;
  final double widthMm;
  final double heightMm;
}

/// Builds a single A4 portrait PDF containing Front & Back ID card images.
class IdCardPdfService {
  /// Generates A4 portrait PDF bytes with [frontFile] and [backFile] centered.
  Future<Uint8List> buildA4PortraitPdf({
    required File frontFile,
    required File backFile,
    required String title,
    IdCardPrintSize printSize = IdCardPrintSize.large,
    bool showSideLabels = true,
  }) async {
    final frontBytes = await frontFile.readAsBytes();
    final backBytes = await backFile.readAsBytes();

    return buildA4PortraitPdfFromBytes(
      frontBytes: frontBytes,
      backBytes: backBytes,
      title: title,
      printSize: printSize,
      showSideLabels: showSideLabels,
    );
  }

  /// Generates A4 portrait PDF bytes directly from image byte buffers.
  Future<Uint8List> buildA4PortraitPdfFromBytes({
    required Uint8List frontBytes,
    required Uint8List backBytes,
    required String title,
    IdCardPrintSize printSize = IdCardPrintSize.large,
    bool showSideLabels = true,
  }) async {
    final doc = pw.Document(
      title: title.trim().isNotEmpty ? title.trim() : 'ID Card',
      creator: 'DocForge Offline',
    );

    final frontImage = pw.MemoryImage(frontBytes);
    final backImage = pw.MemoryImage(backBytes);

    final cardWidth = printSize.widthMm * PdfPageFormat.mm;
    final cardHeight = printSize.heightMm * PdfPageFormat.mm;

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(24),
        build: (_) {
          return pw.Center(
            child: pw.Column(
              mainAxisSize: pw.MainAxisSize.min,
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                _buildCardFrame(
                  image: frontImage,
                  label: showSideLabels ? 'FRONT SIDE' : null,
                  width: cardWidth,
                  height: cardHeight,
                ),
                pw.SizedBox(height: 28),
                _buildCardFrame(
                  image: backImage,
                  label: showSideLabels ? 'BACK SIDE' : null,
                  width: cardWidth,
                  height: cardHeight,
                ),
              ],
            ),
          );
        },
      ),
    );

    return doc.save();
  }

  pw.Widget _buildCardFrame({
    required pw.ImageProvider image,
    required double width,
    required double height,
    String? label,
  }) {
    return pw.Column(
      mainAxisSize: pw.MainAxisSize.min,
      children: [
        if (label != null) ...[
          pw.Text(
            label,
            style: pw.TextStyle(
              fontSize: 9,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.grey600,
              letterSpacing: 1.2,
            ),
          ),
          pw.SizedBox(height: 6),
        ],
        pw.Container(
          width: width,
          height: height,
          padding: const pw.EdgeInsets.all(4),
          decoration: pw.BoxDecoration(
            color: PdfColors.white,
            border: pw.Border.all(color: PdfColors.grey500, width: 0.8),
            borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
          ),
          child: pw.Center(
            child: pw.Image(image, fit: pw.BoxFit.contain),
          ),
        ),
      ],
    );
  }
}

final idCardPdfServiceProvider = Provider<IdCardPdfService>((ref) {
  return IdCardPdfService();
});
