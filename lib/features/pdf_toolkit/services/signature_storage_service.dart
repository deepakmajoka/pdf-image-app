import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/utils/formatters.dart';

/// Represents a locally saved reusable transparent PNG signature.
class SavedSignature {
  const SavedSignature({
    required this.file,
    required this.name,
    required this.createdAt,
  });

  final File file;
  final String name;
  final DateTime createdAt;
}

/// Manages local reusable transparent PNG signatures in app documents storage.
class SignatureStorageService {
  SignatureStorageService({Future<Directory> Function()? baseDirProvider})
    : _baseDirProvider = baseDirProvider ?? getApplicationDocumentsDirectory;

  static const String _folderName = 'DocForgeSignatures';
  final Future<Directory> Function() _baseDirProvider;

  Future<Directory> _ensureDir() async {
    final root = await _baseDirProvider();
    final dir = Directory(p.join(root.path, _folderName));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Lists all locally saved transparent PNG signatures sorted newest first.
  Future<List<SavedSignature>> listSignatures() async {
    final dir = await _ensureDir();
    final entries = await dir.list().toList();
    final files = entries.whereType<File>().where(
      (f) => p.extension(f.path).toLowerCase() == '.png',
    );

    final result = <SavedSignature>[];
    for (final file in files) {
      final stat = await file.stat();
      result.add(
        SavedSignature(
          file: file,
          name: p.basenameWithoutExtension(file.path),
          createdAt: stat.modified,
        ),
      );
    }
    result.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return result;
  }

  /// Persists transparent PNG [pngBytes] locally for future reuse.
  Future<SavedSignature> saveSignature(
    Uint8List pngBytes, {
    String? label,
  }) async {
    if (pngBytes.isEmpty) {
      throw ArgumentError('Signature image cannot be empty.');
    }
    final dir = await _ensureDir();
    final baseName = AppFormatters.sanitizeFileName(
      label?.trim().isNotEmpty == true
          ? label!.trim()
          : 'Signature_${DateTime.now().millisecondsSinceEpoch}',
    );
    var target = File(p.join(dir.path, '$baseName.png'));
    var counter = 1;
    while (await target.exists()) {
      target = File(p.join(dir.path, '${baseName}_$counter.png'));
      counter++;
    }

    await target.writeAsBytes(pngBytes, flush: true);
    return SavedSignature(
      file: target,
      name: p.basenameWithoutExtension(target.path),
      createdAt: DateTime.now(),
    );
  }

  /// Deletes a saved local signature PNG file.
  Future<void> deleteSignature(SavedSignature signature) async {
    if (await signature.file.exists()) {
      await signature.file.delete();
    }
  }
}

final signatureStorageServiceProvider = Provider<SignatureStorageService>((ref) {
  return SignatureStorageService();
});
