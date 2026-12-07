import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfx/pdfx.dart' as pdfx;
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import '../../../core/utils/pdf_error_helper.dart';
import '../../header_footer_editor/services/header_footer_editor_service.dart';
import 'docx_builder.dart';

/// Column layout reconstruction strategy for Word export.
enum WordColumnMode {
  singleColumn('Single Column'),
  twoColumnExam('2-Column Exam Paper');

  const WordColumnMode(this.label);
  final String label;
}

/// Text extraction engine for Hindi & English PDFs.
enum WordExtractionEngine {
  auto('Auto (Smart Detect)'),
  digitalUnicode('Digital Unicode (Fast)'),
  devanagariOcr('Devanagari OCR (Scan/KrutiDev)');

  const WordExtractionEngine(this.label);
  final String label;
}

/// Positioned text line extracted from a PDF page or OCR image.
class WordLineElement {
  const WordLineElement({
    required this.text,
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });

  final String text;
  final double left;
  final double top;
  final double width;
  final double height;

  double get right => left + width;
  double get centerY => top + height * 0.5;
}

/// All extracted lines for a single page (Digital or OCR).
class WordPageExtraction {
  const WordPageExtraction({
    required this.pageNumber,
    required this.pageWidth,
    required this.pageHeight,
    required this.lines,
    required this.usedOcr,
  });

  final int pageNumber;
  final double pageWidth;
  final double pageHeight;
  final List<WordLineElement> lines;
  final bool usedOcr;
}

/// One visual run/column segment inside a reconstructed Word paragraph.
class WordRowSegment {
  const WordRowSegment({
    required this.text,
    required this.relativeLeft,
    this.isBold = false,
  });

  final String text;

  /// Fractional X position (`0.0 .. 1.0`) used to compute OOXML tab stops.
  final double relativeLeft;
  final bool isBold;
}

/// Reconstructed Word paragraph preserving Y reading order and MCQ tab stops.
class ReconstructedWordParagraph {
  const ReconstructedWordParagraph({
    required this.segments,
    required this.isBoldParagraph,
    required this.columnIndex,
  });

  final List<WordRowSegment> segments;
  final bool isBoldParagraph;
  final int columnIndex;

  String get plainText => segments.map((s) => s.text).join('\t');
}

/// Configuration options for PDF to MS Word (`.docx`) conversion.
class PdfToWordConfig {
  const PdfToWordConfig({
    this.columnMode = WordColumnMode.singleColumn,
    this.engine = WordExtractionEngine.auto,
    this.ignoreHeaderFooter = true,
    this.topIgnoreFraction = 0.07,
    this.bottomIgnoreFraction = 0.07,
    this.insertPageBreaks = true,
    this.cleanWatermarkBeforeOcr = false,
    this.watermarkStrength = 0.55,
    this.yTolerancePx = 6.0,
    this.primaryFontName = 'Noto Sans Devanagari',
    this.complexScriptFontName = 'Mangal',
    this.fontSizeHalfPoints = DocxBuilder.compactFontSizeHalfPoints,
    this.marginTwips = DocxBuilder.narrowMarginTwips,
    this.lineSpacing240ths = DocxBuilder.compactLineSpacing,
    this.paragraphAfterTwips = DocxBuilder.compactAfterTwips,
    this.twoColumnPrintLayout = false,
    this.smartParagraphReflow = true,
    this.compactMcqRows = true,
    this.manualBlankBoxes = const <ManualBlankBox>[],
  });

  final WordColumnMode columnMode;
  final WordExtractionEngine engine;
  final bool ignoreHeaderFooter;
  final double topIgnoreFraction;
  final double bottomIgnoreFraction;
  final bool insertPageBreaks;
  final bool cleanWatermarkBeforeOcr;
  final double watermarkStrength;
  final double yTolerancePx;
  final String primaryFontName;
  final String complexScriptFontName;

  /// Body font size in half-points (`21` = 10.5pt compact print default).
  final int fontSizeHalfPoints;

  /// Page margins in twips / dxa (`576` = 0.4 in narrow print margins).
  final int marginTwips;

  /// Line spacing in 240ths of a line (`259` = 1.08x compact line height).
  final int lineSpacing240ths;

  /// Paragraph space after in twips (`60` = 3pt).
  final int paragraphAfterTwips;

  /// Writes `<w:cols w:num="2" w:space="360"/>` in `<w:sectPr>` to save ~40% paper.
  final bool twoColumnPrintLayout;

  /// Unwraps broken PDF lines into continuous flowing paragraphs per question/script.
  final bool smartParagraphReflow;

  /// Packs 4 short `(a)... (b)... (c)... (d)...` options (<18 chars) on 1 tab row.
  final bool compactMcqRows;
  final List<ManualBlankBox> manualBlankBoxes;
}

/// Final generated `.docx` output (disk-backed [outputDocxFile] or small test
/// [docxBytes]) and conversion diagnostics.
class PdfToWordResult {
  const PdfToWordResult({
    this.docxBytes,
    this.outputDocxFile,
    this.stagingDirPath,
    required this.pageCount,
    required this.paragraphCount,
    required this.ocrPageCount,
    required this.digitalPageCount,
    required this.boldQuestionCount,
    required this.previewText,
  });

  final Uint8List? docxBytes;

  /// Staged `.docx` file written cleanly via `IOSink` + `ZipFileEncoder`.
  final File? outputDocxFile;
  final String? stagingDirPath;
  final int pageCount;
  final int paragraphCount;
  final int ocrPageCount;
  final int digitalPageCount;
  final int boldQuestionCount;
  final String previewText;

  Future<Uint8List> readDocxBytes() async {
    if (docxBytes != null) return docxBytes!;
    if (outputDocxFile != null && await outputDocxFile!.exists()) {
      return outputDocxFile!.readAsBytes();
    }
    throw StateError('No .docx output available.');
  }
}

typedef WordOcrRecognizer =
    Future<List<WordLineElement>> Function(File uprightImageFile);

/// 100% Offline Exact Layout-Preserving PDF to MS Word (`.docx`) Converter
/// engineered for Hindi (Devanagari) & English exam papers and documents.
class PdfToWordService {
  PdfToWordService({WordOcrRecognizer? ocrRecognizer})
    : _ocrRecognizer = ocrRecognizer ?? _defaultDevanagariOcr;

  static const int _maxOcrDimension = 2480;
  static const int _digitalWindowSize = 15;

  final WordOcrRecognizer _ocrRecognizer;

  static final RegExp _devanagariCharRegex = RegExp(r'[\u0900-\u097F]');
  static final RegExp _questionOrAnswerRegex = RegExp(
    r'^(?:प्रश्न|प्र\.|प्र०|उत्तर|उ\.|उ०|हल|व्याख्या|Q(?:\.|ue(?:stion)?)?|Ans(?:wer)?|Sol(?:ution)?|\d{1,3}(?:[\.\)\:\-]|(?=\s)))\s*',
    caseSensitive: false,
  );
  static final RegExp _mcqOptionMarkerRegex = RegExp(
    r'(?:^|\s)(\([A-Da-d1-4कखगघ]\)|[A-Da-d][\.\)])\s*',
  );
  static final RegExp _leadingOptionRegex = RegExp(
    r'^(?:\(([A-Da-d1-4कखगघ])\)|([A-Da-dकखगघ])[\.\)])\s*',
  );
  static final RegExp _latinCharRegex = RegExp(r'[A-Za-z]');
  static final RegExp _krutiDevPatternRegex = RegExp(
    r"(iz'u|mÙkj|Hkkjr|fdlh|;fn|[A-Za-z][';~^\\][A-Za-z])",
  );

