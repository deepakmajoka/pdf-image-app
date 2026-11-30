import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/database/history_db.dart';
import '../../../core/services/file_save_service.dart';
import '../../../core/utils/formatters.dart';
import '../../photo_resizer/services/photo_resizer_service.dart';

/// Export destination mode for Batch Photo Compressor.
enum BatchExportMode {
  zipArchive('ZIP Archive (.zip)'),
  individualFiles('App Folder (Files)');

  const BatchExportMode(this.label);
  final String label;
}

/// Summary for one compressed image inside a batch.
class BatchPhotoItemResult {
  const BatchPhotoItemResult({
    required this.fileName,
    required this.beforeBytes,
    required this.afterBytes,
    required this.reachedTarget,
    required this.width,
    required this.height,
  });

  final String fileName;
  final int beforeBytes;
  final int afterBytes;
  final bool reachedTarget;
  final int width;
  final int height;
}

/// Aggregate result for a completed batch compression run.
class BatchCompressionResult {
  const BatchCompressionResult({
    required this.items,
    required this.savedRecords,
    required this.totalBeforeBytes,
    required this.totalAfterBytes,
    this.zipBytes,
  });

  final List<BatchPhotoItemResult> items;
  final List<HistoryRecord> savedRecords;
  final int totalBeforeBytes;
  final int totalAfterBytes;
  final Uint8List? zipBytes;
}

/// Compresses multiple images sequentially below a single target KB/MB size.
class BatchPhotoCompressorService {
  BatchPhotoCompressorService({
    required PhotoResizerService resizerService,
    required FileSaveService fileSaveService,
  }) : _resizerService = resizerService,
       _fileSaveService = fileSaveService;

  final PhotoResizerService _resizerService;
  final FileSaveService _fileSaveService;

  /// Pure-memory batch compression returning compressed item buffers and optional ZIP bytes.
  Future<({List<({String fileName, PhotoResizeResult result})> items, Uint8List? zipBytes})>
  compressBuffers({
    required List<({String name, Uint8List bytes})> inputs,
    required PhotoOutputFormat format,
    required int targetBytes,
    required bool createZip,
    void Function(int current, int total, String name)? onProgress,
  }) async {
    if (inputs.isEmpty) {
      throw ArgumentError('Select at least one image to compress.');
    }

    final processed = <({String fileName, PhotoResizeResult result})>[];
    final archive = createZip ? Archive() : null;
    final usedNames = <String>{};

    for (var i = 0; i < inputs.length; i++) {
      final entry = inputs[i];
      onProgress?.call(i + 1, inputs.length, entry.name);

      final res = await _resizerService.compressToTarget(
        sourceBytes: entry.bytes,
        format: format,
        targetBytes: targetBytes,
      );

      final base = AppFormatters.sanitizeFileName(
        p.basenameWithoutExtension(entry.name),
      );
      var candidateName = '$base.${format.extension}';
      var suffix = 1;
      while (!usedNames.add(candidateName)) {
        candidateName = '${base}_$suffix.${format.extension}';
        suffix++;
      }

      processed.add((fileName: candidateName, result: res));
      if (archive != null) {
        archive.addFile(
          ArchiveFile(candidateName, res.outputBytes.length, res.outputBytes),
        );
      }
    }

    Uint8List? zipBytes;
    if (archive != null) {
      final encoded = ZipEncoder().encode(archive);
      zipBytes = Uint8List.fromList(encoded);
    }

    return (items: processed, zipBytes: zipBytes);
  }

  /// Processes [files] sequentially (one file at a time) and saves to app storage / ZIP.
  Future<BatchCompressionResult> compressFilesAndSave({
    required List<File> files,
    required PhotoOutputFormat format,
    required int targetBytes,
    required BatchExportMode exportMode,
    required String batchTitle,
    bool alsoSaveToGallery = false,
    void Function(int current, int total, String name)? onProgress,
  }) async {
    final existing = <File>[];
    for (final f in files) {
      if (await f.exists()) existing.add(f);
    }
    if (existing.isEmpty) {
      throw ArgumentError('No valid image files selected.');
    }

    final itemResults = <BatchPhotoItemResult>[];
    final savedRecords = <HistoryRecord>[];
    final archive = exportMode == BatchExportMode.zipArchive ? Archive() : null;
    final usedNames = <String>{};

    var totalBefore = 0;
    var totalAfter = 0;
    final folderName = AppFormatters.sanitizeFileName(batchTitle);

    for (var i = 0; i < existing.length; i++) {
      final file = existing[i];
      final rawName = p.basename(file.path);
      onProgress?.call(i + 1, existing.length, rawName);
      await Future<void>.delayed(Duration.zero);

      final sourceBytes = await file.readAsBytes();
      final res = await _resizerService.compressToTarget(
        sourceBytes: sourceBytes,
        format: format,
        targetBytes: targetBytes,
      );

      final base = AppFormatters.sanitizeFileName(
        p.basenameWithoutExtension(rawName),
      );
      var outFileName = '$base.${format.extension}';
      var counter = 1;
      while (!usedNames.add(outFileName)) {
        outFileName = '${base}_$counter.${format.extension}';
        counter++;
      }

      totalBefore += res.originalBytes;
      totalAfter += res.outputSizeBytes;

      itemResults.add(
        BatchPhotoItemResult(
          fileName: outFileName,
          beforeBytes: res.originalBytes,
          afterBytes: res.outputSizeBytes,
          reachedTarget: res.reachedTarget,
          width: res.outputWidth,
          height: res.outputHeight,
        ),
      );

      if (archive != null) {
        archive.addFile(
          ArchiveFile(outFileName, res.outputBytes.length, res.outputBytes),
        );
      } else {
        final record = await _fileSaveService.saveBytes(
          bytes: res.outputBytes,
          title: p.basenameWithoutExtension(outFileName),
          extension: format.extension,
          toolName: 'Batch Compressor',
          subFolder: 'BatchCompressed/$folderName',
          allowGlobalGalleryAutoSave: !alsoSaveToGallery,
        );
        savedRecords.add(record);
      }

      if (alsoSaveToGallery) {
        await _fileSaveService.saveImageToGallery(
          bytes: res.outputBytes,
          name: p.basenameWithoutExtension(outFileName),
        );
      }
    }

    Uint8List? zipBytes;
    if (archive != null) {
      final encoded = ZipEncoder().encode(archive);
      zipBytes = Uint8List.fromList(encoded);
      final zipRecord = await _fileSaveService.saveBytes(
        bytes: zipBytes,
        title: batchTitle,
        extension: 'zip',
        toolName: 'Batch Compressor',
        subFolder: 'BatchCompressed',
      );
      savedRecords.add(zipRecord);
    }

    return BatchCompressionResult(
      items: itemResults,
      savedRecords: savedRecords,
      totalBeforeBytes: totalBefore,
      totalAfterBytes: totalAfter,
      zipBytes: zipBytes,
    );
  }
}

final batchPhotoCompressorServiceProvider =
    Provider<BatchPhotoCompressorService>((ref) {
      return BatchPhotoCompressorService(
        resizerService: ref.watch(photoResizerServiceProvider),
        fileSaveService: ref.watch(fileSaveServiceProvider),
      );
    });
