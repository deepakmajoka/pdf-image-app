import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:image_cropper/image_cropper.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Supported output image formats for Photo Resizer.
enum PhotoOutputFormat {
  jpg('JPG', 'jpg'),
  png('PNG', 'png');

  const PhotoOutputFormat(this.label, this.extension);

  final String label;
  final String extension;
}

/// Supported target file size units.
enum FileSizeUnit {
  kb('KB', 1024),
  mb('MB', 1024 * 1024);

  const FileSizeUnit(this.label, this.multiplierBytes);

  final String label;
  final int multiplierBytes;
}

/// Crop aspect ratio presets required for Phase 3.
enum PhotoCropPreset {
  free('Free', null),
  square('Square (1:1)', CropAspectRatio(ratioX: 1, ratioY: 1)),
  passport('Passport (3.5:4.5)', CropAspectRatio(ratioX: 3.5, ratioY: 4.5)),
  signature('Signature (3:1)', CropAspectRatio(ratioX: 3, ratioY: 1)),
  a4('A4', CropAspectRatio(ratioX: 210, ratioY: 297));

  const PhotoCropPreset(this.label, this.aspectRatio);

  final String label;
  final CropAspectRatio? aspectRatio;
}

class _CustomCropPresetData implements CropAspectRatioPresetData {
  const _CustomCropPresetData(this.name, this.data);

  @override
  final String name;

  @override
  final (int ratioX, int ratioY)? data;
}

/// Basic image metadata for Before vs After comparison.
class ImageMetadata {
  const ImageMetadata({
    required this.width,
    required this.height,
    required this.sizeBytes,
  });

  final int width;
  final int height;
  final int sizeBytes;
}

/// Result returned by [PhotoResizerService.compressToTarget].
class PhotoResizeResult {
  const PhotoResizeResult({
    required this.outputBytes,
    required this.format,
    required this.originalWidth,
    required this.originalHeight,
    required this.originalBytes,
    required this.outputWidth,
    required this.outputHeight,
    required this.appliedQuality,
    required this.iterations,
    required this.reachedTarget,
    this.targetBytes,
  });

  final Uint8List outputBytes;
  final PhotoOutputFormat format;
  final int originalWidth;
  final int originalHeight;
  final int originalBytes;
  final int outputWidth;
  final int outputHeight;
  final int appliedQuality;
  final int iterations;
  final bool reachedTarget;
  final int? targetBytes;

  int get outputSizeBytes => outputBytes.length;
}

typedef ImageEncoderFn = Future<Uint8List> Function({
  required Uint8List sourceBytes,
  required int width,
  required int height,
  required int quality,
  required PhotoOutputFormat format,
});

/// Handles offline image picking, cropping, dimension resizing, and exact KB/MB compression.
class PhotoResizerService {
  PhotoResizerService({
    ImagePicker? imagePicker,
    ImageCropper? imageCropper,
    ImageEncoderFn? customEncoder,
  }) : _imagePicker = imagePicker ?? ImagePicker(),
       _imageCropper = imageCropper ?? ImageCropper(),
       _customEncoder = customEncoder;

  final ImagePicker _imagePicker;
  final ImageCropper _imageCropper;
  final ImageEncoderFn? _customEncoder;

  static const List<CropAspectRatioPresetData> _allCropPresets =
      <CropAspectRatioPresetData>[
        CropAspectRatioPreset.original,
        CropAspectRatioPreset.square,
        _CustomCropPresetData('Passport (3.5:4.5)', (35, 45)),
        _CustomCropPresetData('Signature (3:1)', (3, 1)),
        _CustomCropPresetData('A4', (210, 297)),
      ];

  /// Picks an image from Camera or Gallery and copies it to a temporary session file.
  Future<File?> pickImage(ImageSource source) async {
    final picked = await _imagePicker.pickImage(
      source: source,
      imageQuality: 100,
    );
    if (picked == null) return null;
    return _copyToSessionDir(picked.path);
  }

