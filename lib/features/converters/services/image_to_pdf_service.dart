import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Supported PDF page size presets for Images -> PDF conversion.
enum PdfPageSizeOption {
  a4('A4'),
  letter('Letter'),
  fitToImage('Fit to Image');

  const PdfPageSizeOption(this.label);
  final String label;
}

/// Supported page margin presets (in PDF points).
enum PdfMarginOption {
  none('None', 0),
  small('Small', 14),
  normal('Normal', 28);

  const PdfMarginOption(this.label, this.points);
  final String label;
  final double points;
}

/// Supported page orientations.
enum PdfOrientationOption {
  portrait('Portrait'),
  landscape('Landscape');

  const PdfOrientationOption(this.label);
  final String label;
}

/// Offline service to pick images and assemble them into a configurable PDF safely.
class ImageToPdfService {
  ImageToPdfService({ImagePicker? imagePicker})
    : _imagePicker = imagePicker ?? ImagePicker();

  static const int _maxEmbeddedDimension = 2480;
  final ImagePicker _imagePicker;

  Future<List<File>> pickImages() async {
    final picked = await _imagePicker.pickMultiImage(imageQuality: 95);
    if (picked.isEmpty) return const <File>[];
    return picked.map((x) => File(x.path)).toList();
  }

  /// Generates a PDF sequentially from local [imageFiles] to prevent OOM on large batches.
  Future<Uint8List> buildPdf({
    required List<File> imageFiles,
    required PdfPageSizeOption pageSize,
    required PdfMarginOption margin,
    required PdfOrientationOption orientation,
    void Function(int current, int total)? onProgress,
    String? title,
  }) async {
    final existing = <File>[];
    for (final file in imageFiles) {
      if (await file.exists()) {
        existing.add(file);
      }
    }
    if (existing.isEmpty) {
      throw ArgumentError('Please add at least one valid image.');
    }

    final doc = pw.Document(
      title: title?.trim().isNotEmpty == true ? title!.trim() : 'Images PDF',
      creator: 'DocForge Offline',
    );
    final marginPts = margin.points;

    for (var i = 0; i < existing.length; i++) {
      onProgress?.call(i + 1, existing.length);
      final rawBytes = await existing[i].readAsBytes();
      final prepared = await _prepareImageForPdf(rawBytes);

      _appendImagePage(
        doc: doc,
        bytes: prepared.bytes,
        width: prepared.width,
        height: prepared.height,
        pageSize: pageSize,
        marginPts: marginPts,
        orientation: orientation,
      );
    }

    return doc.save();
  }

  /// Generates a PDF directly from encoded image byte buffers sequentially.
  Future<Uint8List> buildPdfFromBytes({
    required List<Uint8List> imageBuffers,
    required PdfPageSizeOption pageSize,
    required PdfMarginOption margin,
    required PdfOrientationOption orientation,
    void Function(int current, int total)? onProgress,
    String? title,
  }) async {
    if (imageBuffers.isEmpty) {
      throw ArgumentError('Please add at least one image.');
    }

    final doc = pw.Document(
      title: title?.trim().isNotEmpty == true ? title!.trim() : 'Images PDF',
      creator: 'DocForge Offline',
    );
    final marginPts = margin.points;

    for (var i = 0; i < imageBuffers.length; i++) {
      onProgress?.call(i + 1, imageBuffers.length);
      final prepared = await _prepareImageForPdf(imageBuffers[i]);
      _appendImagePage(
        doc: doc,
        bytes: prepared.bytes,
        width: prepared.width,
        height: prepared.height,
        pageSize: pageSize,
        marginPts: marginPts,
        orientation: orientation,
      );
    }

    return doc.save();
  }

  Future<({Uint8List bytes, int width, int height})> _prepareImageForPdf(
    Uint8List sourceBytes,
  ) {
    return Isolate.run(() {
      final decoded = img.decodeImage(sourceBytes);
      if (decoded == null) {
        return (bytes: sourceBytes, width: 595, height: 842);
      }

      final maxSide = math.max(decoded.width, decoded.height);
      if (maxSide <= _maxEmbeddedDimension) {
        return (bytes: sourceBytes, width: decoded.width, height: decoded.height);
      }

      final scale = _maxEmbeddedDimension / maxSide;
      final newW = math.max(1, (decoded.width * scale).round());
      final newH = math.max(1, (decoded.height * scale).round());
      final resized = img.copyResize(
        decoded,
        width: newW,
        height: newH,
        interpolation: img.Interpolation.average,
      );
      final encoded = Uint8List.fromList(img.encodeJpg(resized, quality: 88));
      return (bytes: encoded, width: newW, height: newH);
    });
  }

  void _appendImagePage({
    required pw.Document doc,
    required Uint8List bytes,
    required int width,
    required int height,
    required PdfPageSizeOption pageSize,
    required double marginPts,
    required PdfOrientationOption orientation,
  }) {
    final PdfPageFormat format;
    if (pageSize == PdfPageSizeOption.fitToImage) {
      final contentWidth = width.toDouble().clamp(72.0, 2400.0);
      final contentHeight = height.toDouble().clamp(72.0, 2400.0);
      final rawFormat = PdfPageFormat(
        contentWidth + marginPts * 2,
        contentHeight + marginPts * 2,
      );
      format = orientation == PdfOrientationOption.landscape &&
              rawFormat.height > rawFormat.width
          ? rawFormat.landscape
          : rawFormat;
    } else {
      final base = pageSize == PdfPageSizeOption.a4
          ? PdfPageFormat.a4
          : PdfPageFormat.letter;
      format = orientation == PdfOrientationOption.landscape
          ? base.landscape
          : base;
    }

    final pdfImage = pw.MemoryImage(bytes);
    doc.addPage(
      pw.Page(
        pageFormat: format,
        margin: pw.EdgeInsets.all(marginPts),
        build: (_) => pw.Center(
          child: pw.Image(pdfImage, fit: pw.BoxFit.contain),
        ),
      ),
    );
  }
}

final imageToPdfServiceProvider = Provider<ImageToPdfService>((ref) {
  return ImageToPdfService();
});
