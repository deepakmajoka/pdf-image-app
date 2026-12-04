import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfx/pdfx.dart' as pdfx;
import 'package:printing/printing.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import '../../../core/utils/pdf_error_helper.dart';
import '../../converters/services/pdf_to_image_service.dart';

/// Action modes for editing PDF or Image margins.
enum HeaderFooterActionMode {
  removeOnly('Remove Only'),
  replace('Replace'),
  addOnly('Add Only');

  const HeaderFooterActionMode(this.label);
  final String label;
}

/// Horizontal text alignment inside top/bottom margins.
enum HeaderFooterAlignment {
  left('Left'),
  center('Center'),
  right('Right');

  const HeaderFooterAlignment(this.label);
  final String label;
}

/// Target page selection scope for multi-page PDFs or image batches.
enum PageScopeMode {
  allPages('All Pages'),
  currentPage('Current Page'),
  customRange('Custom Range');

  const PageScopeMode(this.label);
  final String label;
}

/// Output format produced by Header & Footer Editor.
enum HeaderFooterOutputFormat {
  pdf('PDF', 'pdf'),
  jpg('JPG', 'jpg'),
  png('PNG', 'png');

  const HeaderFooterOutputFormat(this.label, this.extension);
  final String label;
  final String extension;
}

/// Text color presets for stamped headers and footers.
enum MarginTextColorPreset {
  ink('Black', 0xFF0F172A),
  slate('Slate', 0xFF475569),
  indigo('Indigo', 0xFF4F46E5),
  crimson('Red', 0xFFDC2626);

  const MarginTextColorPreset(this.label, this.colorValue);
  final String label;
  final int colorValue;
}

/// Normalized (`0.0 .. 1.0`) manual whiteout rectangle drawn on the page preview.
class ManualBlankBox {
  const ManualBlankBox({
    required this.leftFrac,
    required this.topFrac,
    required this.rightFrac,
    required this.bottomFrac,
    this.pageNumber,
  });

  final double leftFrac;
  final double topFrac;
  final double rightFrac;
  final double bottomFrac;

  /// When `null`, applies on all targeted pages; otherwise only on [pageNumber].
  final int? pageNumber;

  ManualBlankBox normalized() {
    final l = math.min(leftFrac, rightFrac).clamp(0.0, 1.0);
    final r = math.max(leftFrac, rightFrac).clamp(0.0, 1.0);
    final t = math.min(topFrac, bottomFrac).clamp(0.0, 1.0);
    final b = math.max(topFrac, bottomFrac).clamp(0.0, 1.0);
    return ManualBlankBox(
      leftFrac: l,
      topFrac: t,
      rightFrac: r,
      bottomFrac: b,
      pageNumber: pageNumber,
    );
  }

  Map<String, Object?> toWireMap() => <String, Object?>{
    'l': leftFrac,
    't': topFrac,
    'r': rightFrac,
    'b': bottomFrac,
    'p': pageNumber,
  };
}

/// Complete immutable configuration for editing Header & Footer margins and watermarks.
class HeaderFooterEditorConfig {
  const HeaderFooterEditorConfig({
    this.mode = HeaderFooterActionMode.replace,
    this.topHeaderFraction = 0.08,
    this.bottomFooterFraction = 0.08,
    this.autoMatchBackground = false,
    this.fillColorValue = 0xFFFFFFFF,
    this.headerText = '',
    this.footerText = 'Page {page} of {total}',
    this.alignment = HeaderFooterAlignment.center,
    this.fontSize = 11.0,
    this.isBold = false,
    this.textColorValue = 0xFF0F172A,
    this.scopeMode = PageScopeMode.allPages,
    this.currentPage = 1,
    this.customRangeExpression = '1',
    this.removeWatermark = false,
    this.watermarkStrength = 0.55,
    this.manualBlankBoxes = const <ManualBlankBox>[],
  });

  final HeaderFooterActionMode mode;

  /// Top header margin height fraction (`0.0 .. 0.25`).
  final double topHeaderFraction;

  /// Bottom footer margin height fraction (`0.0 .. 0.25`).
  final double bottomFooterFraction;

  /// When true, samples dominant page background color before blanking zones.
  final bool autoMatchBackground;
  final int fillColorValue;

  final String headerText;
  final String footerText;
  final HeaderFooterAlignment alignment;
  final double fontSize;
  final bool isBold;
  final int textColorValue;

  final PageScopeMode scopeMode;
  final int currentPage;
  final String customRangeExpression;

  /// Enables smart luminance/chroma threshold watermark blanking (`#FFFFFF`).
  final bool removeWatermark;

  /// Aggressiveness (`0.0 .. 1.0`) of watermark whitening while keeping dark text sharp.
  final double watermarkStrength;

  /// User-drawn whiteout eraser rectangles for stubborn logo/stamp watermarks.
  final List<ManualBlankBox> manualBlankBoxes;
}

/// Input page descriptor (either from PDF raster or image file).
class EditableMarginPage {
  const EditableMarginPage({
    required this.pageNumber,
    required this.imageBytes,
    required this.widthPt,
    required this.heightPt,
  });

  final int pageNumber;
  final Uint8List imageBytes;
  final double widthPt;
  final double heightPt;
}

/// Export output returned by [HeaderFooterEditorService].
class HeaderFooterExportResult {
  const HeaderFooterExportResult({
    this.pdfBytes,
    this.outputPdfFile,
    this.imagePages = const <({int pageNumber, Uint8List bytes})>[],
    this.outputImageFiles = const <({int pageNumber, File file})>[],
    this.cleanedPages = const <EditableMarginPage>[],
    this.stagingDirPath,
    required this.totalPages,
    required this.editedPagesCount,
  });

  final Uint8List? pdfBytes;

  /// Disk-backed output PDF produced via zero-RAM streaming (when [processPdfToDisk] runs).
  final File? outputPdfFile;
  final List<({int pageNumber, Uint8List bytes})> imagePages;

  /// Disk-backed output images produced 1-at-a-time in a staging directory.
  final List<({int pageNumber, File file})> outputImageFiles;
  final List<EditableMarginPage> cleanedPages;

  /// Staging directory holding [outputPdfFile] / [outputImageFiles] before moving.
  final String? stagingDirPath;
  final int totalPages;
  final int editedPagesCount;
}

/// 100% Offline Header & Footer Editor supporting multi-page PDFs (`pdfx` + `pdf`
/// + `printing` flattening) and multi-image batches (`image` isolate processing).
class HeaderFooterEditorService {
  static const int _maxRenderDimension = 2600;

