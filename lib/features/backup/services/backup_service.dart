import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' show getDatabasesPath;

import '../../../core/database/history_db.dart';

/// Inventory snapshot displayed before exporting an encrypted backup.
class BackupInventorySummary {
  const BackupInventorySummary({
    required this.localFilesCount,
    required this.historyCount,
    required this.reminderCount,
    required this.expenseCount,
  });

  final int localFilesCount;
  final int historyCount;
  final int reminderCount;
  final int expenseCount;
}

/// Result returned when creating a password-encrypted `.dfbak` archive.
class BackupExportResult {
  const BackupExportResult({
    required this.encryptedBytes,
    required this.suggestedFileName,
    required this.fileCount,
    required this.historyCount,
    required this.reminderCount,
    required this.expenseCount,
  });

  final Uint8List encryptedBytes;
  final String suggestedFileName;
  final int fileCount;
  final int historyCount;
  final int reminderCount;
  final int expenseCount;
}

/// Summary of restored SQLite rows and local files after decrypting a backup.
class BackupRestoreResult {
  const BackupRestoreResult({
    required this.restoredFilesCount,
    required this.historyCount,
    required this.reminderCount,
    required this.expenseCount,
  });

  final int restoredFilesCount;
  final int historyCount;
  final int reminderCount;
  final int expenseCount;
}

/// 100% Offline AES-256-GCM + PBKDF2 encrypted ZIP backup & restore for
/// DocForge Offline's SQLite database and saved documents.
class BackupService {
  BackupService({
    required HistoryDb historyDb,
    Future<Directory> Function()? docsDirProvider,
    Future<String> Function()? databasesDirProvider,
  }) : _historyDb = historyDb,
       _docsDirProvider = docsDirProvider ?? getApplicationDocumentsDirectory,
       _databasesDirProvider = databasesDirProvider ?? getDatabasesPath;

  static const List<int> _magicHeader = <int>[0x44, 0x46, 0x42, 0x4B, 0x31]; // "DFBK1"
  static const int _saltLength = 16;
  static const int _ivLength = 12;
  static const int _pbkdf2Iterations = 10000;

  final HistoryDb _historyDb;
  final Future<Directory> Function() _docsDirProvider;
  final Future<String> Function() _databasesDirProvider;

  /// Reads current database and local storage counts for UI display.
  Future<BackupInventorySummary> loadInventory() async {
    final snapshot = await _historyDb.exportAllTables();
    final docsDir = await _docsDirProvider();
    final localFiles = await _collectLocalFiles(docsDir);

    return BackupInventorySummary(
      localFilesCount: localFiles.length,
      historyCount: snapshot[HistoryDb.tableName]?.length ?? 0,
      reminderCount: snapshot[HistoryDb.remindersTable]?.length ?? 0,
      expenseCount: snapshot[HistoryDb.expensesTable]?.length ?? 0,
    );
  }

