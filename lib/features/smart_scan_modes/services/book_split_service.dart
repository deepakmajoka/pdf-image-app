import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Configuration for slicing a 2-page book spread image.
class BookSpreadInput {
  const BookSpreadInput({
    required this.imageBytes,
    this.splitRatio = 0.5,
    this.rightToLeft = false,
  });

  final Uint8List imageBytes;
  final double splitRatio;
  final bool rightToLeft;
}

/// Output of slicing a single 2-page spread into Left & Right JPEG pages.
class SplitSpreadPages {
  const SplitSpreadPages({
    required this.firstPageBytes,
    required this.secondPageBytes,
    required this.firstPageWidth,
    required this.firstPageHeight,
    required this.secondPageWidth,
    required this.secondPageHeight,
  });

  final Uint8List firstPageBytes;
  final Uint8List secondPageBytes;
  final int firstPageWidth;
  final int firstPageHeight;
  final int secondPageWidth;
  final int secondPageHeight;
}

/// Result of splitting one or more spreads and assembling a multi-page PDF.
class BookSplitPdfResult {
  const BookSplitPdfResult({
    required this.pdfBytes,
    required this.pageBytesList,
    required this.spreadCount,
    required this.totalPages,
  });

  final Uint8List pdfBytes;
  final List<Uint8List> pageBytesList;
  final int spreadCount;
  final int totalPages;
}

/// Cuts 2-page open book spreads along an adjustable vertical split line using
/// `package:image` inside `Isolate.run`, and exports a multi-page PDF.
class BookSplitService {
  static const int maxSpreadDimension = 3000;

  /// Slices a single 2-page spread image into two upright JPEG pages.
  Future<SplitSpreadPages> sliceSpread(BookSpreadInput input) async {
    return Isolate.run(() => _sliceSpreadSync(input));
  }

  /// Processes spreads sequentially to avoid OOM crashes and writes all sliced
  /// left/right pages into one multi-page PDF.
  Future<BookSplitPdfResult> sliceSpreadsAndBuildPdf({
    required List<BookSpreadInput> spreads,
    PdfPageFormat? pageFormat,
    void Function(int currentSpread, int totalSpreads)? onProgress,
  }) async {
    if (spreads.isEmpty) {
      throw ArgumentError('Add at least one two-page book spread.');
    }

    final allPages = <Uint8List>[];
    final pdf = pw.Document(
      title: 'DocForge Book Split PDF',
      creator: 'DocForge Offline',
    );

    for (var i = 0; i < spreads.length; i++) {
      onProgress?.call(i + 1, spreads.length);
      await Future<void>.delayed(Duration.zero);

      final split = await sliceSpread(spreads[i]);
      final pair = <(Uint8List bytes, int w, int h)>[
        (split.firstPageBytes, split.firstPageWidth, split.firstPageHeight),
        (split.secondPageBytes, split.secondPageWidth, split.secondPageHeight),
      ];

      for (final page in pair) {
        allPages.add(page.$1);
        final format = pageFormat ??
            PdfPageFormat(
              595.28,
              (595.28 * (page.$3 / math.max(1, page.$2))).clamp(180.0, 2000.0),
            );
        final memImg = pw.MemoryImage(page.$1);
        pdf.addPage(
          pw.Page(
            pageFormat: format,
            margin: pageFormat == null
                ? pw.EdgeInsets.zero
                : const pw.EdgeInsets.all(14),
            build: (_) => pw.Center(
              child: pw.Image(memImg, fit: pw.BoxFit.contain),
            ),
          ),
        );
      }
    }

    return BookSplitPdfResult(
      pdfBytes: Uint8List.fromList(await pdf.save()),
      pageBytesList: allPages,
      spreadCount: spreads.length,
      totalPages: allPages.length,
    );
  }