  /// Resolves 1-based target pages to edit given [scopeMode], [currentPage],
  /// and [customRangeExpression] (reusing [PdfToImageService.parsePageRange]).
  static Set<int> resolveTargetPages({
    required PageScopeMode scopeMode,
    required int totalPages,
    int currentPage = 1,
    String customRangeExpression = '',
  }) {
    if (totalPages <= 0) return const <int>{};
    return switch (scopeMode) {
      PageScopeMode.allPages => {for (var p = 1; p <= totalPages; p++) p},
      PageScopeMode.currentPage => {currentPage.clamp(1, totalPages)},
      PageScopeMode.customRange => () {
        final parsed = PdfToImageService.parsePageRange(
          customRangeExpression,
          totalPages,
        );
        return parsed.isEmpty
            ? {for (var p = 1; p <= totalPages; p++) p}
            : parsed;
      }(),
    };
  }

  /// Replaces `{page}` and `{total}` dynamic tokens cleanly.
  static String formatMarginTokens(
    String template, {
    required int pageNumber,
    required int totalPages,
  }) {
    return template
        .replaceAll('{page}', '$pageNumber')
        .replaceAll('{total}', '$totalPages')
        .trim();
  }

  /// Samples the dominant background RGB color near top/bottom page margins
  /// inside `Isolate.run` so blanking matches cream/tinted paper cleanly.
  Future<int> sampleBackgroundColor(Uint8List imageBytes) async {
    return Isolate.run(() => _sampleBackgroundSync(imageBytes));
  }

  /// Renders a live cleaned preview image (applying Watermark Blanker,
  /// Top/Bottom margin blanking, and Manual Blank Boxes) on a background isolate.
  Future<Uint8List> renderCleanedPreviewPage({
    required Uint8List imageBytes,
    required HeaderFooterEditorConfig config,
    required int pageNumber,
  }) async {
    final shouldErase = config.mode != HeaderFooterActionMode.addOnly;
    final topFrac = shouldErase ? config.topHeaderFraction.clamp(0.0, 0.25) : 0.0;
    final bottomFrac = shouldErase
        ? config.bottomFooterFraction.clamp(0.0, 0.25)
        : 0.0;
    final boxMaps = config.manualBlankBoxes
        .where((b) => b.pageNumber == null || b.pageNumber == pageNumber)
        .map((b) => b.normalized().toWireMap())
        .toList(growable: false);

    final result = await Isolate.run(
      () => _cleanPageImageSync(
        imageBytes: imageBytes,
        topFraction: topFrac,
        bottomFraction: bottomFrac,
        autoMatchBackground: config.autoMatchBackground,
        explicitColorValue: config.fillColorValue,
        removeWatermark: config.removeWatermark,
        watermarkStrength: config.watermarkStrength.clamp(0.0, 1.0),
        blankBoxes: boxMaps,
      ),
    );
    return result.bytes;
  }

  /// Exposes static watermark blanking synchronously for batch isolate pipelines.
  static Uint8List cleanWatermarkOnBytesSync(
    Uint8List imageBytes, {
    required double strength,
  }) {
    return _cleanPageImageSync(
      imageBytes: imageBytes,
      topFraction: 0.0,
      bottomFraction: 0.0,
      autoMatchBackground: false,
      explicitColorValue: 0xFFFFFFFF,
      removeWatermark: true,
      watermarkStrength: strength.clamp(0.0, 1.0),
      blankBoxes: const <Map<String, Object?>>[],
    ).bytes;
  }