  /// Launches `image_cropper` with the selected [preset].
  Future<File?> cropImage(
    File sourceFile, {
    required PhotoCropPreset preset,
    required Color primaryColor,
  }) async {
    final initPreset = switch (preset) {
      PhotoCropPreset.free => CropAspectRatioPreset.original,
      PhotoCropPreset.square => CropAspectRatioPreset.square,
      PhotoCropPreset.passport => _allCropPresets[2],
      PhotoCropPreset.signature => _allCropPresets[3],
      PhotoCropPreset.a4 => _allCropPresets[4],
    };

    final cropped = await _imageCropper.cropImage(
      sourcePath: sourceFile.path,
      aspectRatio: preset.aspectRatio,
      compressFormat: ImageCompressFormat.png,
      compressQuality: 100,
      uiSettings: [
        AndroidUiSettings(
          toolbarTitle: 'Crop Photo (${preset.label})',
          toolbarColor: primaryColor,
          toolbarWidgetColor: Colors.white,
          activeControlsWidgetColor: primaryColor,
          initAspectRatio: initPreset,
          lockAspectRatio: preset.aspectRatio != null,
          aspectRatioPresets: _allCropPresets,
        ),
        IOSUiSettings(
          title: 'Crop Photo (${preset.label})',
          aspectRatioLockEnabled: preset.aspectRatio != null,
          resetAspectRatioEnabled: preset.aspectRatio == null,
          aspectRatioPresets: _allCropPresets,
        ),
      ],
    );

    if (cropped == null) return null;
    return _copyToSessionDir(cropped.path);
  }

  /// Reads pixel dimensions and byte length of an image file.
  Future<ImageMetadata> inspectImage(File file) async {
    final bytes = await file.readAsBytes();
    final dims = await Isolate.run(() {
      final decoded = img.decodeImage(bytes);
      if (decoded == null) {
        return (width: 0, height: 0);
      }
      return (width: decoded.width, height: decoded.height);
    });
    return ImageMetadata(
      width: dims.width,
      height: dims.height,
      sizeBytes: bytes.length,
    );
  }