  /// Archives all SQLite tables, optional raw `.db` file, and every document in
  /// `DocForgeOutputs/` & `DocForgeSignatures/`, then encrypts with AES-256-GCM.
  Future<BackupExportResult> createEncryptedBackup({
    required String password,
  }) async {
    if (password.length < 4) {
      throw ArgumentError('Use a backup password of at least 4 characters.');
    }

    final docsDir = await _docsDirProvider();
    final snapshot = await _historyDb.exportAllTables();
    final files = await _collectLocalFiles(docsDir);

    final archiveEntries = <({String archivePath, Uint8List bytes})>[];

    for (final file in files) {
      final rel = p
          .relative(file.path, from: docsDir.path)
          .replaceAll('\\', '/');
      final fileBytes = await file.readAsBytes();
      archiveEntries.add((archivePath: rel, bytes: fileBytes));
    }

    // Also include raw SQLite DB file if reachable alongside portable JSON snapshot.
    try {
      final dbDirPath = await _databasesDirProvider();
      final dbFile = File(p.join(dbDirPath, 'docforge_offline.db'));
      if (await dbFile.exists()) {
        archiveEntries.add((
          archivePath: 'docforge_offline.db',
          bytes: await dbFile.readAsBytes(),
        ));
      }
    } catch (_) {
      // Test sandboxes may not use on-disk sqflite database directory.
    }

    final historyCount = snapshot[HistoryDb.tableName]?.length ?? 0;
    final reminderCount = snapshot[HistoryDb.remindersTable]?.length ?? 0;
    final expenseCount = snapshot[HistoryDb.expensesTable]?.length ?? 0;

    final manifestJson = jsonEncode(<String, Object?>{
      'format': 'docforge_backup_v1',
      'createdAt': DateTime.now().toIso8601String(),
      'fileCount': files.length,
      'historyCount': historyCount,
      'reminderCount': reminderCount,
      'expenseCount': expenseCount,
    });

    final snapshotJson = jsonEncode(snapshot);
    archiveEntries.add((
      archivePath: 'manifest.json',
      bytes: Uint8List.fromList(utf8.encode(manifestJson)),
    ));
    archiveEntries.add((
      archivePath: 'database_snapshot.json',
      bytes: Uint8List.fromList(utf8.encode(snapshotJson)),
    ));

    final encryptedBytes = await Isolate.run(
      () => _zipAndEncryptSync(archiveEntries, password),
    );

    final now = DateTime.now();
    final stamp =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';

    return BackupExportResult(
      encryptedBytes: encryptedBytes,
      suggestedFileName: 'PDF_Scanner_Backup_$stamp.dfbak',
      fileCount: files.length,
      historyCount: historyCount,
      reminderCount: reminderCount,
      expenseCount: expenseCount,
    );
  }

  /// Decrypts [encryptedBytes] with [password], extracts all saved files onto
  /// local storage, and restores SQLite tables with path remapping.
  Future<BackupRestoreResult> restoreEncryptedBackup({
    required Uint8List encryptedBytes,
    required String password,
  }) async {
    if (password.isEmpty) {
      throw ArgumentError('Enter the backup password to decrypt.');
    }
    if (encryptedBytes.length < _magicHeader.length + _saltLength + _ivLength + 16) {
      throw const FormatException('Invalid or truncated DocForge backup file.');
    }

    final extracted = await Isolate.run(
      () => _decryptAndUnzipSync(encryptedBytes, password),
    );

    final snapshotBytes = extracted['database_snapshot.json'];
    if (snapshotBytes == null) {
      throw const FormatException(
        'Backup archive is missing database_snapshot.json.',
      );
    }

    final decodedSnapshot =
        jsonDecode(utf8.decode(snapshotBytes)) as Map<String, dynamic>;

    final docsDir = await _docsDirProvider();
    final canonicalDocs = p.normalize(docsDir.path);
    var restoredFiles = 0;

    for (final entry in extracted.entries) {
      final relPath = entry.key;
      if (!relPath.startsWith('DocForgeOutputs/') &&
          !relPath.startsWith('DocForgeSignatures/')) {
        continue;
      }
      final segments = relPath.split('/').where((s) => s.isNotEmpty).toList();
      if (segments.contains('..')) continue;

      final targetPath = p.normalize(p.joinAll([canonicalDocs, ...segments]));
      if (!p.isWithin(canonicalDocs, targetPath)) continue;

      final outFile = File(targetPath);
      if (!await outFile.parent.exists()) {
        await outFile.parent.create(recursive: true);
      }
      await outFile.writeAsBytes(entry.value, flush: true);
      restoredFiles++;
    }

    await _historyDb.restoreAllTables(
      decodedSnapshot,
      remappedDocsDir: docsDir.path,
    );

    return BackupRestoreResult(
      restoredFilesCount: restoredFiles,
      historyCount:
          (decodedSnapshot[HistoryDb.tableName] as List<dynamic>? ?? const [])
              .length,
      reminderCount:
          (decodedSnapshot[HistoryDb.remindersTable] as List<dynamic>? ??
                  const [])
              .length,
      expenseCount:
          (decodedSnapshot[HistoryDb.expensesTable] as List<dynamic>? ??
                  const [])
              .length,
    );
  }

