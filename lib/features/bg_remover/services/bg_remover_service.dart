import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:image_background_remover/image_background_remover.dart';

/// Export format options for the Offline Background Remover.
enum BgExportFormat {
  png('PNG (Lossless)', 'png'),
  jpg('JPG (Smaller)', 'jpg');

  const BgExportFormat(this.label, this.extension);

  final String label;
  final String extension;
}

/// Built-in background presets (Transparent + Passport & Studio colors).
class BgFillPreset {
  const BgFillPreset({
    required this.id,
    required this.label,
    required this.color,
  });

  final String id;
  final String label;

  /// Null means transparent PNG background.
  final Color? color;

  static const BgFillPreset transparent = BgFillPreset(
    id: 'transparent',
    label: 'Transparent',
    color: null,
  );
  static const BgFillPreset white = BgFillPreset(
    id: 'white',
    label: 'White',
    color: Color(0xFFFFFFFF),
  );
  static const BgFillPreset passportSkyBlue = BgFillPreset(
    id: 'sky_blue',
    label: 'Sky Blue',
    color: Color(0xFFCBE4F9),
  );
  static const BgFillPreset officialBlue = BgFillPreset(
    id: 'official_blue',
    label: 'Passport Blue',
    color: Color(0xFF4A90D9),
  );
  static const BgFillPreset studioRed = BgFillPreset(
    id: 'red',
    label: 'Red',
    color: Color(0xFFD32F2F),
  );
  static const BgFillPreset slateDark = BgFillPreset(
    id: 'slate',
    label: 'Slate',
    color: Color(0xFF1E293B),
  );

  static const List<BgFillPreset> defaults = <BgFillPreset>[
    transparent,
    white,
    passportSkyBlue,
    officialBlue,
    studioRed,
    slateDark,
  ];
}

/// Result of offline background removal before/after background compositing.
class BgRemovalResult {
  const BgRemovalResult({
    required this.foregroundPngBytes,
    required this.width,
    required this.height,
  });

  final Uint8List foregroundPngBytes;
  final int width;
  final int height;
}

/// 100% offline image background remover using ONNX Runtime (`image_background_remover`).
class BgRemoverService {
  bool _initialized = false;

  /// Initializes the ONNX Runtime session once (safe to call multiple times).
  Future<void> ensureInitialized() async {
    if (_initialized) return;
    await BackgroundRemover.instance.initializeOrt();
    _initialized = true;
  }

  /// Removes background completely offline using on-device ONNX Runtime.
  Future<BgRemovalResult> removeBackground(
    Uint8List inputBytes, {
    double threshold = 0.5,
    bool smoothMask = true,
    bool enhanceEdges = true,
  }) async {
    if (inputBytes.isEmpty) {
      throw ArgumentError('Selected image file is empty.');
    }
    await ensureInitialized();

    final pngBytes = await BackgroundRemover.instance.removeBgBytes(
      inputBytes,
      threshold: threshold.clamp(0.1, 0.9),
      smoothMask: smoothMask,
      enhanceEdges: enhanceEdges,
    );

    final dims = await Isolate.run(() {
      final decoded = img.decodePng(pngBytes);
      return (decoded?.width ?? 0, decoded?.height ?? 0);
    });

    return BgRemovalResult(
      foregroundPngBytes: pngBytes,
      width: dims.$1,
      height: dims.$2,
    );
  }

  /// Composites [foregroundPngBytes] onto [backgroundColor] (or keeps transparent PNG).
  Future<Uint8List> compositeBackground({
    required Uint8List foregroundPngBytes,
    required Color? backgroundColor,
    required BgExportFormat format,
    int jpgQuality = 92,
  }) async {
    if (foregroundPngBytes.isEmpty) {
      throw ArgumentError('Foreground PNG bytes cannot be empty.');
    }

    if (backgroundColor == null) {
      if (format == BgExportFormat.png) {
        return foregroundPngBytes;
      }
      // JPG has no alpha channel: fall back to white if caller requests JPG.
      backgroundColor = const Color(0xFFFFFFFF);
    }

    final int r = (backgroundColor.r * 255.0).round().clamp(0, 255);
    final int g = (backgroundColor.g * 255.0).round().clamp(0, 255);
    final int b = (backgroundColor.b * 255.0).round().clamp(0, 255);
    final int a = (backgroundColor.a * 255.0).round().clamp(0, 255);

    return Isolate.run(() {
      final fg = img.decodeImage(foregroundPngBytes);
      if (fg == null) {
        throw const FormatException('Unable to decode cutout PNG.');
      }

      final canvas = img.Image(
        width: fg.width,
        height: fg.height,
        numChannels: format == BgExportFormat.png ? 4 : 3,
      );
      img.fill(
        canvas,
        color: format == BgExportFormat.png
            ? img.ColorRgba8(r, g, b, a)
            : img.ColorRgb8(r, g, b),
      );
      img.compositeImage(canvas, fg);

      if (format == BgExportFormat.jpg) {
        return Uint8List.fromList(img.encodeJpg(canvas, quality: jpgQuality));
      }
      return Uint8List.fromList(img.encodePng(canvas));
    });
  }

  /// Releases native ONNX session resources cleanly.
  Future<void> dispose() async {
    if (!_initialized) return;
    _initialized = false;
    try {
      await BackgroundRemover.instance.dispose();
    } catch (_) {
      // Ignore duplicate disposal errors on teardown.
    }
  }
}

final bgRemoverServiceProvider = Provider<BgRemoverService>((ref) {
  final service = BgRemoverService();
  ref.onDispose(service.dispose);
  return service;
});