  /// Resizes and compresses [sourceBytes] offline to meet [targetBytes] (if provided).
  ///
  /// Algorithm:
  /// 1. Optionally resizes to [targetWidth] x [targetHeight].
  /// 2. For JPG with [targetBytes]:
  ///    - Runs binary search on JPEG quality (`95` down to `10`) to get as close
  ///      as possible below [targetBytes].
  ///    - If even quality `12` (and `10`) exceeds [targetBytes], iteratively scales
  ///      down resolution in 10% steps until `outputBytes.length <= targetBytes`
  ///      (binary-searching quality at the final scale to maximize visual fidelity).
  /// 3. For PNG with [targetBytes]:
  ///    - Scales down resolution in 10% steps until `outputBytes.length <= targetBytes`.
  Future<PhotoResizeResult> compressToTarget({
    required Uint8List sourceBytes,
    required PhotoOutputFormat format,
    int? targetWidth,
    int? targetHeight,
    int? targetBytes,
  }) async {
    final decoded = await Isolate.run(() => img.decodeImage(sourceBytes));
    if (decoded == null) {
      throw const FormatException('Unable to decode the selected image.');
    }

    final originalWidth = decoded.width;
    final originalHeight = decoded.height;
    final originalBytes = sourceBytes.length;

    var workingWidth = (targetWidth != null && targetWidth > 0)
        ? targetWidth
        : originalWidth;
    var workingHeight = (targetHeight != null && targetHeight > 0)
        ? targetHeight
        : originalHeight;

    // Prepare base bytes at requested dimensions once so quality search doesn't re-resize repeatedly.
    Uint8List workingBaseBytes = await _resizePngBytes(
      sourceBytes: sourceBytes,
      width: workingWidth,
      height: workingHeight,
    );

    var iterations = 0;

    if (targetBytes == null || targetBytes <= 0) {
      iterations++;
      final encoded = await _encode(
        sourceBytes: workingBaseBytes,
        width: workingWidth,
        height: workingHeight,
        quality: 92,
        format: format,
      );
      return PhotoResizeResult(
        outputBytes: encoded,
        format: format,
        originalWidth: originalWidth,
        originalHeight: originalHeight,
        originalBytes: originalBytes,
        outputWidth: workingWidth,
        outputHeight: workingHeight,
        appliedQuality: format == PhotoOutputFormat.jpg ? 92 : 100,
        iterations: iterations,
        reachedTarget: true,
        targetBytes: targetBytes,
      );
    }

    if (format == PhotoOutputFormat.png) {
      return _compressPngToTarget(
        sourceBytes: sourceBytes,
        initialWidth: workingWidth,
        initialHeight: workingHeight,
        originalWidth: originalWidth,
        originalHeight: originalHeight,
        originalBytes: originalBytes,
        targetBytes: targetBytes,
      );
    }

    // Step 1: Check highest quality (95) first.
    iterations++;
    final q95 = await _encode(
      sourceBytes: workingBaseBytes,
      width: workingWidth,
      height: workingHeight,
      quality: 95,
      format: PhotoOutputFormat.jpg,
    );
    if (q95.length <= targetBytes) {
      return PhotoResizeResult(
        outputBytes: q95,
        format: PhotoOutputFormat.jpg,
        originalWidth: originalWidth,
        originalHeight: originalHeight,
        originalBytes: originalBytes,
        outputWidth: workingWidth,
        outputHeight: workingHeight,
        appliedQuality: 95,
        iterations: iterations,
        reachedTarget: true,
        targetBytes: targetBytes,
      );
    }

    // Step 2: Check quality 12 baseline; binary search [10..95] if achievable.
    iterations++;
    final q12 = await _encode(
      sourceBytes: workingBaseBytes,
      width: workingWidth,
      height: workingHeight,
      quality: 12,
      format: PhotoOutputFormat.jpg,
    );

    Uint8List? bestFitBytes;
    var bestQuality = 12;

    if (q12.length <= targetBytes) {
      bestFitBytes = q12;
      bestQuality = 12;
      final searchResult = await _binarySearchJpgQuality(
        baseBytes: workingBaseBytes,
        width: workingWidth,
        height: workingHeight,
        minQuality: 12,
        maxQuality: 95,
        targetBytes: targetBytes,
        initialBestBytes: q12,
        initialBestQuality: 12,
      );
      iterations += searchResult.iterations;
      return PhotoResizeResult(
        outputBytes: searchResult.bytes,
        format: PhotoOutputFormat.jpg,
        originalWidth: originalWidth,
        originalHeight: originalHeight,
        originalBytes: originalBytes,
        outputWidth: workingWidth,
        outputHeight: workingHeight,
        appliedQuality: searchResult.quality,
        iterations: iterations,
        reachedTarget: true,
        targetBytes: targetBytes,
      );
    }

    // Also probe quality 10 before scaling resolution down.
    iterations++;
    final q10 = await _encode(
      sourceBytes: workingBaseBytes,
      width: workingWidth,
      height: workingHeight,
      quality: 10,
      format: PhotoOutputFormat.jpg,
    );
    if (q10.length <= targetBytes) {
      final searchResult = await _binarySearchJpgQuality(
        baseBytes: workingBaseBytes,
        width: workingWidth,
        height: workingHeight,
        minQuality: 10,
        maxQuality: 12,
        targetBytes: targetBytes,
        initialBestBytes: q10,
        initialBestQuality: 10,
      );
      iterations += searchResult.iterations;
      return PhotoResizeResult(
        outputBytes: searchResult.bytes,
        format: PhotoOutputFormat.jpg,
        originalWidth: originalWidth,
        originalHeight: originalHeight,
        originalBytes: originalBytes,
        outputWidth: workingWidth,
        outputHeight: workingHeight,
        appliedQuality: searchResult.quality,
        iterations: iterations,
        reachedTarget: true,
        targetBytes: targetBytes,
      );
    }

    // Step 3: Even quality 12/10 exceeded targetBytes -> scale down by 10% steps.
    var scaleFactor = 0.9;
    Uint8List smallestBytes = q10;
    var smallestWidth = workingWidth;
    var smallestHeight = workingHeight;

    for (var step = 0; step < 25; step++) {
      final nextWidth = (workingWidth * scaleFactor).round().clamp(16, 20000);
      final nextHeight = (workingHeight * scaleFactor).round().clamp(16, 20000);
      if (nextWidth == smallestWidth && nextHeight == smallestHeight) {
        break;
      }

      final scaledBase = await _resizePngBytes(
        sourceBytes: sourceBytes,
        width: nextWidth,
        height: nextHeight,
      );

      iterations++;
      final probe = await _encode(
        sourceBytes: scaledBase,
        width: nextWidth,
        height: nextHeight,
        quality: 12,
        format: PhotoOutputFormat.jpg,
      );

      if (probe.length < smallestBytes.length) {
        smallestBytes = probe;
        smallestWidth = nextWidth;
        smallestHeight = nextHeight;
      }

      if (probe.length <= targetBytes) {
        final searchResult = await _binarySearchJpgQuality(
          baseBytes: scaledBase,
          width: nextWidth,
          height: nextHeight,
          minQuality: 12,
          maxQuality: 95,
          targetBytes: targetBytes,
          initialBestBytes: probe,
          initialBestQuality: 12,
        );
        iterations += searchResult.iterations;
        return PhotoResizeResult(
          outputBytes: searchResult.bytes,
          format: PhotoOutputFormat.jpg,
          originalWidth: originalWidth,
          originalHeight: originalHeight,
          originalBytes: originalBytes,
          outputWidth: nextWidth,
          outputHeight: nextHeight,
          appliedQuality: searchResult.quality,
          iterations: iterations,
          reachedTarget: true,
          targetBytes: targetBytes,
        );
      }

      if (nextWidth <= 16 || nextHeight <= 16) {
        break;
      }
      scaleFactor *= 0.9;
    }

    // Fallback if targetBytes is unrealistically tiny (e.g. 50 bytes)
    bestFitBytes = smallestBytes;
    bestQuality = 12;
    return PhotoResizeResult(
      outputBytes: bestFitBytes,
      format: PhotoOutputFormat.jpg,
      originalWidth: originalWidth,
      originalHeight: originalHeight,
      originalBytes: originalBytes,
      outputWidth: smallestWidth,
      outputHeight: smallestHeight,
      appliedQuality: bestQuality,
      iterations: iterations,
      reachedTarget: bestFitBytes.length <= targetBytes,
      targetBytes: targetBytes,
    );
  }