  Future<List<File>> _collectLocalFiles(Directory docsDir) async {
    final results = <File>[];
    for (final folderName in const ['DocForgeOutputs', 'DocForgeSignatures']) {
      final dir = Directory(p.join(docsDir.path, folderName));
      if (!await dir.exists()) continue;
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        final normalized = entity.path.replaceAll('\\', '/');
        if (normalized.contains('/Backups/')) continue;
        results.add(entity);
      }
    }
    return results;
  }

  static Uint8List _zipAndEncryptSync(
    List<({String archivePath, Uint8List bytes})> entries,
    String password,
  ) {
    final archive = Archive();
    for (final entry in entries) {
      archive.addFile(
        ArchiveFile(entry.archivePath, entry.bytes.length, entry.bytes),
      );
    }
    final zipBytes = Uint8List.fromList(ZipEncoder().encode(archive));

    final salt = enc.SecureRandom(_saltLength).bytes;
    final ivBytes = enc.SecureRandom(_ivLength).bytes;
    final iv = enc.IV(ivBytes);
    final key = enc.Key.fromUtf8(
      password,
    ).stretch(32, salt: salt, iterationCount: _pbkdf2Iterations);

    final encrypter = enc.Encrypter(
      enc.AES(key, mode: enc.AESMode.gcm, padding: null),
    );
    final encrypted = encrypter.encryptBytes(zipBytes, iv: iv);

    final out = BytesBuilder(copy: false)
      ..add(_magicHeader)
      ..add(salt)
      ..add(ivBytes)
      ..add(encrypted.bytes);
    return out.takeBytes();
  }

  static Map<String, Uint8List> _decryptAndUnzipSync(
    Uint8List encryptedBytes,
    String password,
  ) {
    for (var i = 0; i < _magicHeader.length; i++) {
      if (encryptedBytes[i] != _magicHeader[i]) {
        throw const FormatException(
          'Unrecognized backup header. Select a valid .dfbak file.',
        );
      }
    }

    var offset = _magicHeader.length;
    final salt = Uint8List.sublistView(
      encryptedBytes,
      offset,
      offset + _saltLength,
    );
    offset += _saltLength;

    final ivBytes = Uint8List.sublistView(
      encryptedBytes,
      offset,
      offset + _ivLength,
    );
    offset += _ivLength;

    final cipherBytes = Uint8List.sublistView(encryptedBytes, offset);

    final key = enc.Key.fromUtf8(
      password,
    ).stretch(32, salt: salt, iterationCount: _pbkdf2Iterations);
    final encrypter = enc.Encrypter(
      enc.AES(key, mode: enc.AESMode.gcm, padding: null),
    );

    final List<int> zipPlain;
    try {
      zipPlain = encrypter.decryptBytes(
        enc.Encrypted(cipherBytes),
        iv: enc.IV(ivBytes),
      );
    } catch (_) {
      throw const FormatException(
        'Incorrect password or corrupted encrypted backup.',
      );
    }

    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(zipPlain);
    } catch (_) {
      throw const FormatException(
        'Incorrect password or invalid backup archive.',
      );
    }

    final filesMap = <String, Uint8List>{};
    for (final file in archive) {
      if (!file.isFile) continue;
      filesMap[file.name] = Uint8List.fromList(file.content as List<int>);
    }
    return filesMap;
  }
}

final backupServiceProvider = Provider<BackupService>((ref) {
  final db = ref.watch(historyDbProvider);
  return BackupService(historyDb: db);
});