  /// Zero-RAM disk-backed streaming pipeline for 100–500+ page PDFs.
  ///
  /// - **Vector Mode (Watermark cleaner OFF, PDF export):** Opens input PDF
  ///   inside `Isolate.run()`, modifies targeted pages in-place with
  ///   `syncfusion_flutter_pdf`, writes output directly to disk via `IOSink`,
  ///   and lets the isolate exit immediately so OS reclaims all memory.
  /// - **Raster/Watermark Mode (Watermark cleaner ON or image export):**
  ///   Processes strictly 1 page at a time (`page.close()` -> clean -> write
  ///   `temp_dir/page_0001.jpg` -> drop pixel buffers), then assembles PDF on
  ///   disk inside `Isolate.run()` reading one JPEG at a time and cleaning
  ///   `temp_dir` in `finally`.
  Future<HeaderFooterExportResult> processPdfToDisk({
    required String pdfPath,
    required HeaderFooterEditorConfig config,
    required HeaderFooterOutputFormat format,
    Directory? workRootDir,
    void Function(int currentPage, int totalPages, String message)? onProgress,
  }) async {
    await PdfErrorHelper.validatePdfFile(pdfPath);

    final baseTemp = workRootDir ?? await getTemporaryDirectory();
    final runId = DateTime.now().microsecondsSinceEpoch;
    final workDir = Directory(p.join(baseTemp.path, 'docforge_hf_work_$runId'));
    final stagingDir = Directory(
      p.join(baseTemp.path, 'docforge_hf_stage_$runId'),
    );
    await workDir.create(recursive: true);
    await stagingDir.create(recursive: true);

    try {
      final canTryVector =
          format == HeaderFooterOutputFormat.pdf &&
          !config.removeWatermark &&
          !config.autoMatchBackground;

      if (canTryVector) {
        onProgress?.call(0, 1, 'Applying vector margin edits in isolate...');
        final stagedPdfPath = p.join(stagingDir.path, 'vector_edited.pdf');
        final boxPayload = config.manualBlankBoxes
            .map((b) => b.normalized().toWireMap())
            .toList(growable: false);

        try {
          final stats = await Isolate.run(
            () => _editVectorPdfInPlaceToFileSync(
              inputPdfPath: pdfPath,
              outputPdfPath: stagedPdfPath,
              modeIndex: config.mode.index,
              topFrac: config.topHeaderFraction.clamp(0.0, 0.25),
              bottomFrac: config.bottomFooterFraction.clamp(0.0, 0.25),
              fillColorValue: config.fillColorValue,
              headerText: config.headerText,
              footerText: config.footerText,
              alignmentIndex: config.alignment.index,
              fontSize: config.fontSize.clamp(7.0, 32.0),
              isBold: config.isBold,
              textColorValue: config.textColorValue,
              scopeIndex: config.scopeMode.index,
              currentPage: config.currentPage,
              customRangeExpression: config.customRangeExpression,
              blankBoxes: boxPayload,
            ),
          );
          onProgress?.call(
            stats.totalPages,
            stats.totalPages,
            'Saved vector-edited PDF (${stats.editedCount} pages).',
          );
          return HeaderFooterExportResult(
            outputPdfFile: File(stagedPdfPath),
            stagingDirPath: stagingDir.path,
            totalPages: stats.totalPages,
            editedPagesCount: stats.editedCount,
          );
        } catch (_) {
          // If an exotic XRef/encrypted-stream PDF cannot be loaded in vector mode,
          // fall through safely to 1-page-at-a-time raster disk streaming below.
        }
      }

      // Raster / Watermark Cleaner Disk-Streaming Mode (1 page at a time).
      final pdfx.PdfDocument doc;
      try {
        doc = await pdfx.PdfDocument.openFile(pdfPath);
      } catch (e) {
        throw StateError(PdfErrorHelper.friendlyMessage(e));
      }

      final total = doc.pagesCount;
      final targetPages = resolveTargetPages(
        scopeMode: config.scopeMode,
        totalPages: total,
        currentPage: config.currentPage,
        customRangeExpression: config.customRangeExpression,
      );
      final shouldErase = config.mode != HeaderFooterActionMode.addOnly;
      final topFrac = config.topHeaderFraction.clamp(0.0, 0.25);
      final bottomFrac = config.bottomFooterFraction.clamp(0.0, 0.25);

      // Hold ONLY tiny metadata on main isolate (paths, never pixel buffers).
      final pageDiskEntries = <Map<String, Object>>[];

      try {
        for (var pNum = 1; pNum <= total; pNum++) {
          final isTarget = targetPages.contains(pNum);
          onProgress?.call(
            pNum,
            total,
            isTarget
                ? 'Cleaning page $pNum of $total on disk...'
                : 'Rendering page $pNum of $total...',
          );
          await Future<void>.delayed(Duration.zero);

          final page = await doc.getPage(pNum);
          Uint8List? renderedBytes;
          double widthPt;
          double heightPt;
          try {
            widthPt = page.width > 0 ? page.width : PdfPageFormat.a4.width;
            heightPt = page.height > 0 ? page.height : PdfPageFormat.a4.height;

            final renderScale = config.removeWatermark ? 3.2 : 2.0;
            var targetW = math.max(1, (widthPt * renderScale).round());
            var targetH = math.max(1, (heightPt * renderScale).round());
            final maxSide = math.max(targetW, targetH);
            if (maxSide > _maxRenderDimension) {
              final ratio = _maxRenderDimension / maxSide;
              targetW = math.max(1, (targetW * ratio).round());
              targetH = math.max(1, (targetH * ratio).round());
            }

            final rendered = await page.render(
              width: targetW.toDouble(),
              height: targetH.toDouble(),
              format: pdfx.PdfPageImageFormat.jpeg,
              backgroundColor: '#FFFFFF',
            );
            if (rendered == null || rendered.bytes.isEmpty) {
              throw StateError('Failed to render PDF page $pNum.');
            }
            renderedBytes = rendered.bytes;
          } finally {
            await page.close();
          }

          final paddedNum = pNum.toString().padLeft(4, '0');
          final pageExt = format == HeaderFooterOutputFormat.png ? 'png' : 'jpg';
          final diskFilePath = p.join(
            format == HeaderFooterOutputFormat.pdf
                ? workDir.path
                : stagingDir.path,
            'page_$paddedNum.$pageExt',
          );

          final pageBoxes = config.manualBlankBoxes
              .where((b) => b.pageNumber == null || b.pageNumber == pNum)
              .map((b) => b.normalized().toWireMap())
              .toList(growable: false);
          final hasPixelWork =
              isTarget &&
              ((shouldErase && (topFrac > 0.001 || bottomFrac > 0.001)) ||
                  (config.removeWatermark &&
                      config.watermarkStrength > 0.001) ||
                  pageBoxes.isNotEmpty);

          final rawRef = renderedBytes;
          renderedBytes = null; // Release reference cleanly before next page.

          await Isolate.run(
            () => _cleanAndWriteSinglePageToDiskSync(
              imageBytes: rawRef,
              outputPath: diskFilePath,
              asPng: format == HeaderFooterOutputFormat.png,
              applyCleaning: hasPixelWork,
              topFraction: shouldErase ? topFrac : 0.0,
              bottomFraction: shouldErase ? bottomFrac : 0.0,
              autoMatchBackground: config.autoMatchBackground,
              explicitColorValue: config.fillColorValue,
              removeWatermark: config.removeWatermark,
              watermarkStrength: config.watermarkStrength.clamp(0.0, 1.0),
              blankBoxes: pageBoxes,
            ),
          );

          pageDiskEntries.add(<String, Object>{
            'p': pNum,
            'path': diskFilePath,
            'w': widthPt,
            'h': heightPt,
            'target': isTarget,
          });
        }
      } finally {
        await doc.close();
      }

      if (format != HeaderFooterOutputFormat.pdf) {
        return HeaderFooterExportResult(
          outputImageFiles: pageDiskEntries
              .map(
                (e) => (
                  pageNumber: e['p']! as int,
                  file: File(e['path']! as String),
                ),
              )
              .toList(growable: false),
          stagingDirPath: stagingDir.path,
          totalPages: total,
          editedPagesCount: targetPages.length,
        );
      }

      onProgress?.call(total, total, 'Streaming PDF pages from disk...');
      final stagedPdfPath = p.join(stagingDir.path, 'raster_cleaned.pdf');
      await buildPdfFromDiskPages(
        pageEntries: pageDiskEntries,
        outputPdfPath: stagedPdfPath,
        config: config,
        totalPages: total,
      );

      return HeaderFooterExportResult(
        outputPdfFile: File(stagedPdfPath),
        stagingDirPath: stagingDir.path,
        totalPages: total,
        editedPagesCount: targetPages.length,
      );
    } finally {
      if (await workDir.exists()) {
        try {
          await workDir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  /// Processes picked gallery image file paths sequentially 1-at-a-time on disk
  /// without keeping decoded/cleaned buffers in RAM.
  Future<HeaderFooterExportResult> processImageFilesToDisk({
    required List<({String path, double widthPt, double heightPt})> imageInputs,
    required HeaderFooterEditorConfig config,
    required HeaderFooterOutputFormat format,
    Directory? workRootDir,
    void Function(int currentPage, int totalPages, String message)? onProgress,
  }) async {
    if (imageInputs.isEmpty) {
      throw ArgumentError('Pick at least one image first.');
    }

    final baseTemp = workRootDir ?? await getTemporaryDirectory();
    final runId = DateTime.now().microsecondsSinceEpoch;
    final workDir = Directory(p.join(baseTemp.path, 'docforge_hfi_work_$runId'));
    final stagingDir = Directory(
      p.join(baseTemp.path, 'docforge_hfi_stage_$runId'),
    );
    await workDir.create(recursive: true);
    await stagingDir.create(recursive: true);

    final total = imageInputs.length;
    final targetPages = resolveTargetPages(
      scopeMode: config.scopeMode,
      totalPages: total,
      currentPage: config.currentPage,
      customRangeExpression: config.customRangeExpression,
    );
    final shouldErase = config.mode != HeaderFooterActionMode.addOnly;
    final topFrac = config.topHeaderFraction.clamp(0.0, 0.25);
    final bottomFrac = config.bottomFooterFraction.clamp(0.0, 0.25);
    final pageDiskEntries = <Map<String, Object>>[];

    try {
      for (var i = 0; i < total; i++) {
        final pNum = i + 1;
        final item = imageInputs[i];
        final isTarget = targetPages.contains(pNum);
        onProgress?.call(pNum, total, 'Cleaning image $pNum of $total...');
        await Future<void>.delayed(Duration.zero);

        final paddedNum = pNum.toString().padLeft(4, '0');
        final pageExt = format == HeaderFooterOutputFormat.png ? 'png' : 'jpg';
        final diskFilePath = p.join(
          format == HeaderFooterOutputFormat.pdf
              ? workDir.path
              : stagingDir.path,
          'page_$paddedNum.$pageExt',
        );

        final pageBoxes = config.manualBlankBoxes
            .where((b) => b.pageNumber == null || b.pageNumber == pNum)
            .map((b) => b.normalized().toWireMap())
            .toList(growable: false);
        final hasPixelWork =
            isTarget &&
            ((shouldErase && (topFrac > 0.001 || bottomFrac > 0.001)) ||
                (config.removeWatermark && config.watermarkStrength > 0.001) ||
                pageBoxes.isNotEmpty);

        await Isolate.run(() async {
          final bytes = File(item.path).readAsBytesSync();
          await _cleanAndWriteSinglePageToDiskSync(
            imageBytes: bytes,
            outputPath: diskFilePath,
            asPng: format == HeaderFooterOutputFormat.png,
            applyCleaning: hasPixelWork,
            topFraction: shouldErase ? topFrac : 0.0,
            bottomFraction: shouldErase ? bottomFrac : 0.0,
            autoMatchBackground: config.autoMatchBackground,
            explicitColorValue: config.fillColorValue,
            removeWatermark: config.removeWatermark,
            watermarkStrength: config.watermarkStrength.clamp(0.0, 1.0),
            blankBoxes: pageBoxes,
          );
        });

        pageDiskEntries.add(<String, Object>{
          'p': pNum,
          'path': diskFilePath,
          'w': item.widthPt,
          'h': item.heightPt,
          'target': isTarget,
        });
      }

      if (format != HeaderFooterOutputFormat.pdf) {
        return HeaderFooterExportResult(
          outputImageFiles: pageDiskEntries
              .map(
                (e) => (
                  pageNumber: e['p']! as int,
                  file: File(e['path']! as String),
                ),
              )
              .toList(growable: false),
          stagingDirPath: stagingDir.path,
          totalPages: total,
          editedPagesCount: targetPages.length,
        );
      }

      onProgress?.call(total, total, 'Streaming PDF pages from disk...');
      final stagedPdfPath = p.join(stagingDir.path, 'images_cleaned.pdf');
      await buildPdfFromDiskPages(
        pageEntries: pageDiskEntries,
        outputPdfPath: stagedPdfPath,
        config: config,
        totalPages: total,
      );

      return HeaderFooterExportResult(
        outputPdfFile: File(stagedPdfPath),
        stagingDirPath: stagingDir.path,
        totalPages: total,
        editedPagesCount: targetPages.length,
      );
    } finally {
      if (await workDir.exists()) {
        try {
          await workDir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  /// Reads pre-cleaned disk `page_XXXX.jpg` files one at a time inside
  /// `Isolate.run()` and streams the composed PDF via `IOSink` to [outputPdfPath].
  Future<void> buildPdfFromDiskPages({
    required List<Map<String, Object>> pageEntries,
    required String outputPdfPath,
    required HeaderFooterEditorConfig config,
    required int totalPages,
  }) async {
    await Isolate.run(
      () => _buildPdfFromDiskPagesToFileSync(
        pageEntries: pageEntries,
        outputPdfPath: outputPdfPath,
        shouldStamp: config.mode != HeaderFooterActionMode.removeOnly,
        topFrac: config.topHeaderFraction.clamp(0.0, 0.25),
        bottomFrac: config.bottomFooterFraction.clamp(0.0, 0.25),
        headerText: config.headerText,
        footerText: config.footerText,
        alignmentIndex: config.alignment.index,
        fontSize: config.fontSize.clamp(7.0, 32.0),
        isBold: config.isBold,
        textColorValue: config.textColorValue,
        totalPages: totalPages,
      ),
    );
  }

  /// Edits a local multi-page PDF sequentially (OOM-safe `page.close()` per page)
  /// and exports either a permanently flattened PDF or JPG/PNG images.
  Future<HeaderFooterExportResult> processPdf({
    required String pdfPath,
    required HeaderFooterEditorConfig config,
    required HeaderFooterOutputFormat format,
    void Function(int currentPage, int totalPages, String message)? onProgress,
  }) async {
    await PdfErrorHelper.validatePdfFile(pdfPath);

    final pdfx.PdfDocument doc;
    try {
      doc = await pdfx.PdfDocument.openFile(pdfPath);
    } catch (e) {
      throw StateError(PdfErrorHelper.friendlyMessage(e));
    }

    final pages = <EditableMarginPage>[];
    try {
      final total = doc.pagesCount;
      for (var pNum = 1; pNum <= total; pNum++) {
        onProgress?.call(pNum, total, 'Rendering PDF page $pNum of $total...');
        await Future<void>.delayed(Duration.zero);

        final page = await doc.getPage(pNum);
        try {
          final widthPt = page.width > 0 ? page.width : PdfPageFormat.a4.width;
          final heightPt =
              page.height > 0 ? page.height : PdfPageFormat.a4.height;

          final renderScale = config.removeWatermark ? 3.2 : 2.0;
          var targetW = math.max(1, (widthPt * renderScale).round());
          var targetH = math.max(1, (heightPt * renderScale).round());
          final maxSide = math.max(targetW, targetH);
          if (maxSide > _maxRenderDimension) {
            final ratio = _maxRenderDimension / maxSide;
            targetW = math.max(1, (targetW * ratio).round());
            targetH = math.max(1, (targetH * ratio).round());
          }

          final rendered = await page.render(
            width: targetW.toDouble(),
            height: targetH.toDouble(),
            format: pdfx.PdfPageImageFormat.jpeg,
            backgroundColor: '#FFFFFF',
          );
          if (rendered == null || rendered.bytes.isEmpty) {
            throw StateError('Failed to render PDF page $pNum.');
          }
          pages.add(
            EditableMarginPage(
              pageNumber: pNum,
              imageBytes: rendered.bytes,
              widthPt: widthPt,
              heightPt: heightPt,
            ),
          );
        } finally {
          await page.close();
        }
      }
    } finally {
      await doc.close();
    }

    return processEditablePages(
      pages: pages,
      config: config,
      format: format,
      onProgress: onProgress,
    );
  }

  /// Processes in-memory images or rendered PDF pages cleanly, permanently
  /// erasing removed zones inside pixels before optional custom stamping and
  /// `printing` raster flattening.
  Future<HeaderFooterExportResult> processEditablePages({
    required List<EditableMarginPage> pages,
    required HeaderFooterEditorConfig config,
    required HeaderFooterOutputFormat format,
    void Function(int currentPage, int totalPages, String message)? onProgress,
  }) async {
    if (pages.isEmpty) {
      throw ArgumentError('Select a PDF or at least one image first.');
    }

    final totalPages = pages.length;
    final targetPages = resolveTargetPages(
      scopeMode: config.scopeMode,
      totalPages: totalPages,
      currentPage: config.currentPage,
      customRangeExpression: config.customRangeExpression,
    );

    final shouldErase = config.mode != HeaderFooterActionMode.addOnly;
    final shouldStamp = config.mode != HeaderFooterActionMode.removeOnly;
    final topFrac = config.topHeaderFraction.clamp(0.0, 0.25);
    final bottomFrac = config.bottomFooterFraction.clamp(0.0, 0.25);

    final prepared = <({EditableMarginPage page, int fillColor, bool isTarget})>[];

    for (var i = 0; i < totalPages; i++) {
      final page = pages[i];
      final isTarget = targetPages.contains(page.pageNumber);
      onProgress?.call(
        i + 1,
        totalPages,
        isTarget
            ? 'Applying margin edits to page ${page.pageNumber} of $totalPages...'
            : 'Keeping page ${page.pageNumber} unchanged...',
      );
      await Future<void>.delayed(Duration.zero);

      var processedBytes = page.imageBytes;
      var fillColor = config.fillColorValue;
      final pageBoxes = config.manualBlankBoxes
          .where((b) => b.pageNumber == null || b.pageNumber == page.pageNumber)
          .map((b) => b.normalized().toWireMap())
          .toList(growable: false);
      final hasPixelWork =
          isTarget &&
          ((shouldErase && (topFrac > 0.001 || bottomFrac > 0.001)) ||
              (config.removeWatermark && config.watermarkStrength > 0.001) ||
              pageBoxes.isNotEmpty);

      if (hasPixelWork) {
        final effTop = shouldErase ? topFrac : 0.0;
        final effBottom = shouldErase ? bottomFrac : 0.0;
        final result = await Isolate.run(
          () => _cleanPageImageSync(
            imageBytes: page.imageBytes,
            topFraction: effTop,
            bottomFraction: effBottom,
            autoMatchBackground: config.autoMatchBackground,
            explicitColorValue: config.fillColorValue,
            removeWatermark: config.removeWatermark,
            watermarkStrength: config.watermarkStrength.clamp(0.0, 1.0),
            blankBoxes: pageBoxes,
          ),
        );
        processedBytes = result.bytes;
        fillColor = result.usedColorValue;
      }

      prepared.add((
        page: EditableMarginPage(
          pageNumber: page.pageNumber,
          imageBytes: processedBytes,
          widthPt: page.widthPt,
          heightPt: page.heightPt,
        ),
        fillColor: fillColor,
        isTarget: isTarget,
      ));
    }

    onProgress?.call(totalPages, totalPages, 'Finalizing output document...');

    // Build vector-composed PDF over the already pixel-erased pages.
    final composedDoc = pw.Document(
      title: 'DocForge Header Footer Edited',
      creator: 'DocForge Offline',
    );

    for (final entry in prepared) {
      final page = entry.page;
      final pageW = math.max(100.0, page.widthPt);
      final pageH = math.max(100.0, page.heightPt);
      final memImg = pw.MemoryImage(page.imageBytes);

      final headerStr = (entry.isTarget && shouldStamp && topFrac > 0.001)
          ? formatMarginTokens(
              config.headerText,
              pageNumber: page.pageNumber,
              totalPages: totalPages,
            )
          : '';
      final footerStr = (entry.isTarget && shouldStamp && bottomFrac > 0.001)
          ? formatMarginTokens(
              config.footerText,
              pageNumber: page.pageNumber,
              totalPages: totalPages,
            )
          : '';

      final pwAlign = switch (config.alignment) {
        HeaderFooterAlignment.left => pw.Alignment.centerLeft,
        HeaderFooterAlignment.center => pw.Alignment.center,
        HeaderFooterAlignment.right => pw.Alignment.centerRight,
      };
      final pwTextAlign = switch (config.alignment) {
        HeaderFooterAlignment.left => pw.TextAlign.left,
        HeaderFooterAlignment.center => pw.TextAlign.center,
        HeaderFooterAlignment.right => pw.TextAlign.right,
      };
      final textStyle = pw.TextStyle(
        fontSize: config.fontSize.clamp(7.0, 32.0),
        fontWeight: config.isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
        color: PdfColor.fromInt(config.textColorValue),
      );

      composedDoc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat(pageW, pageH),
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.SizedBox(
            width: pageW,
            height: pageH,
            child: pw.Stack(
              children: [
                pw.Positioned.fill(
                  child: pw.Image(memImg, fit: pw.BoxFit.fill),
                ),
                if (headerStr.isNotEmpty)
                  pw.Positioned(
                    left: 20,
                    right: 20,
                    top: 4,
                    child: pw.SizedBox(
                      height: math.max(16.0, pageH * topFrac - 8),
                      child: pw.Align(
                        alignment: pwAlign,
                        child: pw.Text(
                          _asciiSafe(headerStr),
                          textAlign: pwTextAlign,
                          style: textStyle,
                        ),
                      ),
                    ),
                  ),
                if (footerStr.isNotEmpty)
                  pw.Positioned(
                    left: 20,
                    right: 20,
                    bottom: 4,
                    child: pw.SizedBox(
                      height: math.max(16.0, pageH * bottomFrac - 8),
                      child: pw.Align(
                        alignment: pwAlign,
                        child: pw.Text(
                          _asciiSafe(footerStr),
                          textAlign: pwTextAlign,
                          style: textStyle,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    final composedPdfBytes = Uint8List.fromList(await composedDoc.save());

    final cleanedList = prepared.map((e) => e.page).toList(growable: false);

    // Rasterize output via `printing` so both PDF & image exports are cleanly
    // flattened on device, with safe fallback to pixel-erased composition in VM tests.
    if (format == HeaderFooterOutputFormat.pdf) {
      final flattenedPdf = await _flattenPdfViaPrintingIfAvailable(
        composedPdfBytes,
        pages: cleanedList,
      );
      return HeaderFooterExportResult(
        pdfBytes: flattenedPdf,
        cleanedPages: cleanedList,
        totalPages: totalPages,
        editedPagesCount: targetPages.length,
      );
    }

    final rasterizedImages = await _rasterizeOutputImages(
      composedPdfBytes,
      fallbackPages: cleanedList,
      asPng: format == HeaderFooterOutputFormat.png,
    );

    return HeaderFooterExportResult(
      imagePages: rasterizedImages,
      cleanedPages: cleanedList,
      totalPages: totalPages,
      editedPagesCount: targetPages.length,
    );
  }

  static Future<bool> _canUsePrintingRaster() async {
    try {
      final info = await Printing.info().timeout(
        const Duration(milliseconds: 500),
      );
      return info.canRaster;
    } catch (_) {
      return false;
    }
  }

  static Future<Uint8List> _flattenPdfViaPrintingIfAvailable(
    Uint8List composedPdfBytes, {
    required List<EditableMarginPage> pages,
  }) async {
    if (!await _canUsePrintingRaster()) {
      return composedPdfBytes;
    }
    try {
      final flatDoc = pw.Document(
        title: 'DocForge Flattened Header Footer PDF',
        creator: 'DocForge Offline',
      );
      var idx = 0;
      await for (final raster in Printing.raster(composedPdfBytes, dpi: 170)) {
        final pngBytes = await raster.toPng();
        final jpegBytes = await Isolate.run(() {
          final decoded = img.decodeImage(pngBytes);
          if (decoded == null) return pngBytes;
          return Uint8List.fromList(img.encodeJpg(decoded, quality: 91));
        });
        final refPage = pages[math.min(idx, pages.length - 1)];
        final memImg = pw.MemoryImage(jpegBytes);
        flatDoc.addPage(
          pw.Page(
            pageFormat: PdfPageFormat(refPage.widthPt, refPage.heightPt),
            margin: pw.EdgeInsets.zero,
            build: (_) => pw.Positioned.fill(
              child: pw.Image(memImg, fit: pw.BoxFit.fill),
            ),
          ),
        );
        idx++;
      }
      if (idx == 0) return composedPdfBytes;
      return Uint8List.fromList(await flatDoc.save());
    } on MissingPluginException {
      return composedPdfBytes;
    } on UnimplementedError {
      return composedPdfBytes;
    } catch (_) {
      return composedPdfBytes;
    }
  }

  static Future<List<({int pageNumber, Uint8List bytes})>>
  _rasterizeOutputImages(
    Uint8List composedPdfBytes, {
    required List<EditableMarginPage> fallbackPages,
    required bool asPng,
  }) async {
    final out = <({int pageNumber, Uint8List bytes})>[];
    if (await _canUsePrintingRaster()) {
      try {
        var idx = 0;
        await for (final raster in Printing.raster(composedPdfBytes, dpi: 180)) {
          final pngBytes = await raster.toPng();
          final encoded = asPng
              ? pngBytes
              : await Isolate.run(() {
                  final decoded = img.decodeImage(pngBytes);
                  if (decoded == null) return pngBytes;
                  return Uint8List.fromList(img.encodeJpg(decoded, quality: 92));
                });
          out.add((pageNumber: idx + 1, bytes: encoded));
          idx++;
        }
        if (out.isNotEmpty) return out;
      } on MissingPluginException {
        // Fallback below uses directly pixel-erased images cleanly in tests.
      } on UnimplementedError {
        // Ignore unimplemented printing rasterizer in headless environments.
      }
    }

    for (final p in fallbackPages) {
      final encoded = await Isolate.run(() {
        final decoded = img.decodeImage(p.imageBytes);
        if (decoded == null) return p.imageBytes;
        return asPng
            ? Uint8List.fromList(img.encodePng(decoded))
            : Uint8List.fromList(img.encodeJpg(decoded, quality: 92));
      });
      out.add((pageNumber: p.pageNumber, bytes: encoded));
    }
    return out;
  }

  static String _asciiSafe(String raw) {
    final buf = StringBuffer();
    for (final rune in raw.runes) {
      if (rune == 0x0A ||
          (rune >= 0x20 && rune <= 0x7E) ||
          (rune >= 0xA0 && rune <= 0xFF)) {
        buf.writeCharCode(rune);
      } else {
        buf.write(' ');
      }
    }
    return buf.toString().trim();
  }
}

int _sampleBackgroundSync(Uint8List imageBytes) {
  final decoded = img.decodeImage(imageBytes);
  if (decoded == null) return 0xFFFFFFFF;
  final oriented = img.bakeOrientation(decoded);
  final w = oriented.width;
  final h = oriented.height;
  if (w < 4 || h < 4) return 0xFFFFFFFF;

  final rVals = <int>[];
  final gVals = <int>[];
  final bVals = <int>[];

  // Sample edge border rows just inside margins to find true paper tone.
  final sampleRows = <int>[
    (h * 0.02).round().clamp(0, h - 1),
    (h * 0.06).round().clamp(0, h - 1),
    (h * 0.94).round().clamp(0, h - 1),
    (h * 0.98).round().clamp(0, h - 1),
  ];

  final stepX = math.max(1, w ~/ 24);
  for (final y in sampleRows) {
    for (var x = stepX; x < w - stepX; x += stepX) {
      final px = oriented.getPixel(x, y);
      final luma = 0.299 * px.r + 0.587 * px.g + 0.114 * px.b;
      // Ignore dark header/footer text strokes while keeping cream/pastel paper tones
      if (luma >= 120) {
        rVals.add(px.r.toInt());
        gVals.add(px.g.toInt());
        bVals.add(px.b.toInt());
      }
    }
  }

  if (rVals.isEmpty) return 0xFFFFFFFF;
  rVals.sort();
  gVals.sort();
  bVals.sort();
  final mid = rVals.length ~/ 2;
  return (0xFF << 24) |
      ((rVals[mid] & 0xFF) << 16) |
      ((gVals[mid] & 0xFF) << 8) |
      (bVals[mid] & 0xFF);
}

({Uint8List bytes, int usedColorValue}) _cleanPageImageSync({
  required Uint8List imageBytes,
  required double topFraction,
  required double bottomFraction,
  required bool autoMatchBackground,
  required int explicitColorValue,
  required bool removeWatermark,
  required double watermarkStrength,
  required List<Map<String, Object?>> blankBoxes,
}) {
  final decoded = img.decodeImage(imageBytes);
  if (decoded == null) {
    throw StateError('Unable to decode page image for cleaning.');
  }
  final canvas = img.bakeOrientation(decoded);

  // 1. Smart Watermark Blanker (luminance + chroma threshold)
  if (removeWatermark && watermarkStrength > 0.001) {
    final s = watermarkStrength.clamp(0.0, 1.0);
    // Faint/medium grey watermarks (luma >= greyCutoff, low saturation) -> #FFFFFF
    final greyCutoff = (238.0 - 92.0 * s).round().clamp(120, 245);
    // Colored diagonal/center stamps (chroma > 26 & luma >= colorCutoff) -> #FFFFFF
    final colorCutoff = (205.0 - 95.0 * s).round().clamp(95, 220);
    // Slight dark ink crispness floor so question/answer Devanagari strokes remain black
    final darkFloor = (78.0 - 20.0 * s).round().clamp(45, 95);

    final w = canvas.width;
    final h = canvas.height;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final px = canvas.getPixel(x, y);
        final r = px.r.toInt();
        final g = px.g.toInt();
        final b = px.b.toInt();
        final maxC = math.max(r, math.max(g, b));
        final minC = math.min(r, math.min(g, b));
        final chroma = maxC - minC;
        final luma = (0.299 * r + 0.587 * g + 0.114 * b);

        final isGreyWatermark = chroma <= 26 && luma >= greyCutoff;
        final isColorWatermark =
            chroma > 26 && (luma >= colorCutoff || (s >= 0.35 && maxC >= colorCutoff + 20 && minC >= 70));

        if (isGreyWatermark || isColorWatermark) {
          canvas.setPixelRgb(x, y, 255, 255, 255);
        } else if (luma <= darkFloor && chroma <= 32) {
          // Reinforce dark body ink slightly against anti-aliased haloing
          final boosted = math.max(0, (luma * 0.85).round());
          canvas.setPixelRgb(x, y, boosted, boosted, boosted);
        }
      }
    }
  }

  final usedColor = removeWatermark
      ? 0xFFFFFFFF
      : (autoMatchBackground
            ? _sampleBackgroundSync(imageBytes)
            : explicitColorValue);

  final fr = (usedColor >> 16) & 0xFF;
  final fg = (usedColor >> 8) & 0xFF;
  final fb = usedColor & 0xFF;
  final fillColor = img.ColorRgb8(fr, fg, fb);

  // 2. Top Header Margin Erase
  final topH = (canvas.height * topFraction).round();
  if (topH > 0) {
    img.fillRect(
      canvas,
      x1: 0,
      y1: 0,
      x2: canvas.width - 1,
      y2: math.min(canvas.height - 1, topH),
      color: fillColor,
    );
  }

  // 3. Bottom Footer Margin Erase
  final bottomH = (canvas.height * bottomFraction).round();
  if (bottomH > 0) {
    final startY = math.max(0, canvas.height - bottomH);
    img.fillRect(
      canvas,
      x1: 0,
      y1: startY,
      x2: canvas.width - 1,
      y2: canvas.height - 1,
      color: fillColor,
    );
  }

  // 4. Custom Manual Blank Boxes (whiteout rectangles for logos/stamps)
  if (blankBoxes.isNotEmpty) {
    final boxColor = img.ColorRgb8(255, 255, 255);
    for (final box in blankBoxes) {
      final l = ((box['l'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0);
      final t = ((box['t'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0);
      final r = ((box['r'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0);
      final b = ((box['b'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0);
      final x1 = (math.min(l, r) * (canvas.width - 1)).round().clamp(
        0,
        canvas.width - 1,
      );
      final y1 = (math.min(t, b) * (canvas.height - 1)).round().clamp(
        0,
        canvas.height - 1,
      );
      final x2 = (math.max(l, r) * (canvas.width - 1)).round().clamp(
        0,
        canvas.width - 1,
      );
      final y2 = (math.max(t, b) * (canvas.height - 1)).round().clamp(
        0,
        canvas.height - 1,
      );
      if (x2 > x1 && y2 > y1) {
        img.fillRect(canvas, x1: x1, y1: y1, x2: x2, y2: y2, color: boxColor);
      }
    }
  }

  return (
    bytes: Uint8List.fromList(img.encodeJpg(canvas, quality: 92)),
    usedColorValue: usedColor,
  );
}

Future<void> _writeBytesChunkedToFile(
  List<int> bytes,
  String outputPath,
) async {
  final file = File(outputPath);
  if (!await file.parent.exists()) {
    await file.parent.create(recursive: true);
  }
  final sink = file.openWrite();
  try {
    const chunkSize = 262144; // 256 KB stream chunks
    for (var offset = 0; offset < bytes.length; offset += chunkSize) {
      final end = math.min(offset + chunkSize, bytes.length);
      sink.add(bytes.sublist(offset, end));
    }
    await sink.flush();
  } finally {
    await sink.close();
  }
}

Future<({int totalPages, int editedCount})> _editVectorPdfInPlaceToFileSync({
  required String inputPdfPath,
  required String outputPdfPath,
  required int modeIndex,
  required double topFrac,
  required double bottomFrac,
  required int fillColorValue,
  required String headerText,
  required String footerText,
  required int alignmentIndex,
  required double fontSize,
  required bool isBold,
  required int textColorValue,
  required int scopeIndex,
  required int currentPage,
  required String customRangeExpression,
  required List<Map<String, Object?>> blankBoxes,
}) async {
  final rawBytes = File(inputPdfPath).readAsBytesSync();
  final doc = sf.PdfDocument(inputBytes: rawBytes);
  try {
    final total = doc.pages.count;
    final mode = HeaderFooterActionMode.values[modeIndex];
    final scope = PageScopeMode.values[scopeIndex];
    final alignment = HeaderFooterAlignment.values[alignmentIndex];

    final targetPages = HeaderFooterEditorService.resolveTargetPages(
      scopeMode: scope,
      totalPages: total,
      currentPage: currentPage,
      customRangeExpression: customRangeExpression,
    );

    final shouldErase = mode != HeaderFooterActionMode.addOnly;
    final shouldStamp = mode != HeaderFooterActionMode.removeOnly;

    final fr = (fillColorValue >> 16) & 0xFF;
    final fg = (fillColorValue >> 8) & 0xFF;
    final fb = fillColorValue & 0xFF;
    final fillBrush = sf.PdfSolidBrush(sf.PdfColor(fr, fg, fb));

    final tr = (textColorValue >> 16) & 0xFF;
    final tg = (textColorValue >> 8) & 0xFF;
    final tb = textColorValue & 0xFF;
    final textBrush = sf.PdfSolidBrush(sf.PdfColor(tr, tg, tb));

    final font = sf.PdfStandardFont(
      sf.PdfFontFamily.helvetica,
      fontSize,
      style: isBold ? sf.PdfFontStyle.bold : sf.PdfFontStyle.regular,
    );
    final strFormat = sf.PdfStringFormat(
      alignment: switch (alignment) {
        HeaderFooterAlignment.left => sf.PdfTextAlignment.left,
        HeaderFooterAlignment.center => sf.PdfTextAlignment.center,
        HeaderFooterAlignment.right => sf.PdfTextAlignment.right,
      },
      lineAlignment: sf.PdfVerticalAlignment.middle,
    );

    for (var i = 0; i < total; i++) {
      final pNum = i + 1;
      if (!targetPages.contains(pNum)) continue;

      final page = doc.pages[i];
      final size = page.getClientSize();
      final w = size.width;
      final h = size.height;

      if (shouldErase) {
        if (topFrac > 0.001) {
          page.graphics.drawRectangle(
            brush: fillBrush,
            bounds: ui.Rect.fromLTWH(0, 0, w, h * topFrac),
          );
        }
        if (bottomFrac > 0.001) {
          final bottomH = h * bottomFrac;
          page.graphics.drawRectangle(
            brush: fillBrush,
            bounds: ui.Rect.fromLTWH(0, h - bottomH, w, bottomH),
          );
        }
      }

      for (final box in blankBoxes) {
        final boxPage = box['p'] as int?;
        if (boxPage != null && boxPage != pNum) continue;
        final l = ((box['l'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0);
        final t = ((box['t'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0);
        final r = ((box['r'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0);
        final b = ((box['b'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0);
        final bw = math.max(0.0, (r - l) * w);
        final bh = math.max(0.0, (b - t) * h);
        if (bw > 0.5 && bh > 0.5) {
          page.graphics.drawRectangle(
            brush: sf.PdfSolidBrush(sf.PdfColor(255, 255, 255)),
            bounds: ui.Rect.fromLTWH(l * w, t * h, bw, bh),
          );
        }
      }

      if (shouldStamp) {
        final hdr = HeaderFooterEditorService.formatMarginTokens(
          headerText,
          pageNumber: pNum,
          totalPages: total,
        );
        if (hdr.isNotEmpty && topFrac > 0.001) {
          page.graphics.drawString(
            HeaderFooterEditorService._asciiSafe(hdr),
            font,
            brush: textBrush,
            bounds: ui.Rect.fromLTWH(
              20,
              4,
              math.max(40.0, w - 40),
              math.max(16.0, h * topFrac - 8),
            ),
            format: strFormat,
          );
        }

        final ftr = HeaderFooterEditorService.formatMarginTokens(
          footerText,
          pageNumber: pNum,
          totalPages: total,
        );
        if (ftr.isNotEmpty && bottomFrac > 0.001) {
          final boxH = math.max(16.0, h * bottomFrac - 8);
          page.graphics.drawString(
            HeaderFooterEditorService._asciiSafe(ftr),
            font,
            brush: textBrush,
            bounds: ui.Rect.fromLTWH(
              20,
              math.max(0.0, h - boxH - 4),
              math.max(40.0, w - 40),
              boxH,
            ),
            format: strFormat,
          );
        }
      }
    }

    final savedBytes = doc.saveSync();
    await _writeBytesChunkedToFile(savedBytes, outputPdfPath);
    return (totalPages: total, editedCount: targetPages.length);
  } finally {
    doc.dispose();
  }
}

Future<void> _cleanAndWriteSinglePageToDiskSync({
  required Uint8List imageBytes,
  required String outputPath,
  required bool asPng,
  required bool applyCleaning,
  required double topFraction,
  required double bottomFraction,
  required bool autoMatchBackground,
  required int explicitColorValue,
  required bool removeWatermark,
  required double watermarkStrength,
  required List<Map<String, Object?>> blankBoxes,
}) async {
  Uint8List outBytes;
  if (applyCleaning) {
    final res = _cleanPageImageSync(
      imageBytes: imageBytes,
      topFraction: topFraction,
      bottomFraction: bottomFraction,
      autoMatchBackground: autoMatchBackground,
      explicitColorValue: explicitColorValue,
      removeWatermark: removeWatermark,
      watermarkStrength: watermarkStrength,
      blankBoxes: blankBoxes,
    );
    if (asPng) {
      final decoded = img.decodeImage(res.bytes);
      outBytes = decoded == null
          ? res.bytes
          : Uint8List.fromList(img.encodePng(decoded));
    } else {
      outBytes = res.bytes;
    }
  } else if (asPng) {
    final decoded = img.decodeImage(imageBytes);
    outBytes = decoded == null
        ? imageBytes
        : Uint8List.fromList(img.encodePng(decoded));
  } else {
    outBytes = imageBytes;
  }

  await _writeBytesChunkedToFile(outBytes, outputPath);
}

Future<void> _buildPdfFromDiskPagesToFileSync({
  required List<Map<String, Object>> pageEntries,
  required String outputPdfPath,
  required bool shouldStamp,
  required double topFrac,
  required double bottomFrac,
  required String headerText,
  required String footerText,
  required int alignmentIndex,
  required double fontSize,
  required bool isBold,
  required int textColorValue,
  required int totalPages,
}) async {
  final alignment = HeaderFooterAlignment.values[alignmentIndex];
  final pwAlign = switch (alignment) {
    HeaderFooterAlignment.left => pw.Alignment.centerLeft,
    HeaderFooterAlignment.center => pw.Alignment.center,
    HeaderFooterAlignment.right => pw.Alignment.centerRight,
  };
  final pwTextAlign = switch (alignment) {
    HeaderFooterAlignment.left => pw.TextAlign.left,
    HeaderFooterAlignment.center => pw.TextAlign.center,
    HeaderFooterAlignment.right => pw.TextAlign.right,
  };
  final textStyle = pw.TextStyle(
    fontSize: fontSize,
    fontWeight: isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
    color: PdfColor.fromInt(textColorValue),
  );

  final doc = pw.Document(
    title: 'DocForge Header Footer Edited',
    creator: 'DocForge Offline',
  );

  for (final entry in pageEntries) {
    final pNum = entry['p']! as int;
    final path = entry['path']! as String;
    final pageW = math.max(100.0, (entry['w']! as num).toDouble());
    final pageH = math.max(100.0, (entry['h']! as num).toDouble());
    final isTarget = entry['target']! as bool;

    // Read 1 JPEG page from disk inside the isolate loop.
    final imgBytes = File(path).readAsBytesSync();
    final memImg = pw.MemoryImage(imgBytes);

    final headerStr = (isTarget && shouldStamp && topFrac > 0.001)
        ? HeaderFooterEditorService.formatMarginTokens(
            headerText,
            pageNumber: pNum,
            totalPages: totalPages,
          )
        : '';
    final footerStr = (isTarget && shouldStamp && bottomFrac > 0.001)
        ? HeaderFooterEditorService.formatMarginTokens(
            footerText,
            pageNumber: pNum,
            totalPages: totalPages,
          )
        : '';

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat(pageW, pageH),
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.SizedBox(
          width: pageW,
          height: pageH,
          child: pw.Stack(
            children: [
              pw.Positioned.fill(
                child: pw.Image(memImg, fit: pw.BoxFit.fill),
              ),
              if (headerStr.isNotEmpty)
                pw.Positioned(
                  left: 20,
                  right: 20,
                  top: 4,
                  child: pw.SizedBox(
                    height: math.max(16.0, pageH * topFrac - 8),
                    child: pw.Align(
                      alignment: pwAlign,
                      child: pw.Text(
                        HeaderFooterEditorService._asciiSafe(headerStr),
                        textAlign: pwTextAlign,
                        style: textStyle,
                      ),
                    ),
                  ),
                ),
              if (footerStr.isNotEmpty)
                pw.Positioned(
                  left: 20,
                  right: 20,
                  bottom: 4,
                  child: pw.SizedBox(
                    height: math.max(16.0, pageH * bottomFrac - 8),
                    child: pw.Align(
                      alignment: pwAlign,
                      child: pw.Text(
                        HeaderFooterEditorService._asciiSafe(footerStr),
                        textAlign: pwTextAlign,
                        style: textStyle,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  final outBytes = await doc.save();
  await _writeBytesChunkedToFile(outBytes, outputPdfPath);
}

final headerFooterEditorServiceProvider = Provider<HeaderFooterEditorService>(
  (ref) => HeaderFooterEditorService(),
);