  /// Zero-RAM page-by-page disk-streaming PDF to MS Word (`.docx`) converter.
  ///
  /// Processes 1 page at a time -> appends OOXML paragraphs directly to a
  /// temporary `document_body.xml` file via `IOSink` -> releases image/page
  /// buffers immediately -> assembles final `.docx` on disk inside
  /// `Isolate.run()` using `ZipFileEncoder` -> deletes temporary artifacts.
  Future<PdfToWordResult> convertPdfFile({
    required String pdfPath,
    required PdfToWordConfig config,
    Directory? workRootDir,
    void Function(int currentPage, int totalPages, String message)? onProgress,
  }) {
    return convertPdfToDisk(
      pdfPath: pdfPath,
      config: config,
      workRootDir: workRootDir,
      onProgress: onProgress,
    );
  }

  /// Streams a PDF file page-by-page into a staged `.docx` file on disk
  /// without accumulating extracted pages or ZIP buffers in RAM.
  Future<PdfToWordResult> convertPdfToDisk({
    required String pdfPath,
    required PdfToWordConfig config,
    Directory? workRootDir,
    void Function(int currentPage, int totalPages, String message)? onProgress,
  }) async {
    await PdfErrorHelper.validatePdfFile(pdfPath);

    final baseTemp = workRootDir ?? await getTemporaryDirectory();
    final runId = DateTime.now().microsecondsSinceEpoch;
    final workDir = Directory(p.join(baseTemp.path, 'docforge_p2w_work_$runId'));
    final stagingDir = Directory(
      p.join(baseTemp.path, 'docforge_p2w_stage_$runId'),
    );
    await workDir.create(recursive: true);
    await stagingDir.create(recursive: true);

    final bodyFile = File(p.join(workDir.path, 'document_body.xml'));
    IOSink? bodySink;
    pdfx.PdfDocument? lazyPdfxDoc;

    try {
      onProgress?.call(0, 1, 'Inspecting PDF pages...');
      final totalPages = config.engine == WordExtractionEngine.devanagariOcr
          ? await _getPdfPageCountSafe(pdfPath)
          : await Isolate.run(() => _getDigitalPdfPageCountSync(pdfPath));

      if (totalPages <= 0) {
        throw StateError('The selected PDF contains no pages.');
      }

      bodySink = bodyFile.openWrite(encoding: utf8);
      var totalParagraphs = 0;
      var ocrPages = 0;
      var digitalPages = 0;
      var boldQuestions = 0;
      final previewBuf = StringBuffer();

      Future<WordPageExtraction> ocrSinglePage(int pageNumber) async {
        lazyPdfxDoc ??= await pdfx.PdfDocument.openFile(pdfPath);
        final pdfPage = await lazyPdfxDoc!.getPage(pageNumber);
        Uint8List? renderedBytes;
        try {
          final wPt = pdfPage.width > 0 ? pdfPage.width : 595.0;
          final hPt = pdfPage.height > 0 ? pdfPage.height : 842.0;
          var targetW = math.max(1, (wPt * 2.8).round());
          var targetH = math.max(1, (hPt * 2.8).round());
          final maxSide = math.max(targetW, targetH);
          if (maxSide > _maxOcrDimension) {
            final ratio = _maxOcrDimension / maxSide;
            targetW = math.max(1, (targetW * ratio).round());
            targetH = math.max(1, (targetH * ratio).round());
          }
          final rendered = await pdfPage.render(
            width: targetW.toDouble(),
            height: targetH.toDouble(),
            format: pdfx.PdfPageImageFormat.jpeg,
            backgroundColor: '#FFFFFF',
          );
          if (rendered == null || rendered.bytes.isEmpty) {
            return WordPageExtraction(
              pageNumber: pageNumber,
              pageWidth: wPt,
              pageHeight: hPt,
              lines: const <WordLineElement>[],
              usedOcr: true,
            );
          }
          renderedBytes = rendered.bytes;
        } finally {
          await pdfPage.close();
        }

        final imgRef = renderedBytes;
        renderedBytes = null;
        final ocrRes = await _runOcrOnImageBytes(
          pageBytes: imgRef,
          workDir: workDir,
          pageNumber: pageNumber,
          applyWatermarkCleaner: config.cleanWatermarkBeforeOcr,
          watermarkStrength: config.watermarkStrength,
        );
        return WordPageExtraction(
          pageNumber: pageNumber,
          pageWidth: ocrRes.width,
          pageHeight: ocrRes.height,
          lines: ocrRes.lines,
          usedOcr: true,
        );
      }

      if (config.engine == WordExtractionEngine.devanagariOcr) {
        for (var pNum = 1; pNum <= totalPages; pNum++) {
          onProgress?.call(
            pNum,
            totalPages,
            'Devanagari OCR & streaming page $pNum of $totalPages...',
          );
          await Future<void>.delayed(Duration.zero);

          final pageData = await ocrSinglePage(pNum);
          final stats = _appendPageXmlToSink(
            sink: bodySink,
            page: pageData,
            config: config,
            isLastPage: pNum == totalPages,
            previewBuf: previewBuf,
          );
          totalParagraphs += stats.paragraphs;
          boldQuestions += stats.bolds;
          ocrPages++;
          if (pNum % 15 == 0) await bodySink.flush();
        }
      } else {
        for (
          var start = 1;
          start <= totalPages;
          start += _digitalWindowSize
        ) {
          final end = math.min(totalPages, start + _digitalWindowSize - 1);
          final window = await Isolate.run(
            () => _extractDigitalWindowSync(
              pdfPath: pdfPath,
              startPage: start,
              endPage: end,
            ),
          );

          for (final digitalPage in window) {
            final pNum = digitalPage.pageNumber;
            final needsOcr =
                config.engine == WordExtractionEngine.auto &&
                (digitalPage.lines.isEmpty ||
                    looksLikeLegacyHindiFontOrGarbled(digitalPage.lines));

            onProgress?.call(
              pNum,
              totalPages,
              needsOcr
                  ? 'Devanagari OCR on page $pNum of $totalPages...'
                  : 'Streaming page $pNum of $totalPages to .docx...',
            );
            await Future<void>.delayed(Duration.zero);

            final effectivePage = needsOcr
                ? await ocrSinglePage(pNum)
                : digitalPage;
            final stats = _appendPageXmlToSink(
              sink: bodySink,
              page: effectivePage,
              config: config,
              isLastPage: pNum == totalPages,
              previewBuf: previewBuf,
            );
            totalParagraphs += stats.paragraphs;
            boldQuestions += stats.bolds;
            if (effectivePage.usedOcr) {
              ocrPages++;
            } else {
              digitalPages++;
            }
            if (pNum % 15 == 0) await bodySink.flush();
          }
        }
      }

      await bodySink.flush();
      await bodySink.close();
      bodySink = null;

      await lazyPdfxDoc?.close();
      lazyPdfxDoc = null;

      onProgress?.call(
        totalPages,
        totalPages,
        'Packing .docx archive on disk...',
      );

      final stagedDocxPath = p.join(stagingDir.path, 'output.docx');
      await _finalizeStreamedBodyIntoDocx(
        workDir: workDir,
        bodyFile: bodyFile,
        outputDocxPath: stagedDocxPath,
        totalParagraphs: totalParagraphs,
        config: config,
      );

      return PdfToWordResult(
        outputDocxFile: File(stagedDocxPath),
        stagingDirPath: stagingDir.path,
        pageCount: totalPages,
        paragraphCount: totalParagraphs,
        ocrPageCount: ocrPages,
        digitalPageCount: digitalPages,
        boldQuestionCount: boldQuestions,
        previewText: previewBuf.toString().trim(),
      );
    } finally {
      try {
        await bodySink?.close();
      } catch (_) {}
      try {
        await lazyPdfxDoc?.close();
      } catch (_) {}
      if (await workDir.exists()) {
        try {
          await workDir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  /// Streams a list of already-cleaned disk image paths 1 page at a time via
  /// Devanagari OCR directly to `document_body.xml` and `ZipFileEncoder` `.docx`.
  Future<PdfToWordResult> convertCleanedPagePathsToDisk({
    required List<({int pageNumber, String imagePath})> cleanedPageFiles,
    required PdfToWordConfig config,
    Directory? workRootDir,
    void Function(int currentPage, int totalPages, String message)? onProgress,
  }) async {
    if (cleanedPageFiles.isEmpty) {
      throw ArgumentError('No cleaned pages available to convert to Word.');
    }

    final baseTemp = workRootDir ?? await getTemporaryDirectory();
    final runId = DateTime.now().microsecondsSinceEpoch;
    final workDir = Directory(p.join(baseTemp.path, 'docforge_p2wc_work_$runId'));
    final stagingDir = Directory(
      p.join(baseTemp.path, 'docforge_p2wc_stage_$runId'),
    );
    await workDir.create(recursive: true);
    await stagingDir.create(recursive: true);

    final bodyFile = File(p.join(workDir.path, 'document_body.xml'));
    IOSink? bodySink;

    try {
      bodySink = bodyFile.openWrite(encoding: utf8);
      final total = cleanedPageFiles.length;
      var totalParagraphs = 0;
      var boldQuestions = 0;
      final previewBuf = StringBuffer();

      for (var i = 0; i < total; i++) {
        final item = cleanedPageFiles[i];
        onProgress?.call(
          i + 1,
          total,
          'Running Devanagari OCR on cleaned page ${i + 1} of $total...',
        );
        await Future<void>.delayed(Duration.zero);

        final rawBytes = await File(item.imagePath).readAsBytes();
        final ocrResult = await _runOcrOnImageBytes(
          pageBytes: rawBytes,
          workDir: workDir,
          pageNumber: item.pageNumber,
          applyWatermarkCleaner: false,
          watermarkStrength: config.watermarkStrength,
        );

        final pageData = WordPageExtraction(
          pageNumber: item.pageNumber,
          pageWidth: ocrResult.width,
          pageHeight: ocrResult.height,
          lines: ocrResult.lines,
          usedOcr: true,
        );
        final stats = _appendPageXmlToSink(
          sink: bodySink,
          page: pageData,
          config: config,
          isLastPage: i == total - 1,
          previewBuf: previewBuf,
        );
        totalParagraphs += stats.paragraphs;
        boldQuestions += stats.bolds;
        if ((i + 1) % 10 == 0) await bodySink.flush();
      }

      await bodySink.flush();
      await bodySink.close();
      bodySink = null;

      final stagedDocxPath = p.join(stagingDir.path, 'cleaned_output.docx');
      await _finalizeStreamedBodyIntoDocx(
        workDir: workDir,
        bodyFile: bodyFile,
        outputDocxPath: stagedDocxPath,
        totalParagraphs: totalParagraphs,
        config: config,
      );

      return PdfToWordResult(
        outputDocxFile: File(stagedDocxPath),
        stagingDirPath: stagingDir.path,
        pageCount: total,
        paragraphCount: totalParagraphs,
        ocrPageCount: total,
        digitalPageCount: 0,
        boldQuestionCount: boldQuestions,
        previewText: previewBuf.toString().trim(),
      );
    } finally {
      try {
        await bodySink?.close();
      } catch (_) {}
      if (await workDir.exists()) {
        try {
          await workDir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  /// Converts already-cleaned in-memory [EditableMarginPage] objects via streamed
  /// `IOSink` + `ZipFileEncoder` directly to a staged disk `.docx` file.
  Future<PdfToWordResult> convertCleanedPages({
    required List<EditableMarginPage> cleanedPages,
    required PdfToWordConfig config,
    Directory? workRootDir,
    void Function(int currentPage, int totalPages, String message)? onProgress,
  }) async {
    if (cleanedPages.isEmpty) {
      throw ArgumentError('No cleaned pages available to convert to Word.');
    }

    final baseTemp = workRootDir ?? await getTemporaryDirectory();
    final runId = DateTime.now().microsecondsSinceEpoch;
    final workDir = Directory(p.join(baseTemp.path, 'docforge_p2wm_work_$runId'));
    final stagingDir = Directory(
      p.join(baseTemp.path, 'docforge_p2wm_stage_$runId'),
    );
    await workDir.create(recursive: true);
    await stagingDir.create(recursive: true);

    final bodyFile = File(p.join(workDir.path, 'document_body.xml'));
    IOSink? bodySink;

    try {
      bodySink = bodyFile.openWrite(encoding: utf8);
      var totalParagraphs = 0;
      var boldQuestions = 0;
      final previewBuf = StringBuffer();

      for (var i = 0; i < cleanedPages.length; i++) {
        final page = cleanedPages[i];
        onProgress?.call(
          i + 1,
          cleanedPages.length,
          'Running Devanagari OCR on cleaned page ${i + 1} of ${cleanedPages.length}...',
        );
        await Future<void>.delayed(Duration.zero);

        final ocrResult = await _runOcrOnImageBytes(
          pageBytes: page.imageBytes,
          workDir: workDir,
          pageNumber: page.pageNumber,
          applyWatermarkCleaner: false,
          watermarkStrength: config.watermarkStrength,
        );
        final extracted = WordPageExtraction(
          pageNumber: page.pageNumber,
          pageWidth: ocrResult.width,
          pageHeight: ocrResult.height,
          lines: ocrResult.lines,
          usedOcr: true,
        );
        final stats = _appendPageXmlToSink(
          sink: bodySink,
          page: extracted,
          config: config,
          isLastPage: i == cleanedPages.length - 1,
          previewBuf: previewBuf,
        );
        totalParagraphs += stats.paragraphs;
        boldQuestions += stats.bolds;
      }

      await bodySink.flush();
      await bodySink.close();
      bodySink = null;

      final stagedDocxPath = p.join(stagingDir.path, 'cleaned_output.docx');
      await _finalizeStreamedBodyIntoDocx(
        workDir: workDir,
        bodyFile: bodyFile,
        outputDocxPath: stagedDocxPath,
        totalParagraphs: totalParagraphs,
        config: config,
      );

      return PdfToWordResult(
        outputDocxFile: File(stagedDocxPath),
        stagingDirPath: stagingDir.path,
        pageCount: cleanedPages.length,
        paragraphCount: totalParagraphs,
        ocrPageCount: cleanedPages.length,
        digitalPageCount: 0,
        boldQuestionCount: boldQuestions,
        previewText: previewBuf.toString().trim(),
      );
    } finally {
      try {
        await bodySink?.close();
      } catch (_) {}
      if (await workDir.exists()) {
        try {
          await workDir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  /// Streams pre-extracted [pages] 1-at-a-time through `IOSink` (`document_body.xml`)
  /// and packs the `.docx` archive on disk inside `Isolate.run()` using `ZipFileEncoder`.
  Future<PdfToWordResult> streamPagesToDocxFile({
    required List<WordPageExtraction> pages,
    required PdfToWordConfig config,
    Directory? workRootDir,
  }) async {
    final baseTemp = workRootDir ?? await getTemporaryDirectory();
    final runId = DateTime.now().microsecondsSinceEpoch;
    final workDir = Directory(p.join(baseTemp.path, 'docforge_p2ws_work_$runId'));
    final stagingDir = Directory(
      p.join(baseTemp.path, 'docforge_p2ws_stage_$runId'),
    );
    await workDir.create(recursive: true);
    await stagingDir.create(recursive: true);

    final bodyFile = File(p.join(workDir.path, 'document_body.xml'));
    IOSink? bodySink;

    try {
      bodySink = bodyFile.openWrite(encoding: utf8);
      var totalParagraphs = 0;
      var ocrPages = 0;
      var digitalPages = 0;
      var boldQuestions = 0;
      final previewBuf = StringBuffer();

      for (var i = 0; i < pages.length; i++) {
        final page = pages[i];
        if (page.usedOcr) {
          ocrPages++;
        } else {
          digitalPages++;
        }
        final stats = _appendPageXmlToSink(
          sink: bodySink,
          page: page,
          config: config,
          isLastPage: i == pages.length - 1,
          previewBuf: previewBuf,
        );
        totalParagraphs += stats.paragraphs;
        boldQuestions += stats.bolds;
      }

      await bodySink.flush();
      await bodySink.close();
      bodySink = null;

      final stagedDocxPath = p.join(stagingDir.path, 'streamed_output.docx');
      await _finalizeStreamedBodyIntoDocx(
        workDir: workDir,
        bodyFile: bodyFile,
        outputDocxPath: stagedDocxPath,
        totalParagraphs: totalParagraphs,
        config: config,
      );

      return PdfToWordResult(
        outputDocxFile: File(stagedDocxPath),
        stagingDirPath: stagingDir.path,
        pageCount: pages.length,
        paragraphCount: totalParagraphs,
        ocrPageCount: ocrPages,
        digitalPageCount: digitalPages,
        boldQuestionCount: boldQuestions,
        previewText: previewBuf.toString().trim(),
      );
    } finally {
      try {
        await bodySink?.close();
      } catch (_) {}
      if (await workDir.exists()) {
        try {
          await workDir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  ({int paragraphs, int bolds}) _appendPageXmlToSink({
    required IOSink sink,
    required WordPageExtraction page,
    required PdfToWordConfig config,
    required bool isLastPage,
    required StringBuffer previewBuf,
  }) {
    final paragraphs = reconstructPageLayout(page: page, config: config);
    var pCount = 0;
    var bCount = 0;
    for (final para in paragraphs) {
      pCount++;
      if (para.isBoldParagraph) bCount++;
      if (previewBuf.length < 1800) {
        previewBuf.writeln(para.plainText);
      }
      sink.writeln(DocxBuilder.paragraphToOoxml(para, config: config));
    }

    if (config.insertPageBreaks && !isLastPage) {
      sink.writeln('<w:p><w:r><w:br w:type="page"/></w:r></w:p>');
    }
    return (paragraphs: pCount, bolds: bCount);
  }

  Future<void> _finalizeStreamedBodyIntoDocx({
    required Directory workDir,
    required File bodyFile,
    required String outputDocxPath,
    required int totalParagraphs,
    required PdfToWordConfig config,
  }) async {
    final documentXmlFile = File(p.join(workDir.path, 'word_document.xml'));
    final docSink = documentXmlFile.openWrite(encoding: utf8);
    try {
      docSink.write(DocxBuilder.documentXmlHeader);
      if (totalParagraphs > 0 && await bodyFile.exists()) {
        await docSink.addStream(bodyFile.openRead());
      } else {
        docSink.writeln(DocxBuilder.emptyFallbackParagraphXml);
      }
      docSink.write(DocxBuilder.buildDocumentXmlFooter(config));
      await docSink.flush();
    } finally {
      await docSink.close();
    }

    if (await bodyFile.exists()) {
      try {
        await bodyFile.delete();
      } catch (_) {}
    }

    final stylesXml = DocxBuilder.buildStylesXml(config);
    final docXmlPath = documentXmlFile.path;
    await Isolate.run(
      () => DocxBuilder.packDocxWithZipFileEncoderSync(
        outputDocxPath: outputDocxPath,
        documentXmlFilePath: docXmlPath,
        stylesXml: stylesXml,
      ),
    );
  }

  /// Extracts positioned text lines per page using Engine A (Syncfusion Digital
  /// Unicode) and/or Engine B (Google ML Kit Devanagari OCR).
  Future<List<WordPageExtraction>> extractPagesFromPdf({
    required String pdfPath,
    required Uint8List pdfBytes,
    required PdfToWordConfig config,
    void Function(int currentPage, int totalPages, String message)? onProgress,
  }) async {
    onProgress?.call(0, 1, 'Inspecting PDF text encoding...');
    final digitalPages = config.engine == WordExtractionEngine.devanagariOcr
        ? const <WordPageExtraction>[]
        : await Isolate.run(() => extractDigitalUnicodePagesSync(pdfBytes));

    final pagesNeedingOcr = <int>[];
    if (config.engine == WordExtractionEngine.devanagariOcr) {
      final totalCount = digitalPages.isNotEmpty
          ? digitalPages.length
          : await _getPdfPageCountSafe(pdfPath);
      for (var pNum = 1; pNum <= totalCount; pNum++) {
        pagesNeedingOcr.add(pNum);
      }
    } else if (config.engine == WordExtractionEngine.auto) {
      for (final dp in digitalPages) {
        if (dp.lines.isEmpty ||
            looksLikeLegacyHindiFontOrGarbled(dp.lines)) {
          pagesNeedingOcr.add(dp.pageNumber);
        }
      }
    }

    final ocrByPage = <int, WordPageExtraction>{};
    if (pagesNeedingOcr.isNotEmpty) {
      final tempDir = await getTemporaryDirectory();
      final workDir = Directory(p.join(tempDir.path, 'docforge_pdf_to_word'));
      if (!await workDir.exists()) {
        await workDir.create(recursive: true);
      }

      pdfx.PdfDocument? pdfDoc;
      try {
        pdfDoc = await pdfx.PdfDocument.openFile(pdfPath);
        final totalToOcr = pagesNeedingOcr.length;
        for (var i = 0; i < totalToOcr; i++) {
          final pNum = pagesNeedingOcr[i];
          if (pNum < 1 || pNum > pdfDoc.pagesCount) continue;
          onProgress?.call(
            i + 1,
            totalToOcr,
            'Running Devanagari OCR on page $pNum (${i + 1}/$totalToOcr)...',
          );
          await Future<void>.delayed(Duration.zero);

          final pdfPage = await pdfDoc.getPage(pNum);
          try {
            final wPt = pdfPage.width > 0 ? pdfPage.width : 595.0;
            final hPt = pdfPage.height > 0 ? pdfPage.height : 842.0;
            var targetW = math.max(1, (wPt * 2.8).round());
            var targetH = math.max(1, (hPt * 2.8).round());
            final maxSide = math.max(targetW, targetH);
            if (maxSide > _maxOcrDimension) {
              final ratio = _maxOcrDimension / maxSide;
              targetW = math.max(1, (targetW * ratio).round());
              targetH = math.max(1, (targetH * ratio).round());
            }

            final rendered = await pdfPage.render(
              width: targetW.toDouble(),
              height: targetH.toDouble(),
              format: pdfx.PdfPageImageFormat.jpeg,
              backgroundColor: '#FFFFFF',
            );
            if (rendered == null || rendered.bytes.isEmpty) continue;

            final ocrRes = await _runOcrOnImageBytes(
              pageBytes: rendered.bytes,
              workDir: workDir,
              pageNumber: pNum,
              applyWatermarkCleaner: config.cleanWatermarkBeforeOcr,
              watermarkStrength: config.watermarkStrength,
            );

            ocrByPage[pNum] = WordPageExtraction(
              pageNumber: pNum,
              pageWidth: ocrRes.width,
              pageHeight: ocrRes.height,
              lines: ocrRes.lines,
              usedOcr: true,
            );
          } finally {
            await pdfPage.close();
          }
        }
      } finally {
        await pdfDoc?.close();
        if (await workDir.exists()) {
          try {
            await workDir.delete(recursive: true);
          } catch (_) {}
        }
      }
    }

    if (config.engine == WordExtractionEngine.devanagariOcr) {
      final sortedKeys = ocrByPage.keys.toList()..sort();
      return [for (final k in sortedKeys) ocrByPage[k]!];
    }

    final merged = <WordPageExtraction>[];
    for (final dp in digitalPages) {
      final ocrOverride = ocrByPage[dp.pageNumber];
      merged.add(ocrOverride ?? dp);
    }
    return merged;
  }

  /// Extracts digital Unicode lines with exact `bounds` (`left`, `top`, `width`,
  /// `height`) per page via `syncfusion_flutter_pdf`.
  static List<WordPageExtraction> extractDigitalUnicodePagesSync(
    Uint8List pdfBytes,
  ) {
    final sf.PdfDocument doc;
    try {
      doc = sf.PdfDocument(inputBytes: pdfBytes);
    } catch (e) {
      throw StateError(PdfErrorHelper.friendlyMessage(e));
    }

    try {
      final extractor = sf.PdfTextExtractor(doc);
      final out = <WordPageExtraction>[];
      for (var i = 0; i < doc.pages.count; i++) {
        final pageSize = doc.pages[i].size;
        final textLines = extractor.extractTextLines(
          startPageIndex: i,
          endPageIndex: i,
        );
        final lines = <WordLineElement>[];
        for (final tl in textLines) {
          final clean = tl.text.replaceAll(RegExp(r'\s+'), ' ').trim();
          if (clean.isEmpty) continue;
          final rect = tl.bounds;
          lines.add(
            WordLineElement(
              text: clean,
              left: rect.left,
              top: rect.top,
              width: math.max(1.0, rect.width),
              height: math.max(1.0, rect.height),
            ),
          );
        }
        out.add(
          WordPageExtraction(
            pageNumber: i + 1,
            pageWidth: pageSize.width > 0 ? pageSize.width : 595.0,
            pageHeight: pageSize.height > 0 ? pageSize.height : 842.0,
            lines: lines,
            usedOcr: false,
          ),
        );
      }
      return out;
    } finally {
      doc.dispose();
    }
  }

  /// Heuristic detector for scanned garbage encoding or legacy ASCII-mapped Hindi
  /// fonts (KrutiDev 010 / Chanakya / DevLys) with no Unicode Devanagari chars.
  static bool looksLikeLegacyHindiFontOrGarbled(List<WordLineElement> lines) {
    if (lines.isEmpty) return true;
    final sample = lines.map((l) => l.text).join(' ');
    if (sample.trim().isEmpty) return true;

    // If genuine Unicode Devanagari characters are present, keep digital extraction.
    if (_devanagariCharRegex.hasMatch(sample)) return false;

    var replacementCount = 0;
    for (final rune in sample.runes) {
      if (rune == 0xFFFD || (rune >= 0xE000 && rune <= 0xF8FF)) {
        replacementCount++;
      }
    }
    if (replacementCount >= 2) return true;

    return _krutiDevPatternRegex.hasMatch(sample);
  }

  /// Applies Header/Footer filtering, Manual Blank Box exclusion, Column Split
  /// (`Single Column` vs `2-Column Exam Paper`), strict top-to-bottom Y sorting,
  /// horizontal row clustering (`yTolerancePx`), MCQ tab alignment, and Hindi/English
  /// question/answer bold detection for a single isolated page.
  static List<ReconstructedWordParagraph> reconstructPageLayout({
    required WordPageExtraction page,
    required PdfToWordConfig config,
  }) {
    final pageW = math.max(100.0, page.pageWidth);
    final pageH = math.max(100.0, page.pageHeight);
    final topCutY = config.ignoreHeaderFooter
        ? pageH * config.topIgnoreFraction.clamp(0.0, 0.25)
        : -1.0;
    final bottomCutY = config.ignoreHeaderFooter
        ? pageH * (1.0 - config.bottomIgnoreFraction.clamp(0.0, 0.25))
        : pageH + 1.0;

    final pageBoxes = config.manualBlankBoxes
        .where((b) => b.pageNumber == null || b.pageNumber == page.pageNumber)
        .map((b) => b.normalized())
        .toList(growable: false);

    final filtered = <WordLineElement>[];
    for (final line in page.lines) {
      if (line.text.trim().isEmpty) continue;
      final cy = line.centerY;
      if (config.ignoreHeaderFooter && (cy < topCutY || cy > bottomCutY)) {
        continue;
      }
      final relCx = (line.left + line.width * 0.5) / pageW;
      final relCy = cy / pageH;
      var inBlankBox = false;
      for (final box in pageBoxes) {
        if (relCx >= box.leftFrac &&
            relCx <= box.rightFrac &&
            relCy >= box.topFrac &&
            relCy <= box.bottomFrac) {
          inBlankBox = true;
          break;
        }
      }
      if (!inBlankBox) filtered.add(line);
    }

    if (filtered.isEmpty) return const <ReconstructedWordParagraph>[];

    // Scale 6pt tolerance linearly on high-DPI OCR raster pages so visual
    // same-row options like (A) ... (B) ... stay locked on one line cleanly.
    final scaledTolerance = math.max(
      config.yTolerancePx,
      config.yTolerancePx * (pageH / 842.0),
    );

    if (config.columnMode == WordColumnMode.singleColumn) {
      return _buildOrderedColumnParagraphs(
        lines: filtered,
        pageWidth: pageW,
        yTolerance: scaledTolerance,
        columnIndex: 0,
        config: config,
      );
    }

    // 2-Column Exam Paper mode: Left Column (X < 48%) first, then Right Column (X >= 48%).
    final midpointX = pageW * 0.48;
    final leftCol = <WordLineElement>[];
    final rightCol = <WordLineElement>[];
    for (final line in filtered) {
      if (line.left < midpointX) {
        leftCol.add(line);
      } else {
        rightCol.add(line);
      }
    }

    return <ReconstructedWordParagraph>[
      ..._buildOrderedColumnParagraphs(
        lines: leftCol,
        pageWidth: pageW,
        yTolerance: scaledTolerance,
        columnIndex: 0,
        config: config,
      ),
      ..._buildOrderedColumnParagraphs(
        lines: rightCol,
        pageWidth: pageW,
        yTolerance: scaledTolerance,
        columnIndex: 1,
        config: config,
      ),
    ];
  }

  static List<ReconstructedWordParagraph> _buildOrderedColumnParagraphs({
    required List<WordLineElement> lines,
    required double pageWidth,
    required double yTolerance,
    required int columnIndex,
    required PdfToWordConfig config,
  }) {
    if (lines.isEmpty) return const <ReconstructedWordParagraph>[];

    final sorted = List<WordLineElement>.from(lines)
      ..sort((a, b) {
        final cmpY = a.top.compareTo(b.top);
        if (cmpY != 0) return cmpY;
        return a.left.compareTo(b.left);
      });

    // Cluster consecutive lines whose vertical top coordinates fall within yTolerance.
    final rows = <List<WordLineElement>>[];
    var currentRow = <WordLineElement>[sorted.first];
    var anchorTop = sorted.first.top;

    for (var i = 1; i < sorted.length; i++) {
      final candidate = sorted[i];
      if ((candidate.top - anchorTop).abs() <= yTolerance) {
        currentRow.add(candidate);
      } else {
        rows.add(currentRow);
        currentRow = <WordLineElement>[candidate];
        anchorTop = candidate.top;
      }
    }
    rows.add(currentRow);

    final visualRows = <_VisualRow>[];
    for (final row in rows) {
      row.sort((a, b) => a.left.compareTo(b.left));
      final segments = _mergeRowIntoTabSegments(
        row: row,
        pageWidth: pageWidth,
      );
      if (segments.isEmpty) continue;

      var minTop = row.first.top;
      var maxBottom = row.first.top + row.first.height;
      var maxH = row.first.height;
      for (var i = 1; i < row.length; i++) {
        minTop = math.min(minTop, row[i].top);
        maxBottom = math.max(maxBottom, row[i].top + row[i].height);
        maxH = math.max(maxH, row[i].height);
      }

      visualRows.add(
        _VisualRow(
          segments: segments,
          topY: minTop,
          bottomY: maxBottom,
          lineHeight: math.max(8.0, maxH),
        ),
      );
    }

    final reflowed = config.smartParagraphReflow
        ? _reflowVisualRows(visualRows, columnIndex: columnIndex)
        : visualRows
              .map(
                (vr) => _toWordParagraph(
                  vr.segments,
                  columnIndex: columnIndex,
                ),
              )
              .toList(growable: false);

    if (!config.compactMcqRows) return reflowed;
    return _consolidateCompactMcqOptions(reflowed, columnIndex: columnIndex);
  }

  static ReconstructedWordParagraph _toWordParagraph(
    List<WordRowSegment> segments, {
    required int columnIndex,
  }) {
    final combined = segments.map((s) => s.text).join(' ').trim();
    final isBoldRow = isQuestionOrAnswerPrefix(combined);
    return ReconstructedWordParagraph(
      segments: segments
          .map(
            (s) => WordRowSegment(
              text: s.text,
              relativeLeft: s.relativeLeft,
              isBold: isBoldRow || isQuestionOrAnswerPrefix(s.text),
            ),
          )
          .toList(growable: false),
      isBoldParagraph: isBoldRow,
      columnIndex: columnIndex,
    );
  }

  /// Unwraps broken PDF lines into continuous flowing Word paragraphs, starting
  /// a new paragraph only at question boundaries (`1.`, `Q.`, `प्रश्न`), script
  /// boundaries (English <-> Hindi Devanagari), MCQ options (`(a)-(d)`), multi-
  /// column rows, or large vertical paragraph breaks.
  static List<ReconstructedWordParagraph> _reflowVisualRows(
    List<_VisualRow> visualRows, {
    required int columnIndex,
  }) {
    if (visualRows.isEmpty) return const <ReconstructedWordParagraph>[];

    final out = <ReconstructedWordParagraph>[];
    String? activeText;
    double activeLeft = 0.0;
    double activeBottomY = 0.0;
    double activeLineH = 12.0;
    _DetectedScript activeScript = _DetectedScript.neutral;

    void flushActive() {
      final text = activeText?.trim();
      if (text == null || text.isEmpty) return;
      out.add(
        _toWordParagraph(
          <WordRowSegment>[
            WordRowSegment(text: text, relativeLeft: activeLeft),
          ],
          columnIndex: columnIndex,
        ),
      );
      activeText = null;
      activeScript = _DetectedScript.neutral;
    }

    for (final row in visualRows) {
      if (row.segments.length > 1) {
        flushActive();
        out.add(_toWordParagraph(row.segments, columnIndex: columnIndex));
        continue;
      }

      final seg = row.segments.first;
      final rowText = seg.text.trim();
      if (rowText.isEmpty) continue;
      final rowScript = _dominantScript(rowText);

      if (activeText == null) {
        activeText = rowText;
        activeLeft = seg.relativeLeft;
        activeBottomY = row.bottomY;
        activeLineH = row.lineHeight;
        activeScript = rowScript;
        continue;
      }

      final prevText = activeText!.trim();
      final gapY = row.topY - activeBottomY;
      final scriptSwitched =
          activeScript != _DetectedScript.neutral &&
          rowScript != _DetectedScript.neutral &&
          activeScript != rowScript;
      final startsNewQuestionOrAnswer = isQuestionOrAnswerPrefix(rowText);
      final startsOption = _parseLeadingOption(rowText) != null;
      final endsWithSentenceBoundary =
          prevText.endsWith('.') ||
          prevText.endsWith('?') ||
          prevText.endsWith('।') ||
          prevText.endsWith(':');
      final hasLargeParagraphGap =
          gapY > math.max(activeLineH, row.lineHeight) * 2.0 ||
          (endsWithSentenceBoundary &&
              gapY > math.max(activeLineH, row.lineHeight) * 1.15);

      if (startsNewQuestionOrAnswer ||
          startsOption ||
          scriptSwitched ||
          hasLargeParagraphGap) {
        flushActive();
        activeText = rowText;
        activeLeft = seg.relativeLeft;
        activeBottomY = row.bottomY;
        activeLineH = row.lineHeight;
        activeScript = rowScript;
      } else {
        activeText = _joinFlowingLines(prevText, rowText);
        activeBottomY = math.max(activeBottomY, row.bottomY);
        activeLineH = (activeLineH + row.lineHeight) * 0.5;
        if (activeScript == _DetectedScript.neutral &&
            rowScript != _DetectedScript.neutral) {
          activeScript = rowScript;
        }
      }
    }

    flushActive();
    return out;
  }

  static String _joinFlowingLines(String prev, String next) {
    if (prev.length >= 2 &&
        prev.endsWith('-') &&
        _latinCharRegex.hasMatch(prev[prev.length - 2]) &&
        RegExp(r'^[a-z]').hasMatch(next)) {
      return '${prev.substring(0, prev.length - 1)}$next';
    }
    return '$prev $next';
  }

  static _DetectedScript _dominantScript(String text) {
    final devCount = _devanagariCharRegex.allMatches(text).length;
    final latCount = _latinCharRegex.allMatches(text).length;
    if (devCount == 0 && latCount == 0) return _DetectedScript.neutral;
    if (devCount > 0 && devCount >= latCount) return _DetectedScript.devanagari;
    if (devCount >= 3 && latCount < 4) return _DetectedScript.devanagari;
    return _DetectedScript.latin;
  }

  static ({int family, int slot})? _parseLeadingOption(String text) {
    final match = _leadingOptionRegex.firstMatch(text.trim());
    if (match == null) return null;
    final token = (match.group(1) ?? match.group(2) ?? '').trim();
    if (token.isEmpty) return null;
    final lower = token.toLowerCase();
    return switch (lower) {
      'a' => (family: 1, slot: 0),
      'b' => (family: 1, slot: 1),
      'c' => (family: 1, slot: 2),
      'd' => (family: 1, slot: 3),
      '1' => (family: 2, slot: 0),
      '2' => (family: 2, slot: 1),
      '3' => (family: 2, slot: 2),
      '4' => (family: 2, slot: 3),
      'क' => (family: 3, slot: 0),
      'ख' => (family: 3, slot: 1),
      'ग' => (family: 3, slot: 2),
      'घ' => (family: 3, slot: 3),
      _ => null,
    };
  }

  /// Consolidates 4 short consecutive MCQ options `(a) ... (b) ... (c) ... (d) ...`
  /// (each under 18 chars) from 2–4 vertical lines into ONE single tab-spaced row.
  static List<ReconstructedWordParagraph> _consolidateCompactMcqOptions(
    List<ReconstructedWordParagraph> paragraphs, {
    required int columnIndex,
  }) {
    if (paragraphs.length < 2) {
      // Even a single paragraph that already holds 4 short inline options keeps tight spacing.
      return paragraphs;
    }

    final out = <ReconstructedWordParagraph>[];
    var i = 0;
    while (i < paragraphs.length) {
      final first = paragraphs[i];
      if (first.segments.isEmpty) {
        out.add(first);
        i++;
        continue;
      }

      final firstOpt = _parseLeadingOption(first.segments.first.text);
      if (firstOpt == null || firstOpt.slot != 0) {
        out.add(first);
        i++;
        continue;
      }

      final family = firstOpt.family;
      final collected = <WordRowSegment>[];
      var expectedSlot = 0;
      var consumed = 0;
      var allShort = true;

      for (var k = i; k < paragraphs.length && collected.length < 4; k++) {
        final cand = paragraphs[k];
        if (cand.segments.isEmpty) break;

        var validCand = true;
        for (final seg in cand.segments) {
          final txt = seg.text.trim();
          final parsed = _parseLeadingOption(txt);
          if (parsed == null ||
              parsed.family != family ||
              parsed.slot != expectedSlot ||
              txt.length >= 18) {
            validCand = false;
            allShort = false;
            break;
          }
          collected.add(seg);
          expectedSlot++;
        }

        if (!validCand) break;
        consumed++;
      }

      if (allShort && collected.length == 4 && consumed >= 2) {
        final compactSegs = <WordRowSegment>[
          for (var idx = 0; idx < 4; idx++)
            WordRowSegment(
              text: collected[idx].text.trim(),
              relativeLeft: idx * 0.25,
            ),
        ];
        out.add(
          ReconstructedWordParagraph(
            segments: compactSegs,
            isBoldParagraph: false,
            columnIndex: columnIndex,
          ),
        );
        i += consumed;
        continue;
      }

      out.add(first);
      i++;
    }
    return out;
  }

  static List<WordRowSegment> _mergeRowIntoTabSegments({
    required List<WordLineElement> row,
    required double pageWidth,
  }) {
    if (row.isEmpty) return const <WordRowSegment>[];

    final grouped = <({StringBuffer buf, double startLeft, double lastRight, double height})>[];
    for (final el in row) {
      final t = el.text.trim();
      if (t.isEmpty) continue;

      if (grouped.isEmpty) {
        grouped.add((
          buf: StringBuffer(t),
          startLeft: el.left,
          lastRight: el.right,
          height: el.height,
        ));
        continue;
      }

      final prev = grouped.last;
      final gap = el.left - prev.lastRight;
      final tabGapThreshold = math.max(
        pageWidth * 0.045,
        math.max(prev.height, el.height) * 1.8,
      );
      final looksLikeMcqSplit = _mcqOptionMarkerRegex.hasMatch(t);

      if (gap >= tabGapThreshold || (looksLikeMcqSplit && gap > 4.0)) {
        grouped.add((
          buf: StringBuffer(t),
          startLeft: el.left,
          lastRight: el.right,
          height: el.height,
        ));
      } else {
        prev.buf.write(' ');
        prev.buf.write(t);
        grouped[grouped.length - 1] = (
          buf: prev.buf,
          startLeft: prev.startLeft,
          lastRight: math.max(prev.lastRight, el.right),
          height: prev.height,
        );
      }
    }

    // If a single line contains inline "(A) ... (B) ..." with 2+ spaces or
    // glued options inside one span, split into aligned tab segments too.
    final out = <WordRowSegment>[];
    for (final g in grouped) {
      final raw = g.buf.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
      final splitOptions = _splitInlineMcqOptions(
        raw,
        baseRelativeLeft: (g.startLeft / pageWidth).clamp(0.0, 0.92),
      );
      out.addAll(splitOptions);
    }
    return out;
  }

  static List<WordRowSegment> _splitInlineMcqOptions(
    String text, {
    required double baseRelativeLeft,
  }) {
    final matches = RegExp(
      r'(?:^|\s)(\([A-Da-d1-4कखगघ]\))',
    ).allMatches(text).toList(growable: false);
    if (matches.length <= 1) {
      return <WordRowSegment>[
        WordRowSegment(text: text, relativeLeft: baseRelativeLeft),
      ];
    }

    final segments = <WordRowSegment>[];
    for (var i = 0; i < matches.length; i++) {
      final start = matches[i].start;
      final end = (i + 1 < matches.length) ? matches[i + 1].start : text.length;
      final part = text.substring(start, end).trim();
      if (part.isEmpty) continue;
      final relX = (baseRelativeLeft + i * 0.24).clamp(0.0, 0.88);
      segments.add(WordRowSegment(text: part, relativeLeft: relX));
    }
    return segments.isEmpty
        ? <WordRowSegment>[
            WordRowSegment(text: text, relativeLeft: baseRelativeLeft),
          ]
        : segments;
  }

  /// Detects Hindi/English question stems & answer keys for bold formatting.
  static bool isQuestionOrAnswerPrefix(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    return _questionOrAnswerRegex.hasMatch(trimmed);
  }

  /// Assembles a standards-compliant UTF-8 OpenXML `.docx` ZIP archive from
  /// reconstructed page paragraphs using `archive`.
  PdfToWordResult buildDocxFromPages({
    required List<WordPageExtraction> pages,
    required PdfToWordConfig config,
  }) {
    var totalParagraphs = 0;
    var boldQuestions = 0;
    var ocrPages = 0;
    var digitalPages = 0;
    final previewBuf = StringBuffer();

    final bodyXml = StringBuffer();
    for (var i = 0; i < pages.length; i++) {
      final page = pages[i];
      if (page.usedOcr) {
        ocrPages++;
      } else {
        digitalPages++;
      }

      final paragraphs = reconstructPageLayout(page: page, config: config);
      for (final para in paragraphs) {
        totalParagraphs++;
        if (para.isBoldParagraph) boldQuestions++;
        if (previewBuf.length < 1800) {
          previewBuf.writeln(para.plainText);
        }
        bodyXml.writeln(DocxBuilder.paragraphToOoxml(para, config: config));
      }

      // Page-by-page isolation: insert explicit Word page break after every page
      // except the final page so Page N+1 never shifts upward into Page N.
      if (config.insertPageBreaks && i < pages.length - 1) {
        bodyXml.writeln(
          '<w:p><w:r><w:br w:type="page"/></w:r></w:p>',
        );
      }
    }

    if (totalParagraphs == 0) {
      bodyXml.writeln(DocxBuilder.emptyFallbackParagraphXml);
    }

    final encoded = DocxBuilder.buildDocxBytesFromBodyXml(
      bodyXml.toString(),
      config: config,
    );

    return PdfToWordResult(
      docxBytes: encoded,
      pageCount: pages.length,
      paragraphCount: totalParagraphs,
      ocrPageCount: ocrPages,
      digitalPageCount: digitalPages,
      boldQuestionCount: boldQuestions,
      previewText: previewBuf.toString().trim(),
    );
  }

  Future<int> _getPdfPageCountSafe(String pdfPath) async {
    final doc = await pdfx.PdfDocument.openFile(pdfPath);
    try {
      return doc.pagesCount;
    } finally {
      await doc.close();
    }
  }

  Future<({List<WordLineElement> lines, double width, double height})>
  _runOcrOnImageBytes({
    required Uint8List pageBytes,
    required Directory workDir,
    required int pageNumber,
    required bool applyWatermarkCleaner,
    required double watermarkStrength,
  }) async {
    final prepared = await Isolate.run(() {
      final source = applyWatermarkCleaner
          ? HeaderFooterEditorService.cleanWatermarkOnBytesSync(
              pageBytes,
              strength: watermarkStrength,
            )
          : pageBytes;
      final decoded = img.decodeImage(source);
      if (decoded == null) {
        throw StateError('Unable to decode page $pageNumber image for OCR.');
      }
      final oriented = img.bakeOrientation(decoded);
      final encoded = Uint8List.fromList(img.encodeJpg(oriented, quality: 92));
      return (
        bytes: encoded,
        width: oriented.width.toDouble(),
        height: oriented.height.toDouble(),
      );
    });

    final tempFile = File(p.join(workDir.path, 'page_$pageNumber.jpg'));
    await tempFile.writeAsBytes(prepared.bytes, flush: true);
    try {
      final lines = await _ocrRecognizer(tempFile);
      return (lines: lines, width: prepared.width, height: prepared.height);
    } finally {
      if (await tempFile.exists()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
    }
  }

  static Future<List<WordLineElement>> _defaultDevanagariOcr(
    File uprightImageFile,
  ) async {
    final recognizer = TextRecognizer(script: TextRecognitionScript.devanagiri);
    try {
      final input = InputImage.fromFilePath(uprightImageFile.path);
      final recognized = await recognizer.processImage(input);
      final lines = <WordLineElement>[];
      for (final block in recognized.blocks) {
        for (final line in block.lines) {
          final rect = line.boundingBox;
          final text = line.text.trim();
          if (text.isEmpty) continue;
          lines.add(
            WordLineElement(
              text: text,
              left: rect.left,
              top: rect.top,
              width: math.max(1.0, rect.width),
              height: math.max(1.0, rect.height),
            ),
          );
        }
      }
      return lines;
    } on MissingPluginException {
      throw StateError(
        'Devanagari OCR requires an Android or iOS device runtime.',
      );
    } finally {
      await recognizer.close();
    }
  }
}

final pdfToWordServiceProvider = Provider<PdfToWordService>(
  (ref) => PdfToWordService(),
);

enum _DetectedScript { neutral, latin, devanagari }

class _VisualRow {
  const _VisualRow({
    required this.segments,
    required this.topY,
    required this.bottomY,
    required this.lineHeight,
  });

  final List<WordRowSegment> segments;
  final double topY;
  final double bottomY;
  final double lineHeight;
}

int _getDigitalPdfPageCountSync(String pdfPath) {
  final raw = File(pdfPath).readAsBytesSync();
  final doc = sf.PdfDocument(inputBytes: raw);
  try {
    return doc.pages.count;
  } finally {
    doc.dispose();
  }
}

List<WordPageExtraction> _extractDigitalWindowSync({
  required String pdfPath,
  required int startPage,
  required int endPage,
}) {
  final raw = File(pdfPath).readAsBytesSync();
  final doc = sf.PdfDocument(inputBytes: raw);
  try {
    final extractor = sf.PdfTextExtractor(doc);
    final out = <WordPageExtraction>[];
    final safeStart = math.max(1, startPage);
    final safeEnd = math.min(doc.pages.count, endPage);

    for (var pNum = safeStart; pNum <= safeEnd; pNum++) {
      final idx = pNum - 1;
      final pageSize = doc.pages[idx].size;
      final textLines = extractor.extractTextLines(
        startPageIndex: idx,
        endPageIndex: idx,
      );
      final lines = <WordLineElement>[];
      for (final tl in textLines) {
        final clean = tl.text.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (clean.isEmpty) continue;
        final rect = tl.bounds;
        lines.add(
          WordLineElement(
            text: clean,
            left: rect.left,
            top: rect.top,
            width: math.max(1.0, rect.width),
            height: math.max(1.0, rect.height),
          ),
        );
      }
      out.add(
        WordPageExtraction(
          pageNumber: pNum,
          pageWidth: pageSize.width > 0 ? pageSize.width : 595.0,
          pageHeight: pageSize.height > 0 ? pageSize.height : 842.0,
          lines: lines,
          usedOcr: false,
        ),
      );
    }
    return out;
  } finally {
    doc.dispose();
  }
}
