import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/history_db.dart';
import '../../../core/services/file_save_service.dart';
import '../../photo_resizer/services/batch_photo_compressor_service.dart';
import '../../photo_resizer/services/photo_resizer_service.dart';

/// Phase 9 Batch Photo Compressor & Zipper wrapper enforcing up to 25 images
/// and delegating sequential compression + `archive` ZIP packaging cleanly.
class BatchZipService {
  BatchZipService({
    required BatchPhotoCompressorService coreService,
    required FileSaveService fileSaveService,
  }) : _coreService = coreService,
       _fileSaveService = fileSaveService;

  static const int maxImages = 25;

  final BatchPhotoCompressorService _coreService;
  final FileSaveService _fileSaveService;

  /// Enforces the 25-image cap when merging newly picked files into an existing queue.
  static ({List<File> merged, int droppedCount}) mergeWithCap(
    List<File> current,
    List<File> incoming, {
    int maxCount = maxImages,
  }) {
    final existingPaths = current.map((f) => f.path).toSet();
    final uniqueIncoming = incoming
        .where((f) => !existingPaths.contains(f.path))
        .toList();
    final remainingSlots = (maxCount - current.length).clamp(0, maxCount);
    final accepted = uniqueIncoming.take(remainingSlots).toList();
    final dropped = uniqueIncoming.length - accepted.length;
    return (merged: [...current, ...accepted], droppedCount: dropped);
  }

  /// Compresses up to 25 images sequentially below [targetBytes].
  Future<BatchCompressionResult> processBatch({
    required List<File> files,
    required PhotoOutputFormat format,
    required int targetBytes,
    required BatchExportMode exportMode,
    required String batchTitle,
    bool alsoSaveToGallery = false,
    void Function(int current, int total, String name)? onProgress,
  }) {
    if (files.length > maxImages) {
      throw ArgumentError('Select at most $maxImages images per batch.');
    }
    return _coreService.compressFilesAndSave(
      files: files,
      format: format,
      targetBytes: targetBytes,
      exportMode: exportMode,
      batchTitle: batchTitle,
      alsoSaveToGallery: alsoSaveToGallery,
      onProgress: onProgress,
    );
  }

  /// Pure-memory compression + ZIP builder for deterministic tests.
  Future<({List<({String fileName, PhotoResizeResult result})> items, Uint8List? zipBytes})>
  compressBuffers({
    required List<({String name, Uint8List bytes})> inputs,
    required PhotoOutputFormat format,
    required int targetBytes,
    required bool createZip,
    void Function(int current, int total, String name)? onProgress,
  }) {
    if (inputs.length > maxImages) {
      throw ArgumentError('Maximum $maxImages images allowed per batch.');
    }
    return _coreService.compressBuffers(
      inputs: inputs,
      format: format,
      targetBytes: targetBytes,
      createZip: createZip,
      onProgress: onProgress,
    );
  }

  /// Exports a single saved record to Downloads / Files via OS save picker.
  Future<FileActionResult> exportRecordToDownloads(HistoryRecord record) async {
    final file = File(record.filePath);
    if (!await file.exists()) {
      return const FileActionResult(
        success: false,
        message: 'Compressed file not found on device.',
      );
    }
    final bytes = await file.readAsBytes();
    return _fileSaveService.saveToDownloadsOrFiles(
      bytes: bytes,
      fileName: '${record.title}.${record.fileType}',
    );
  }
}

final batchZipServiceProvider = Provider<BatchZipService>((ref) {
  return BatchZipService(
    coreService: ref.watch(batchPhotoCompressorServiceProvider),
    fileSaveService: ref.watch(fileSaveServiceProvider),
  );
});
