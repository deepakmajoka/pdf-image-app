import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Validates local PDF files and converts native exceptions to user-friendly messages.
abstract final class PdfErrorHelper {
  /// Validates that [path] exists, is non-empty, and starts with a `%PDF-` header.
  static Future<void> validatePdfFile(String path) async {
    final file = File(path);
    if (!await file.exists()) {
      throw const PdfValidationException('The selected PDF file no longer exists.');
    }
    final size = await file.length();
    if (size == 0) {
      throw const PdfValidationException('This PDF file is empty (0 bytes).');
    }

    // Read first 1024 bytes to verify %PDF- signature.
    final stream = file.openRead(0, size < 1024 ? size : 1024);
    final chunks = await stream.toList();
    final headerBytes = chunks.expand((c) => c).toList();
    final headerText = String.fromCharCodes(headerBytes);
    if (!headerText.contains('%PDF-')) {
      throw const PdfValidationException(
        'This file is corrupted or is not a valid PDF document.',
      );
    }
  }

  /// Translates raw PDF / platform errors into clear user-facing messages.
  static String friendlyMessage(Object error) {
    if (error is PdfValidationException) {
      return error.message;
    }

    final raw = error.toString().toLowerCase();
    if (error is PlatformException) {
      final code = error.code.toLowerCase();
      final msg = (error.message ?? '').toLowerCase();
      if (code.contains('password') ||
          code.contains('security') ||
          msg.contains('password') ||
          msg.contains('encrypted') ||
          msg.contains('protected')) {
        return 'This PDF is password-protected. Please unlock it before opening it here.';
      }
    }

    if (raw.contains('password') ||
        raw.contains('encrypted') ||
        raw.contains('locked') ||
        raw.contains('securityexception')) {
      return 'This PDF is password-protected. Please unlock it before opening it here.';
    }

    if (raw.contains('corrupt') ||
        raw.contains('invalid') ||
        raw.contains('malformed') ||
        raw.contains('format') ||
        raw.contains('eof') ||
        raw.contains('pdfrenderer') ||
        raw.contains('cannot open')) {
      return 'Could not read this PDF. The file may be corrupted or unsupported.';
    }

    if (kDebugMode) {
      return 'Unable to process PDF: $error';
    }
    return 'Unable to process the selected PDF file.';
  }
}

class PdfValidationException implements Exception {
  const PdfValidationException(this.message);

  final String message;

  @override
  String toString() => message;
}
