import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:image_cropper/image_cropper.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Handles 100% offline document scanning, gallery import, cropping, and export.
class DocumentScannerService {
  DocumentScannerService({ImagePicker? imagePicker, ImageCropper? imageCropper})
    : _imagePicker = imagePicker ?? ImagePicker(),
      _imageCropper = imageCropper ?? ImageCropper();

  final ImagePicker _imagePicker;
  final ImageCropper _imageCropper;

  /// Launches the native offline document scanner on Android (ML Kit) or iOS (VisionKit).
  ///
  /// Copies resulting files into an app-controlled temporary session folder so
  /// plugin cache cleanups never invalidate active preview pages.
  Future<List<File>> scanWithNativeScanner({
    ScannerSource source = ScannerSource.cameraAndGallery,
    int maxPages = 50,
  }) async {
    final result = await CunningDocumentScanner.scanDocuments(
      noOfPages: maxPages,
      scannerSource: source,
      output: ScanOutput.images,
      androidScannerMode: AndroidScannerMode.full,
      iosScannerOptions: IosScannerOptions(
        imageFormat: IosImageFormat.jpg,
        jpgCompressionQuality: 0.92,
      ),
    );

    if (result == null || result.images.isEmpty) {
      return const <File>[];
    }

    return _copyPathsToSessionDir(result.images);
  }

  /// Picks one or more images from the local gallery and copies them to session storage.
  Future<List<File>> pickFromGallery({bool allowMultiple = true}) async {
    if (allowMultiple) {
      final picked = await _imagePicker.pickMultiImage(imageQuality: 95);
      if (picked.isEmpty) return const <File>[];
      return _copyPathsToSessionDir(picked.map((x) => x.path).toList());
    }
    final single = await _imagePicker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 95,
    );
    if (single == null) return const <File>[];
    return _copyPathsToSessionDir(<String>[single.path]);
  }

  /// Opens native crop UI for a scanned or picked page.
  Future<File?> cropPage(
    File sourceFile, {
    required Color primaryColor,
    String title = 'Crop Page',
    CropAspectRatio? aspectRatio,
  }) async {
    final cropped = await _imageCropper.cropImage(
      sourcePath: sourceFile.path,
      aspectRatio: aspectRatio,
      compressFormat: ImageCompressFormat.jpg,
      compressQuality: 92,
      uiSettings: [
        AndroidUiSettings(
          toolbarTitle: title,
          toolbarColor: primaryColor,
          toolbarWidgetColor: Colors.white,
          activeControlsWidgetColor: primaryColor,
          initAspectRatio: CropAspectRatioPreset.original,
          lockAspectRatio: aspectRatio != null,
        ),
        IOSUiSettings(
          title: title,
          aspectRatioLockEnabled: aspectRatio != null,
          resetAspectRatioEnabled: aspectRatio == null,
        ),
      ],
    );

    if (cropped == null) return null;
    final copied = await _copyPathsToSessionDir(<String>[cropped.path]);
    return copied.isEmpty ? null : copied.first;
  }

  /// Combines ordered page image files into a single offline PDF document sequentially.
  Future<Uint8List> buildMergedPdf(
    List<File> pageFiles, {
    String? documentTitle,
    void Function(int current, int total)? onProgress,
  }) async {
    final existing = <File>[];
    for (final f in pageFiles) {
      if (await f.exists()) existing.add(f);
    }
    if (existing.isEmpty) {
      throw ArgumentError('At least one scanned page is required.');
    }

    final doc = pw.Document(
      title: documentTitle?.trim().isNotEmpty == true
          ? documentTitle!.trim()
          : 'Scanned Document',
      creator: 'DocForge Offline',
    );

    for (var i = 0; i < existing.length; i++) {
      onProgress?.call(i + 1, existing.length);
      final rawBytes = await existing[i].readAsBytes();
      final prepared = await Isolate.run(() {
        final decoded = img.decodeImage(rawBytes);
        if (decoded == null) {
          return (bytes: rawBytes, isLandscape: false);
        }
        final isLandscape = decoded.width > decoded.height * 1.05;
        final maxSide = math.max(decoded.width, decoded.height);
        if (maxSide <= 2480) {
          return (bytes: rawBytes, isLandscape: isLandscape);
        }
        final scale = 2480 / maxSide;
        final resized = img.copyResize(
          decoded,
          width: math.max(1, (decoded.width * scale).round()),
          height: math.max(1, (decoded.height * scale).round()),
          interpolation: img.Interpolation.average,
        );
        return (
          bytes: Uint8List.fromList(img.encodeJpg(resized, quality: 88)),
          isLandscape: isLandscape,
        );
      });

      final format = prepared.isLandscape
          ? PdfPageFormat.a4.landscape
          : PdfPageFormat.a4;
      final pdfImage = pw.MemoryImage(prepared.bytes);

      doc.addPage(
        pw.Page(
          pageFormat: format,
          margin: const pw.EdgeInsets.all(16),
          build: (_) => pw.Center(
            child: pw.Image(pdfImage, fit: pw.BoxFit.contain),
          ),
        ),
      );
    }

    return doc.save();
  }

  /// Encodes an arbitrary local image file into clean JPEG bytes for JPG export.
  Future<Uint8List> encodeAsJpg(File sourceFile, {int quality = 92}) async {
    final rawBytes = await sourceFile.readAsBytes();
    final ext = p.extension(sourceFile.path).toLowerCase();
    if (ext == '.jpg' || ext == '.jpeg') {
      return rawBytes;
    }
    final decoded = img.decodeImage(rawBytes);
    if (decoded == null) {
      return rawBytes;
    }
    return Uint8List.fromList(img.encodeJpg(decoded, quality: quality));
  }

  Future<List<File>> _copyPathsToSessionDir(List<String> paths) async {
    final tempRoot = await getTemporaryDirectory();
    final sessionDir = Directory(
      p.join(tempRoot.path, 'docforge_scan_session'),
    );
    if (!await sessionDir.exists()) {
      await sessionDir.create(recursive: true);
    }

    final result = <File>[];
    final stamp = DateTime.now().microsecondsSinceEpoch;
    for (var i = 0; i < paths.length; i++) {
      final src = File(paths[i]);
      if (!await src.exists()) continue;
      final ext = p.extension(src.path).isNotEmpty
          ? p.extension(src.path)
          : '.jpg';
      final dest = File(p.join(sessionDir.path, 'scan_${stamp}_$i$ext'));
      result.add(await src.copy(dest.path));
    }
    return result;
  }
}

final documentScannerServiceProvider = Provider<DocumentScannerService>((ref) {
  return DocumentScannerService();
});
