import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Enhancement style applied by the Whiteboard Anti-Glare filter.
enum WhiteboardFilterMode {
  colorMarkers('Color Markers', 'Keeps red, blue & green markers vivid on pure white'),
  crispMonochrome('Crisp B&W Ink', 'Pure black ink on bright white paper background');

  const WhiteboardFilterMode(this.label, this.description);

  final String label;
  final String description;
}

/// Parameters controlling illumination normalization & contrast stretching.
class WhiteboardFilterOptions {
  const WhiteboardFilterOptions({
    this.mode = WhiteboardFilterMode.colorMarkers,
    this.whitenessBoost = 0.72,
    this.contrastStrength = 0.65,
    this.asPng = false,
  });

  final WhiteboardFilterMode mode;

  /// Controls how aggressively uneven illumination & shadows are flattened (`0.0..1.0`).
  final double whitenessBoost;

  /// Controls adaptive contrast stretching on marker strokes (`0.0..1.0`).
  final double contrastStrength;

  final bool asPng;
}

/// Result returned by [WhiteboardFilterService].
class WhiteboardFilterResult {
  const WhiteboardFilterResult({
    required this.outputBytes,
    required this.width,
    required this.height,
    required this.extension,
  });

  final Uint8List outputBytes;
  final int width;
  final int height;
  final String extension;
}

/// Offline pixel-processing whiteboard filter using background illumination
/// normalization + adaptive contrast stretching (`package:image`) inside `Isolate.run`.
class WhiteboardFilterService {
  static const int maxProcessedDimension = 2400;

  /// Applies whiteboard anti-glare normalization & contrast stretching cleanly
  /// inside an isolate.
  Future<WhiteboardFilterResult> applyFilter({
    required Uint8List imageBytes,
    WhiteboardFilterOptions options = const WhiteboardFilterOptions(),
  }) async {
    return Isolate.run(() => _processWhiteboardSync(imageBytes, options));
  }

  /// Wraps enhanced whiteboard image bytes into a single-page crisp PDF.
  Future<Uint8List> wrapInPdf(Uint8List processedImageBytes) async {
    final decoded = img.decodeImage(processedImageBytes);
    final w = (decoded?.width ?? 1200).toDouble();
    final h = (decoded?.height ?? 1600).toDouble();
    final format = w > h ? PdfPageFormat.a4.landscape : PdfPageFormat.a4;

    final pdf = pw.Document(
      title: 'DocForge Whiteboard Scan',
      creator: 'DocForge Offline',
    );
    final mem = pw.MemoryImage(processedImageBytes);
    pdf.addPage(
      pw.Page(
        pageFormat: format,
        margin: const pw.EdgeInsets.all(14),
        build: (_) => pw.Center(
          child: pw.Image(mem, fit: pw.BoxFit.contain),
        ),
      ),
    );
    return Uint8List.fromList(await pdf.save());
  }
}