  Future<PhotoResizeResult> _compressPngToTarget({
    required Uint8List sourceBytes,
    required int initialWidth,
    required int initialHeight,
    required int originalWidth,
    required int originalHeight,
    required int originalBytes,
    required int targetBytes,
  }) async {
    var iterations = 0;
    var scaleFactor = 1.0;
    var bestWidth = initialWidth;
    var bestHeight = initialHeight;
    Uint8List bestBytes = await _encode(
      sourceBytes: sourceBytes,
      width: initialWidth,
      height: initialHeight,
      quality: 100,
      format: PhotoOutputFormat.png,
    );
    iterations++;

    if (bestBytes.length <= targetBytes) {
      return PhotoResizeResult(
        outputBytes: bestBytes,
        format: PhotoOutputFormat.png,
        originalWidth: originalWidth,
        originalHeight: originalHeight,
        originalBytes: originalBytes,
        outputWidth: bestWidth,
        outputHeight: bestHeight,
        appliedQuality: 100,
        iterations: iterations,
        reachedTarget: true,
        targetBytes: targetBytes,
      );
    }

    for (var step = 0; step < 25; step++) {
      scaleFactor *= 0.9;
      final nextWidth = (initialWidth * scaleFactor).round().clamp(16, 20000);
      final nextHeight = (initialHeight * scaleFactor).round().clamp(16, 20000);
      if (nextWidth == bestWidth && nextHeight == bestHeight) break;

      iterations++;
      final candidate = await _encode(
        sourceBytes: sourceBytes,
        width: nextWidth,
        height: nextHeight,
        quality: 100,
        format: PhotoOutputFormat.png,
      );

      if (candidate.length < bestBytes.length) {
        bestBytes = candidate;
        bestWidth = nextWidth;
        bestHeight = nextHeight;
      }

      if (candidate.length <= targetBytes) {
        return PhotoResizeResult(
          outputBytes: candidate,
          format: PhotoOutputFormat.png,
          originalWidth: originalWidth,
          originalHeight: originalHeight,
          originalBytes: originalBytes,
          outputWidth: nextWidth,
          outputHeight: nextHeight,
          appliedQuality: 100,
          iterations: iterations,
          reachedTarget: true,
          targetBytes: targetBytes,
        );
      }
      if (nextWidth <= 16 || nextHeight <= 16) break;
    }

    return PhotoResizeResult(
      outputBytes: bestBytes,
      format: PhotoOutputFormat.png,
      originalWidth: originalWidth,
      originalHeight: originalHeight,
      originalBytes: originalBytes,
      outputWidth: bestWidth,
      outputHeight: bestHeight,
      appliedQuality: 100,
      iterations: iterations,
      reachedTarget: bestBytes.length <= targetBytes,
      targetBytes: targetBytes,
    );
  }

