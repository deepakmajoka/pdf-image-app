import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

/// Encryption strength presets supported by [PdfSecurityService].
enum PdfEncryptionStrength {
  aes256('AES-256 (Recommended)', sf.PdfEncryptionAlgorithm.aesx256Bit),
  aes128('AES-128 (Legacy Compatible)', sf.PdfEncryptionAlgorithm.aesx128Bit);

  const PdfEncryptionStrength(this.label, this.algorithm);

  final String label;
  final sf.PdfEncryptionAlgorithm algorithm;
}

/// Exception thrown when a PDF password operation fails due to wrong password or invalid PDF.
class PdfSecurityException implements Exception {
  const PdfSecurityException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 100% offline PDF Encryption (Lock) & Decryption (Unlock) using `syncfusion_flutter_pdf`.
class PdfSecurityService {
  /// Returns `true` if [pdfBytes] requires a password to open.
  Future<bool> isPdfLocked(Uint8List pdfBytes) async {
    if (pdfBytes.isEmpty) {
      throw const PdfSecurityException('Selected PDF file is empty.');
    }
    return Isolate.run(() {
      try {
        final doc = sf.PdfDocument(inputBytes: pdfBytes);
        doc.dispose();
        return false;
      } catch (e) {
        final lower = e.toString().toLowerCase();
        if (lower.contains('password') ||
            lower.contains('encrypt') ||
            lower.contains('security')) {
          return true;
        }
        throw const PdfSecurityException(
          'Unable to open this PDF. It may be corrupted or unsupported.',
        );
      }
    });
  }

  /// Encrypts [pdfBytes] offline with [openPassword] (and optional [ownerPassword]).
  Future<Uint8List> protectPdf({
    required Uint8List pdfBytes,
    required String openPassword,
    String? ownerPassword,
    PdfEncryptionStrength strength = PdfEncryptionStrength.aes256,
  }) async {
    if (pdfBytes.isEmpty) {
      throw const PdfSecurityException('Selected PDF file is empty.');
    }
    final trimmedPwd = openPassword.trim();
    if (trimmedPwd.isEmpty) {
      throw const PdfSecurityException('Enter a non-empty password to lock the PDF.');
    }

    final effectiveOwner = (ownerPassword?.trim().isNotEmpty ?? false)
        ? ownerPassword!.trim()
        : trimmedPwd;
    final algo = strength.algorithm;

    return Isolate.run(() async {
      late final sf.PdfDocument doc;
      try {
        doc = sf.PdfDocument(inputBytes: pdfBytes);
      } catch (e) {
        final lower = e.toString().toLowerCase();
        if (lower.contains('password') || lower.contains('encrypt')) {
          throw const PdfSecurityException(
            'This PDF is already password-protected. Unlock it first before setting a new password.',
          );
        }
        throw const PdfSecurityException(
          'Could not read the selected PDF file.',
        );
      }

      try {
        doc.security.algorithm = algo;
        doc.security.userPassword = trimmedPwd;
        doc.security.ownerPassword = effectiveOwner;
        final saved = await doc.save();
        return Uint8List.fromList(saved);
      } finally {
        doc.dispose();
      }
    });
  }

  /// Removes password protection from [pdfBytes] using [currentPassword] and
  /// returns a permanent password-free PDF byte buffer.
  Future<Uint8List> unlockPdf({
    required Uint8List pdfBytes,
    required String currentPassword,
  }) async {
    if (pdfBytes.isEmpty) {
      throw const PdfSecurityException('Selected PDF file is empty.');
    }
    if (currentPassword.isEmpty) {
      throw const PdfSecurityException('Enter the current PDF password to unlock it.');
    }

    return Isolate.run(() async {
      late final sf.PdfDocument doc;
      try {
        doc = sf.PdfDocument(inputBytes: pdfBytes, password: currentPassword);
      } catch (e) {
        final lower = e.toString().toLowerCase();
        if (lower.contains('password') ||
            lower.contains('invalid') ||
            lower.contains('encrypt')) {
          throw const PdfSecurityException(
            'Incorrect PDF password. Please check and try again.',
          );
        }
        throw const PdfSecurityException(
          'Could not unlock this PDF. The file may be corrupted or use an unsupported cipher.',
        );
      }

      try {
        // Assign empty passwords and clone cleanly if encryption flags remain.
        doc.security.userPassword = '';
        doc.security.ownerPassword = '';
        final candidate = Uint8List.fromList(await doc.save());

        // Verify candidate opens without a password; if Syncfusion retained empty
        // encrypt header, clone pages cleanly into a brand new PdfDocument.
        try {
          final checkDoc = sf.PdfDocument(inputBytes: candidate);
          final hasSecurity =
              checkDoc.security.userPassword.isNotEmpty ||
              checkDoc.security.ownerPassword.isNotEmpty;
          checkDoc.dispose();
          if (!hasSecurity) {
            return candidate;
          }
        } catch (_) {
          // Fall through to clean unencrypted clone below.
        }

        final cleanDoc = sf.PdfDocument();
        try {
          cleanDoc.pageSettings.margins.all = 0;
          for (var i = 0; i < doc.pages.count; i++) {
            final srcPage = doc.pages[i];
            final template = srcPage.createTemplate();
            final section = cleanDoc.sections!.add();
            section.pageSettings.margins.all = 0;
            section.pageSettings.size = srcPage.size;
            section.pageSettings.orientation =
                srcPage.size.width > srcPage.size.height
                ? sf.PdfPageOrientation.landscape
                : sf.PdfPageOrientation.portrait;
            section.pages.add().graphics.drawPdfTemplate(
              template,
              Offset.zero,
            );
          }
          return Uint8List.fromList(await cleanDoc.save());
        } finally {
          cleanDoc.dispose();
        }
      } finally {
        doc.dispose();
      }
    });
  }
}

final pdfSecurityServiceProvider = Provider<PdfSecurityService>((ref) {
  return PdfSecurityService();
});