WhiteboardFilterResult _processWhiteboardSync(
  Uint8List imageBytes,
  WhiteboardFilterOptions options,
) {
  final decoded = img.decodeImage(imageBytes);
  if (decoded == null) {
    throw StateError('Unable to decode whiteboard image.');
  }

  var src = img.bakeOrientation(decoded);
  final maxSide = math.max(src.width, src.height);
  if (maxSide > WhiteboardFilterService.maxProcessedDimension) {
    final scale = WhiteboardFilterService.maxProcessedDimension / maxSide;
    src = img.copyResize(
      src,
      width: math.max(8, (src.width * scale).round()),
      height: math.max(8, (src.height * scale).round()),
      interpolation: img.Interpolation.linear,
    );
  }

  final w = src.width;
  final h = src.height;

  // 1. Estimate smooth local background illumination field via downsampled
  // morphological max-closing + Gaussian smoothing so ink strokes vanish.
  final thumbW = math.max(24, math.min(160, w ~/ 8));
  final thumbH = math.max(24, (h * (thumbW / w)).round());
  final small = img.copyResize(
    src,
    width: thumbW,
    height: thumbH,
    interpolation: img.Interpolation.average,
  );
  final dilated = _boxDilateMax(small, radius: 3);
  final bgField = img.gaussianBlur(dilated, radius: 5);

  // 2. Normalize every pixel against the smoothly interpolated whiteboard field
  // and stretch adaptive contrast.
  final out = img.Image(width: w, height: h);
  final whiteBlend = options.whitenessBoost.clamp(0.0, 1.0);
  // White point pull pushes illuminated background smoothly to pure #FFFFFF.
  final whitePoint = 248.0 - (whiteBlend * 42.0); // 206..248
  final contrastGamma = 1.0 + options.contrastStrength.clamp(0.0, 1.0) * 1.45;
  final darkThreshold = 42.0 + options.contrastStrength.clamp(0.0, 1.0) * 44.0;

  for (var y = 0; y < h; y++) {
    final fy = (y / math.max(1, h - 1)) * (thumbH - 1);
    final y0 = fy.floor().clamp(0, thumbH - 1);
    final y1 = math.min(thumbH - 1, y0 + 1);
    final ty = fy - y0;

    for (var x = 0; x < w; x++) {
      final fx = (x / math.max(1, w - 1)) * (thumbW - 1);
      final x0 = fx.floor().clamp(0, thumbW - 1);
      final x1 = math.min(thumbW - 1, x0 + 1);
      final tx = fx - x0;

      final p = src.getPixel(x, y);
      final b00 = bgField.getPixel(x0, y0);
      final b10 = bgField.getPixel(x1, y0);
      final b01 = bgField.getPixel(x0, y1);
      final b11 = bgField.getPixel(x1, y1);

      final bgR = _bilinear(b00.r, b10.r, b01.r, b11.r, tx, ty);
      final bgG = _bilinear(b00.g, b10.g, b01.g, b11.g, tx, ty);
      final bgB = _bilinear(b00.b, b10.b, b01.b, b11.b, tx, ty);

      // Blend illumination division with raw luminance for natural glare suppression.
      final normR = ((p.r / math.max(24.0, bgR)) * 255.0).clamp(0.0, 255.0);
      final normG = ((p.g / math.max(24.0, bgG)) * 255.0).clamp(0.0, 255.0);
      final normB = ((p.b / math.max(24.0, bgB)) * 255.0).clamp(0.0, 255.0);

      var r = p.r * (1.0 - whiteBlend) + normR * whiteBlend;
      var g = p.g * (1.0 - whiteBlend) + normG * whiteBlend;
      var b = p.b * (1.0 - whiteBlend) + normB * whiteBlend;

      // Adaptive white-point & dark-point stretch.
      r = _stretchChannel(r, darkThreshold: darkThreshold, whitePoint: whitePoint, gamma: contrastGamma);
      g = _stretchChannel(g, darkThreshold: darkThreshold, whitePoint: whitePoint, gamma: contrastGamma);
      b = _stretchChannel(b, darkThreshold: darkThreshold, whitePoint: whitePoint, gamma: contrastGamma);

      if (options.mode == WhiteboardFilterMode.crispMonochrome) {
        final luma = (0.299 * r + 0.587 * g + 0.114 * b).clamp(0.0, 255.0);
        // Clean paper crush around white background while keeping strokes crisp.
        final bw = luma > 218 ? 255 : (luma < 45 ? 0 : luma.round());
        out.setPixelRgb(x, y, bw, bw, bw);
      } else {
        out.setPixelRgb(
          x,
          y,
          r.round().clamp(0, 255),
          g.round().clamp(0, 255),
          b.round().clamp(0, 255),
        );
      }
    }
  }

  final encoded = options.asPng
      ? Uint8List.fromList(img.encodePng(out))
      : Uint8List.fromList(img.encodeJpg(out, quality: 92));

  return WhiteboardFilterResult(
    outputBytes: encoded,
    width: w,
    height: h,
    extension: options.asPng ? 'png' : 'jpg',
  );
}

img.Image _boxDilateMax(img.Image src, {required int radius}) {
  final out = img.Image(width: src.width, height: src.height);
  for (var y = 0; y < src.height; y++) {
    final yMin = math.max(0, y - radius);
    final yMax = math.min(src.height - 1, y + radius);
    for (var x = 0; x < src.width; x++) {
      final xMin = math.max(0, x - radius);
      final xMax = math.min(src.width - 1, x + radius);
      var maxR = 0;
      var maxG = 0;
      var maxB = 0;
      for (var ny = yMin; ny <= yMax; ny++) {
        for (var nx = xMin; nx <= xMax; nx++) {
          final px = src.getPixel(nx, ny);
          if (px.r > maxR) maxR = px.r.toInt();
          if (px.g > maxG) maxG = px.g.toInt();
          if (px.b > maxB) maxB = px.b.toInt();
        }
      }
      out.setPixelRgb(x, y, maxR, maxG, maxB);
    }
  }
  return out;
}

double _bilinear(
  num v00,
  num v10,
  num v01,
  num v11,
  double tx,
  double ty,
) {
  final top = v00 + (v10 - v00) * tx;
  final bottom = v01 + (v11 - v01) * tx;
  return top + (bottom - top) * ty;
}

double _stretchChannel(
  double v, {
  required double darkThreshold,
  required double whitePoint,
  required double gamma,
}) {
  if (v >= whitePoint) return 255.0;
  final span = math.max(20.0, whitePoint - darkThreshold * 0.4);
  final minV = darkThreshold * 0.4;
  final normalized = ((v - minV) / span).clamp(0.0, 1.0);
  // Darken strokes slightly & keep white highlights clean.
  final curved = math.pow(normalized, gamma).toDouble();
  return (curved * 255.0).clamp(0.0, 255.0);
}

final whiteboardFilterServiceProvider = Provider<WhiteboardFilterService>((ref) {
  return WhiteboardFilterService();
});