  Future<({Uint8List bytes, int quality, int iterations})>
  _binarySearchJpgQuality({
    required Uint8List baseBytes,
    required int width,
    required int height,
    required int minQuality,
    required int maxQuality,
    required int targetBytes,
    required Uint8List initialBestBytes,
    required int initialBestQuality,
  }) async {
    var low = minQuality + 1;
    var high = maxQuality - 1;
    var bestBytes = initialBestBytes;
    var bestQuality = initialBestQuality;
    var iterations = 0;

    while (low <= high) {
      final mid = (low + high) ~/ 2;
      iterations++;
      final candidate = await _encode(
        sourceBytes: baseBytes,
        width: width,
        height: height,
        quality: mid,
        format: PhotoOutputFormat.jpg,
      );

      if (candidate.length <= targetBytes) {
        bestBytes = candidate;
        bestQuality = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }

    return (bytes: bestBytes, quality: bestQuality, iterations: iterations);
  }

  Future<Uint8List> _resizePngBytes({
    required Uint8List sourceBytes,
    required int width,
    required int height,
  }) {
    return Isolate.run(() {
      final decoded = img.decodeImage(sourceBytes);
      if (decoded == null) return sourceBytes;
      if (decoded.width == width && decoded.height == height) {
        return sourceBytes;
      }
      final resized = img.copyResize(
        decoded,
        width: width,
        height: height,
        interpolation: img.Interpolation.average,
      );
      return Uint8List.fromList(img.encodePng(resized));
    });
  }

  Future<Uint8List> _encode({
    required Uint8List sourceBytes,
    required int width,
    required int height,
    required int quality,
    required PhotoOutputFormat format,
  }) async {
    if (_customEncoder != null) {
      return _customEncoder(
        sourceBytes: sourceBytes,
        width: width,
        height: height,
        quality: quality,
        format: format,
      );
    }

    try {
      final compressed = await FlutterImageCompress.compressWithList(
        sourceBytes,
        minWidth: width,
        minHeight: height,
        quality: quality,
        format: format == PhotoOutputFormat.jpg
            ? CompressFormat.jpeg
            : CompressFormat.png,
        keepExif: false,
      );
      if (compressed.isNotEmpty) {
        return compressed;
      }
    } on MissingPluginException {
      // Fallback to pure-Dart encoder in headless/test environments.
    } on UnimplementedError {
      // Fallback to pure-Dart encoder on platforms without native compress implementation.
    } on PlatformException {
      // Fallback to pure-Dart encoder if native codec rejects options.
    }

    return Isolate.run(() {
      final decoded = img.decodeImage(sourceBytes);
      if (decoded == null) return sourceBytes;
      final resized = (decoded.width == width && decoded.height == height)
          ? decoded
          : img.copyResize(
              decoded,
              width: width,
              height: height,
              interpolation: img.Interpolation.average,
            );
      if (format == PhotoOutputFormat.png) {
        return Uint8List.fromList(img.encodePng(resized));
      }
      return Uint8List.fromList(img.encodeJpg(resized, quality: quality));
    });
  }

  Future<File> _copyToSessionDir(String sourcePath) async {
    final tempDir = await getTemporaryDirectory();
    final sessionDir = Directory(
      p.join(tempDir.path, 'docforge_resizer_session'),
    );
    if (!await sessionDir.exists()) {
      await sessionDir.create(recursive: true);
    }
    final src = File(sourcePath);
    final ext = p.extension(sourcePath).isNotEmpty
        ? p.extension(sourcePath)
        : '.png';
    final dest = File(
      p.join(
        sessionDir.path,
        'photo_${DateTime.now().microsecondsSinceEpoch}$ext',
      ),
    );
    return src.copy(dest.path);
  }
}

final photoResizerServiceProvider = Provider<PhotoResizerService>((ref) {
  return PhotoResizerService();
});
