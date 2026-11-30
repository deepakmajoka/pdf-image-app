import 'dart:isolate';
import 'dart:typed_data';

import 'package:exif/exif.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;

/// Single inspected EXIF tag entry.
class ExifTagEntry {
  const ExifTagEntry({required this.name, required this.value});

  final String name;
  final String value;
}

/// Extracted privacy-relevant EXIF inspection summary.
class ExifInspectionResult {
  const ExifInspectionResult({
    required this.width,
    required this.height,
    required this.sizeBytes,
    required this.cameraMake,
    required this.cameraModel,
    required this.lensModel,
    required this.timestamp,
    required this.software,
    required this.gpsLatitude,
    required this.gpsLongitude,
    required this.allTags,
  });

  final int width;
  final int height;
  final int sizeBytes;
  final String? cameraMake;
  final String? cameraModel;
  final String? lensModel;
  final String? timestamp;
  final String? software;
  final double? gpsLatitude;
  final double? gpsLongitude;
  final List<ExifTagEntry> allTags;

  bool get hasGps => gpsLatitude != null && gpsLongitude != null;

  bool get hasPrivacyMetadata =>
      hasGps ||
      (cameraMake?.isNotEmpty ?? false) ||
      (cameraModel?.isNotEmpty ?? false) ||
      (timestamp?.isNotEmpty ?? false) ||
      allTags.isNotEmpty;

  String get formattedCoordinates {
    if (!hasGps) return 'None detected';
    final latRef = gpsLatitude! >= 0 ? 'N' : 'S';
    final lngRef = gpsLongitude! >= 0 ? 'E' : 'W';
    return '${gpsLatitude!.abs().toStringAsFixed(6)}° $latRef, '
        '${gpsLongitude!.abs().toStringAsFixed(6)}° $lngRef';
  }

  String get cameraSummary {
    final parts = [
      if (cameraMake != null && cameraMake!.isNotEmpty) cameraMake!,
      if (cameraModel != null && cameraModel!.isNotEmpty) cameraModel!,
    ];
    return parts.isEmpty ? 'Not recorded' : parts.join(' ');
  }
}

/// Offline EXIF Metadata Viewer & Privacy Cleaner.
class ExifCleanerService {
  /// Inspects image dimensions and EXIF tags (GPS, camera, timestamp, etc.).
  Future<ExifInspectionResult> inspectBytes(Uint8List bytes) async {
    if (bytes.isEmpty) {
      throw ArgumentError('Image file is empty.');
    }

    final tags = await readExifFromBytes(bytes);
    final dims = await Isolate.run(() {
      final decoded = img.decodeImage(bytes);
      return (decoded?.width ?? 0, decoded?.height ?? 0);
    });

    final lat = _parseGpsCoordinate(
      tags['GPS GPSLatitude'],
      tags['GPS GPSLatitudeRef']?.printable,
      negativeRef: 'S',
    );
    final lng = _parseGpsCoordinate(
      tags['GPS GPSLongitude'],
      tags['GPS GPSLongitudeRef']?.printable,
      negativeRef: 'W',
    );

    final sortedTags = tags.entries
        .where((e) => !e.key.toLowerCase().contains('thumbnail'))
        .map(
          (e) => ExifTagEntry(
            name: e.key,
            value: e.value.printable.trim(),
          ),
        )
        .where((e) => e.value.isNotEmpty)
        .toList()
      ..sort((a, b) => a.name.compareTo(b.name));

    return ExifInspectionResult(
      width: dims.$1,
      height: dims.$2,
      sizeBytes: bytes.length,
      cameraMake: _cleanTag(tags['Image Make']),
      cameraModel: _cleanTag(tags['Image Model']),
      lensModel: _cleanTag(tags['EXIF LensModel']),
      timestamp:
          _cleanTag(tags['EXIF DateTimeOriginal']) ??
          _cleanTag(tags['Image DateTime']),
      software: _cleanTag(tags['Image Software']),
      gpsLatitude: lat,
      gpsLongitude: lng,
      allTags: sortedTags,
    );
  }

  /// Strips all EXIF / GPS / camera / software metadata in an Isolate while
  /// baking visual orientation, returning a clean JPG or PNG copy.
  Future<Uint8List> stripMetadata(
    Uint8List sourceBytes, {
    bool encodeAsPng = false,
    int jpgQuality = 94,
  }) async {
    if (sourceBytes.isEmpty) {
      throw ArgumentError('Image bytes cannot be empty.');
    }

    return Isolate.run(() {
      final decoded = img.decodeImage(sourceBytes);
      if (decoded == null) {
        throw const FormatException('Unable to decode selected image.');
      }

      final baked = img.bakeOrientation(decoded);
      final clean = img.Image(
        width: baked.width,
        height: baked.height,
        numChannels: encodeAsPng ? 4 : 3,
      );
      img.compositeImage(clean, baked);
      clean.exif.clear();

      if (encodeAsPng) {
        return Uint8List.fromList(img.encodePng(clean));
      }
      return Uint8List.fromList(img.encodeJpg(clean, quality: jpgQuality));
    });
  }

  static String? _cleanTag(IfdTag? tag) {
    final text = tag?.printable.trim();
    if (text == null || text.isEmpty) return null;
    return text;
  }

  static double? _parseGpsCoordinate(
    IfdTag? coordTag,
    String? refPrintable, {
    required String negativeRef,
  }) {
    if (coordTag == null) return null;
    final values = coordTag.values;
    if (values is! IfdRatios || values.ratios.length < 3) {
      return null;
    }

    final ratios = values.ratios;
    final d = ratios[0].denominator == 0 ? 0.0 : ratios[0].toDouble();
    final m = ratios[1].denominator == 0 ? 0.0 : ratios[1].toDouble();
    final s = ratios[2].denominator == 0 ? 0.0 : ratios[2].toDouble();
    if (d.isNaN || m.isNaN || s.isNaN) return null;

    var decimal = d + (m / 60.0) + (s / 3600.0);
    final ref = refPrintable?.trim().toUpperCase() ?? '';
    if (ref == negativeRef) {
      decimal = -decimal;
    }
    return decimal;
  }
}

final exifCleanerServiceProvider = Provider<ExifCleanerService>((ref) {
  return ExifCleanerService();
});
