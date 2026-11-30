import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gal/gal.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../database/history_db.dart';
import '../utils/formatters.dart';
import 'export_settings_provider.dart';

/// Result wrapper for local file open/share actions.
class FileActionResult {
  const FileActionResult({
    required this.success,
    this.message,
    this.isMissingFile = false,
  });

  final bool success;
  final String? message;
  final bool isMissingFile;
}

/// Saves generated outputs inside local app storage and logs them in SQLite.
class FileSaveService {
  FileSaveService({
    required HistoryDb historyDb,
    bool Function()? isAutoGalleryEnabled,
  }) : _historyDb = historyDb,
       _isAutoGalleryEnabled = isAutoGalleryEnabled;

  static const String _rootFolderName = 'DocForgeOutputs';
  final HistoryDb _historyDb;
  final bool Function()? _isAutoGalleryEnabled;

  static bool _isImageExt(String ext) {
    final normalized = ext.toLowerCase().replaceAll('.', '');
    return normalized == 'jpg' ||
        normalized == 'jpeg' ||
        normalized == 'png' ||
        normalized == 'webp';
  }

  /// Returns (and creates if needed) the dedicated offline output directory.
  Future<Directory> getOutputDirectory({String? subFolder}) async {
    final docsDir = await getApplicationDocumentsDirectory();
    final targetPath = subFolder == null || subFolder.trim().isEmpty
        ? p.join(docsDir.path, _rootFolderName)
        : p.join(
            docsDir.path,
            _rootFolderName,
            AppFormatters.sanitizeFileName(subFolder),
          );

    final dir = Directory(targetPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Writes [bytes] to local app storage and records the file in [HistoryDb].
  Future<HistoryRecord> saveBytes({
    required Uint8List bytes,
    required String title,
    required String extension,
    required String toolName,
    String? subFolder,
    bool allowGlobalGalleryAutoSave = true,
  }) async {
    final normalizedExt = _normalizeExtension(extension);
    final dir = await getOutputDirectory(subFolder: subFolder);
    final uniqueFile = await _resolveUniqueFile(dir, title, normalizedExt);

    await uniqueFile.writeAsBytes(bytes, flush: true);
    final record = HistoryRecord(
      title: title.trim().isEmpty
          ? p.basenameWithoutExtension(uniqueFile.path)
          : title.trim(),
      filePath: uniqueFile.path,
      fileType: normalizedExt,
      sizeBytes: bytes.length,
      toolName: toolName,
      createdAt: DateTime.now(),
    );
    final inserted = await _historyDb.insertRecord(record);

    if (allowGlobalGalleryAutoSave &&
        (_isAutoGalleryEnabled?.call() ?? false) &&
        _isImageExt(normalizedExt)) {
      await saveImageToGallery(
        bytes: bytes,
        name: p.basenameWithoutExtension(uniqueFile.path),
      );
    }

    return inserted;
  }

  /// Copies an existing local [sourceFile] into managed app storage and logs it.
  Future<HistoryRecord> saveFile({
    required File sourceFile,
    required String title,
    required String extension,
    required String toolName,
    String? subFolder,
    bool allowGlobalGalleryAutoSave = true,
  }) async {
    final normalizedExt = _normalizeExtension(extension);
    final dir = await getOutputDirectory(subFolder: subFolder);
    final uniqueFile = await _resolveUniqueFile(dir, title, normalizedExt);

    final copied = await sourceFile.copy(uniqueFile.path);
    final sizeBytes = await copied.length();

    final record = HistoryRecord(
      title: title.trim().isEmpty
          ? p.basenameWithoutExtension(copied.path)
          : title.trim(),
      filePath: copied.path,
      fileType: normalizedExt,
      sizeBytes: sizeBytes,
      toolName: toolName,
      createdAt: DateTime.now(),
    );
    final inserted = await _historyDb.insertRecord(record);

    if (allowGlobalGalleryAutoSave &&
        (_isAutoGalleryEnabled?.call() ?? false) &&
        _isImageExt(normalizedExt)) {
      await saveImageToGallery(
        bytes: await copied.readAsBytes(),
        name: p.basenameWithoutExtension(copied.path),
      );
    }

    return inserted;
  }

  /// Registers a file that is already stored in app storage into [HistoryDb].
  Future<HistoryRecord> registerExistingFile({
    required String filePath,
    required String title,
    required String fileType,
    required String toolName,
  }) async {
    final file = File(filePath);
    final sizeBytes = await file.exists() ? await file.length() : 0;
    final record = HistoryRecord(
      title: title.trim().isEmpty ? p.basenameWithoutExtension(filePath) : title.trim(),
      filePath: filePath,
      fileType: _normalizeExtension(fileType),
      sizeBytes: sizeBytes,
      toolName: toolName,
      createdAt: DateTime.now(),
    );
    return _historyDb.insertRecord(record);
  }

  /// Opens a stored file using the platform's native viewer.
  Future<FileActionResult> openFile(HistoryRecord record) async {
    final file = File(record.filePath);
    if (!await file.exists()) {
      return const FileActionResult(
        success: false,
        isMissingFile: true,
        message: 'File not found on device storage. It may have been deleted externally.',
      );
    }

    final result = await OpenFilex.open(record.filePath);
    if (result.type == ResultType.done) {
      return const FileActionResult(success: true);
    }
    return FileActionResult(
      success: false,
      message: result.message.isNotEmpty
          ? result.message
          : 'No installed app can open .${record.fileType} files.',
    );
  }

  /// Shares a stored file via the OS share sheet (100% local file URI).
  Future<FileActionResult> shareFile(HistoryRecord record) async {
    final file = File(record.filePath);
    if (!await file.exists()) {
      return const FileActionResult(
        success: false,
        isMissingFile: true,
        message: 'Cannot share because the file was deleted from storage.',
      );
    }

    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(record.filePath)],
        text: record.title,
      ),
    );
    return const FileActionResult(success: true);
  }

  /// Renames a saved file on disk (when present) and updates its SQLite entry.
  Future<HistoryRecord> renameRecord(
    HistoryRecord record,
    String newTitle,
  ) async {
    final trimmedTitle = newTitle.trim();
    if (trimmedTitle.isEmpty || record.id == null) {
      return record;
    }

    String updatedPath = record.filePath;
    final file = File(record.filePath);
    if (await file.exists()) {
      final parentDir = file.parent;
      final ext = _normalizeExtension(
        p.extension(record.filePath).isNotEmpty
            ? p.extension(record.filePath)
            : record.fileType,
      );
      final targetFile = await _resolveUniqueFile(parentDir, trimmedTitle, ext);
      if (targetFile.path != file.path) {
        final renamed = await file.rename(targetFile.path);
        updatedPath = renamed.path;
      }
    }

    await _historyDb.updateRecordTitle(
      record.id!,
      title: trimmedTitle,
      filePath: updatedPath,
    );

    return record.copyWith(title: trimmedTitle, filePath: updatedPath);
  }

  /// Deletes the local file (if present) and removes its SQLite history row.
  Future<void> deleteRecord(HistoryRecord record) async {
    final file = File(record.filePath);
    if (await file.exists()) {
      await file.delete();
    }
    if (record.id != null) {
      await _historyDb.deleteRecord(record.id!);
    }
  }

  /// Saves an image directly to the phone's system Photos / Gallery app.
  Future<FileActionResult> saveImageToGallery({
    required Uint8List bytes,
    required String name,
    String album = 'DocForge Offline',
  }) async {
    try {
      final safeName = AppFormatters.sanitizeFileName(name);
      await Gal.putImageBytes(bytes, album: album, name: safeName);
      return const FileActionResult(
        success: true,
        message: 'Saved directly to Photos Gallery.',
      );
    } on GalException catch (e) {
      return FileActionResult(
        success: false,
        message: e.type.message,
      );
    } catch (e) {
      return FileActionResult(
        success: false,
        message: 'Could not save to Photos Gallery: $e',
      );
    }
  }

  /// Saves a file to the user's Downloads / Files location using native OS picker.
  Future<FileActionResult> saveToDownloadsOrFiles({
    required Uint8List bytes,
    required String fileName,
  }) async {
    try {
      final savedPath = await FilePicker.saveFile(
        dialogTitle: 'Save to Downloads / Files',
        fileName: fileName,
        bytes: bytes,
      );
      if (savedPath == null) {
        return const FileActionResult(
          success: false,
          message: 'Save cancelled.',
        );
      }
      return const FileActionResult(
        success: true,
        message: 'Saved to device Downloads / Files.',
      );
    } catch (e) {
      return FileActionResult(
        success: false,
        message: 'Could not export file: $e',
      );
    }
  }

  String _normalizeExtension(String ext) {
    final cleaned = ext.trim().toLowerCase().replaceAll('.', '');
    return cleaned.isEmpty ? 'bin' : cleaned;
  }

  Future<File> _resolveUniqueFile(
    Directory dir,
    String title,
    String ext,
  ) async {
    final safeBase = AppFormatters.sanitizeFileName(title);
    var candidate = File(p.join(dir.path, '$safeBase.$ext'));
    var counter = 1;
    while (await candidate.exists()) {
      candidate = File(p.join(dir.path, '${safeBase}_$counter.$ext'));
      counter++;
    }
    return candidate;
  }
}

final fileSaveServiceProvider = Provider<FileSaveService>((ref) {
  final db = ref.watch(historyDbProvider);
  return FileSaveService(
    historyDb: db,
    isAutoGalleryEnabled: () =>
        ref.read(exportSettingsProvider).autoSaveImagesToGallery,
  );
});