  /// Helper to load spread bytes from disk files and build the split PDF.
  Future<BookSplitPdfResult> sliceFilesAndBuildPdf({
    required List<({File file, double splitRatio, bool rightToLeft})> items,
    void Function(int currentSpread, int totalSpreads)? onProgress,
  }) async {
    if (items.isEmpty) {
      throw ArgumentError('Select at least one spread image.');
    }

    final allPages = <Uint8List>[];
    final pdf = pw.Document(
      title: 'DocForge Book Split PDF',
      creator: 'DocForge Offline',
    );

    for (var i = 0; i < items.length; i++) {
      onProgress?.call(i + 1, items.length);
      await Future<void>.delayed(Duration.zero);

      final item = items[i];
      if (!await item.file.exists()) {
        throw ArgumentError('Spread image ${i + 1} could not be found.');
      }
      final bytes = await item.file.readAsBytes();
      final split = await sliceSpread(
        BookSpreadInput(
          imageBytes: bytes,
          splitRatio: item.splitRatio,
          rightToLeft: item.rightToLeft,
        ),
      );
      final pair = <(Uint8List bytes, int w, int h)>[
        (split.firstPageBytes, split.firstPageWidth, split.firstPageHeight),
        (split.secondPageBytes, split.secondPageWidth, split.secondPageHeight),
      ];

      for (final page in pair) {
        allPages.add(page.$1);
        final format = PdfPageFormat(
          595.28,
          (595.28 * (page.$3 / math.max(1, page.$2))).clamp(180.0, 2000.0),
        );
        final memImg = pw.MemoryImage(page.$1);
        pdf.addPage(
          pw.Page(
            pageFormat: format,
            margin: pw.EdgeInsets.zero,
            build: (_) => pw.Center(
              child: pw.Image(memImg, fit: pw.BoxFit.fill),
            ),
          ),
        );
      }
    }

    return BookSplitPdfResult(
      pdfBytes: Uint8List.fromList(await pdf.save()),
      pageBytesList: allPages,
      spreadCount: items.length,
      totalPages: allPages.length,
    );
  }
}

SplitSpreadPages _sliceSpreadSync(BookSpreadInput input) {
  final decoded = img.decodeImage(input.imageBytes);
  if (decoded == null) {
    throw StateError('Unable to decode book spread image.');
  }

  var spread = img.bakeOrientation(decoded);
  final maxSide = math.max(spread.width, spread.height);
  if (maxSide > BookSplitService.maxSpreadDimension) {
    final scale = BookSplitService.maxSpreadDimension / maxSide;
    spread = img.copyResize(
      spread,
      width: math.max(4, (spread.width * scale).round()),
      height: math.max(4, (spread.height * scale).round()),
      interpolation: img.Interpolation.linear,
    );
  }

  if (spread.width < 4) {
    throw StateError('Spread image is too narrow to slice into two pages.');
  }

  final clampedRatio = input.splitRatio.clamp(0.15, 0.85);
  final splitX = (spread.width * clampedRatio).round().clamp(
    2,
    spread.width - 2,
  );

  final leftPage = img.copyCrop(
    spread,
    x: 0,
    y: 0,
    width: splitX,
    height: spread.height,
  );
  final rightPage = img.copyCrop(
    spread,
    x: splitX,
    y: 0,
    width: spread.width - splitX,
    height: spread.height,
  );

  final leftBytes = Uint8List.fromList(img.encodeJpg(leftPage, quality: 92));
  final rightBytes = Uint8List.fromList(img.encodeJpg(rightPage, quality: 92));

  if (input.rightToLeft) {
    return SplitSpreadPages(
      firstPageBytes: rightBytes,
      secondPageBytes: leftBytes,
      firstPageWidth: rightPage.width,
      firstPageHeight: rightPage.height,
      secondPageWidth: leftPage.width,
      secondPageHeight: leftPage.height,
    );
  }

  return SplitSpreadPages(
    firstPageBytes: leftBytes,
    secondPageBytes: rightBytes,
    firstPageWidth: leftPage.width,
    firstPageHeight: leftPage.height,
    secondPageWidth: rightPage.width,
    secondPageHeight: rightPage.height,
  );
}

final bookSplitServiceProvider = Provider<BookSplitService>((ref) {
  return BookSplitService();
});
