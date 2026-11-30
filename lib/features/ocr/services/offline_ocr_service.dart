import 'dart:io';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Result returned by offline ML Kit text recognition.
class OcrExtractionResult {
  const OcrExtractionResult({
    required this.text,
    required this.blockCount,
    required this.lineCount,
  });

  final String text;
  final int blockCount;
  final int lineCount;
}

/// Performs 100% on-device OCR text recognition via `google_mlkit_text_recognition`.
class OfflineOcrService {
  OfflineOcrService({ImagePicker? imagePicker})
    : _imagePicker = imagePicker ?? ImagePicker();

  final ImagePicker _imagePicker;

  Future<File?> pickFromGallery() async {
    final picked = await _imagePicker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 95,
    );
    if (picked == null) return null;
    return _copyToSessionDir(picked.path);
  }

  Future<File?> captureFromCamera() async {
    final picked = await _imagePicker.pickImage(
      source: ImageSource.camera,
      imageQuality: 95,
    );
    if (picked == null) return null;
    return _copyToSessionDir(picked.path);
  }

  Future<File?> scanDocumentForOcr() async {
    final result = await CunningDocumentScanner.scanDocuments(
      noOfPages: 1,
      scannerSource: ScannerSource.cameraAndGallery,
      output: ScanOutput.images,
      androidScannerMode: AndroidScannerMode.full,
      iosScannerOptions: IosScannerOptions(
        imageFormat: IosImageFormat.jpg,
        jpgCompressionQuality: 0.92,
      ),
    );
    if (result == null || result.images.isEmpty) return null;
    return _copyToSessionDir(result.images.first);
  }

  /// Extracts text from [imageFile] completely offline on-device.
  Future<OcrExtractionResult> extractText(
    File imageFile, {
    TextRecognitionScript script = TextRecognitionScript.latin,
  }) async {
    if (!await imageFile.exists()) {
      throw ArgumentError('Image file does not exist.');
    }

    final recognizer = TextRecognizer(script: script);
    try {
      final inputImage = InputImage.fromFilePath(imageFile.path);
      final recognized = await recognizer.processImage(inputImage);
      var lineCount = 0;
      for (final block in recognized.blocks) {
        lineCount += block.lines.length;
      }
      return OcrExtractionResult(
        text: recognized.text,
        blockCount: recognized.blocks.length,
        lineCount: lineCount,
      );
    } finally {
      await recognizer.close();
    }
  }

  Future<File> _copyToSessionDir(String sourcePath) async {
    final tempDir = await getTemporaryDirectory();
    final sessionDir = Directory(p.join(tempDir.path, 'docforge_ocr_session'));
    if (!await sessionDir.exists()) {
      await sessionDir.create(recursive: true);
    }
    final src = File(sourcePath);
    final ext = p.extension(sourcePath).isNotEmpty
        ? p.extension(sourcePath)
        : '.jpg';
    final dest = File(
      p.join(sessionDir.path, 'ocr_${DateTime.now().microsecondsSinceEpoch}$ext'),
    );
    return src.copy(dest.path);
  }
}

final offlineOcrServiceProvider = Provider<OfflineOcrService>((ref) {
  return OfflineOcrService();
});
