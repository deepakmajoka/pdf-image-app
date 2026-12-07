import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/database/history_db.dart';
import '../../../core/services/file_save_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/pdf_error_helper.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/progress_overlay.dart';
import '../../header_footer_editor/services/header_footer_editor_service.dart';
import '../../home/providers/history_provider.dart';
import '../../pdf_advanced/services/pdf_advanced_service.dart';
import '../services/pdf_to_word_service.dart';

/// 100% Offline Layout-Preserving PDF to MS Word (`.docx`) Converter engineered
/// for Hindi (Devanagari) & English exam papers, MCQ sheets, and documents.
class PdfToWordScreen extends ConsumerStatefulWidget {
  const PdfToWordScreen({
    super.key,
    this.initialPdfPath,
    this.initialCleanedPages,
    this.initialCleanedImagePaths,
    this.initialOwnedTempDir,
    this.initialTitle,
    this.initialTopIgnoreFraction = 0.07,
    this.initialBottomIgnoreFraction = 0.07,
    this.initialBlankBoxes = const <ManualBlankBox>[],
    this.initialCleanWatermark = false,
    this.initialWatermarkStrength = 0.55,
  });

  final String? initialPdfPath;
  final List<EditableMarginPage>? initialCleanedPages;
  final List<({int pageNumber, String imagePath})>? initialCleanedImagePaths;
  final String? initialOwnedTempDir;
  final String? initialTitle;
  final double initialTopIgnoreFraction;
  final double initialBottomIgnoreFraction;
  final List<ManualBlankBox> initialBlankBoxes;
  final bool initialCleanWatermark;
  final double initialWatermarkStrength;

  @override
  ConsumerState<PdfToWordScreen> createState() => _PdfToWordScreenState();
}

class _PdfToWordScreenState extends ConsumerState<PdfToWordScreen> {
  final _titleCtrl = TextEditingController();

  String? _pdfPath;
  List<EditableMarginPage>? _preCleanedPages;
  List<({int pageNumber, String imagePath})>? _preCleanedImagePaths;
  String? _ownedTempDir;
  int _pageCount = 0;

  WordColumnMode _columnMode = WordColumnMode.singleColumn;
  WordExtractionEngine _engine = WordExtractionEngine.auto;
  bool _ignoreHeaderFooter = true;
  double _topIgnoreFrac = 0.07;
  double _bottomIgnoreFrac = 0.07;
  bool _insertPageBreaks = true;
  bool _twoColumnPrintLayout = false;
  bool _smartParagraphReflow = true;
  bool _compactMcqRows = true;
  bool _cleanWatermarkBeforeOcr = false;
  double _watermarkStrength = 0.55;
  List<ManualBlankBox> _manualBlankBoxes = const <ManualBlankBox>[];

  bool _isBusy = false;
  String _busyMessage = 'Preparing PDF...';
  int? _progressCurrent;
  int? _progressTotal;

  PdfToWordResult? _lastResult;
  HistoryRecord? _savedRecord;

  @override
  void initState() {
    super.initState();
    _topIgnoreFrac = widget.initialTopIgnoreFraction.clamp(0.0, 0.25);
    _bottomIgnoreFrac = widget.initialBottomIgnoreFraction.clamp(0.0, 0.25);
    _cleanWatermarkBeforeOcr = widget.initialCleanWatermark;
    _watermarkStrength = widget.initialWatermarkStrength.clamp(0.0, 1.0);
    _manualBlankBoxes = widget.initialBlankBoxes;
    _ownedTempDir = widget.initialOwnedTempDir;

    if (widget.initialCleanedImagePaths != null &&
        widget.initialCleanedImagePaths!.isNotEmpty) {
      _preCleanedImagePaths = widget.initialCleanedImagePaths;
      _pageCount = widget.initialCleanedImagePaths!.length;
      _engine = WordExtractionEngine.devanagariOcr;
      _titleCtrl.text = widget.initialTitle ?? 'Cleaned_Hindi_Word';
    } else if (widget.initialCleanedPages != null &&
        widget.initialCleanedPages!.isNotEmpty) {
      _preCleanedPages = widget.initialCleanedPages;
      _pageCount = widget.initialCleanedPages!.length;
      _engine = WordExtractionEngine.devanagariOcr;
      _titleCtrl.text = widget.initialTitle ?? 'Cleaned_Hindi_Word';
    } else if (widget.initialPdfPath != null) {
      _pdfPath = widget.initialPdfPath;
      _titleCtrl.text =
          widget.initialTitle ??
          '${p.basenameWithoutExtension(widget.initialPdfPath!)}_Word';
      WidgetsBinding.instance.addPostFrameCallback((_) => _inspectPdf());
    } else {
      _titleCtrl.text = 'PDF_Scanner_Hindi_Word';
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    final owned = _ownedTempDir;
    if (owned != null) {
      final dir = Directory(owned);
      if (dir.existsSync()) {
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      }
    }
    super.dispose();
  }

  Future<void> _inspectPdf() async {
    final path = _pdfPath;
    if (path == null) return;
    try {
      await PdfErrorHelper.validatePdfFile(path);
      final count = await ref.read(pdfAdvancedServiceProvider).getPageCount(path);
      if (!mounted) return;
      setState(() => _pageCount = count);
    } catch (_) {
      // Page count still displays cleanly once conversion runs.
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final usingCleanedImages =
        (_preCleanedImagePaths != null && _preCleanedImagePaths!.isNotEmpty) ||
        (_preCleanedPages != null && _preCleanedPages!.isNotEmpty);
    final cleanedCount = _preCleanedImagePaths?.length ??
        _preCleanedPages?.length ??
        0;
    final hasSource = usingCleanedImages || _pdfPath != null;

    return Scaffold(
      bottomNavigationBar: const AdBannerFooter(),
      appBar: AppBar(title: const Text('PDF to Hindi Word (.docx)')),
      body: SafeArea(
        child: Stack(
          children: [
            SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 1. Source Selection Card
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.description_rounded,
                                color: AppColors.imageBlue,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Exact Layout & Hindi Reading-Order Engine',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Converts digital Unicode, scanned Devanagari, or legacy KrutiDev PDFs into formatted MS Word (.docx) files completely offline while locking question numbers, (A)-(D) options, and page breaks.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.72,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          if (usingCleanedImages)
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: AppColors.scannerEmerald.withValues(
                                  alpha: 0.1,
                                ),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: AppColors.scannerEmerald.withValues(
                                    alpha: 0.35,
                                  ),
                                ),
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.cleaning_services_rounded,
                                    color: AppColors.scannerEmerald,
                                    size: 20,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Using $cleanedCount cleaned page(s) from Watermark & Margin Editor',
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (usingCleanedImages) const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: FilledButton.icon(
                                  onPressed: _isBusy ? null : _pickPdf,
                                  icon: const Icon(
                                    Icons.picture_as_pdf_rounded,
                                  ),
                                  label: Text(
                                    _pdfPath == null
                                        ? 'Pick PDF'
                                        : 'Change PDF',
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (_pdfPath != null) ...[
                            const SizedBox(height: 8),
                            Text(
                              'Selected: ${p.basename(_pdfPath!)}${_pageCount > 0 ? " ($_pageCount page${_pageCount == 1 ? "" : "s"})" : ""}',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: AppColors.indigoPrimary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  if (!hasSource)
                    const EmptyStateView(
                      icon: Icons.article_outlined,
                      title: 'No PDF Loaded',
                      subtitle:
                          'Pick any Hindi or English PDF (digital Unicode, scanned paper, or KrutiDev) to export a structured .docx Word file.',
                    )
                  else ...[
                    // 2. Column Mode & Extraction Pipeline Card
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Column Reading Order Mode',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            SegmentedButton<WordColumnMode>(
                              segments: WordColumnMode.values
                                  .map(
                                    (m) => ButtonSegment(
                                      value: m,
                                      label: Text(m.label),
                                    ),
                                  )
                                  .toList(growable: false),
                              selected: <WordColumnMode>{_columnMode},
                              onSelectionChanged: (sel) =>
                                  setState(() => _columnMode = sel.first),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _columnMode == WordColumnMode.singleColumn
                                  ? 'Strict top-to-bottom Y sorting; lines within 6px stay tab-aligned for (A) (B) options.'
                                  : 'Splits X < 48% Left Column first, X >= 48% Right Column second so exam questions never mix.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurface.withValues(
                                  alpha: 0.7,
                                ),
                              ),
                            ),
                            if (!usingCleanedImages) ...[
                              const Divider(height: 20),
                              Text(
                                'Hindi Text Extraction Engine',
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                children: [
                                  for (final eng in WordExtractionEngine.values)
                                    ChoiceChip(
                                      label: Text(eng.label),
                                      selected: _engine == eng,
                                      onSelected: (_) =>
                                          setState(() => _engine = eng),
                                    ),
                                ],
                              ),
                            ],
                            const Divider(height: 20),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              title: const Text('Auto-Ignore Header & Footer'),
                              subtitle: Text(
                                _ignoreHeaderFooter
                                    ? 'Skips top ${(_topIgnoreFrac * 100).round()}% & bottom ${(_bottomIgnoreFrac * 100).round()}% margins so page numbers never split questions'
                                    : 'Include all text near top & bottom edges',
                              ),
                              value: _ignoreHeaderFooter,
                              onChanged: (v) =>
                                  setState(() => _ignoreHeaderFooter = v),
                            ),
                            if (_ignoreHeaderFooter) ...[
                              Text(
                                'Top Margin Ignore (${(_topIgnoreFrac * 100).round()}%)',
                                style: theme.textTheme.labelSmall,
                              ),
                              Slider(
                                value: _topIgnoreFrac,
                                min: 0.0,
                                max: 0.25,
                                divisions: 25,
                                onChanged: (v) =>
                                    setState(() => _topIgnoreFrac = v),
                              ),
                              Text(
                                'Bottom Margin Ignore (${(_bottomIgnoreFrac * 100).round()}%)',
                                style: theme.textTheme.labelSmall,
                              ),
                              Slider(
                                value: _bottomIgnoreFrac,
                                min: 0.0,
                                max: 0.25,
                                divisions: 25,
                                onChanged: (v) =>
                                    setState(() => _bottomIgnoreFrac = v),
                              ),
                            ],
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              title: const Text(
                                'Insert Word Page Break After Every Page',
                              ),
                              subtitle: const Text(
                                'Locks Page N+1 content so questions never shift upward',
                              ),
                              value: _insertPageBreaks,
                              onChanged: (v) =>
                                  setState(() => _insertPageBreaks = v),
                            ),
                            const Divider(height: 20),
                            Text(
                              'Print Layout & Page-Saver (0.4 in Margins • 10.5pt • 1.08x)',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              title: const Text(
                                '2-Column Print Layout (Save 40% Paper)',
                              ),
                              subtitle: const Text(
                                'Writes tight side-by-side Word columns (<w:cols w:num="2"/>) for continuous compact printing',
                              ),
                              value: _twoColumnPrintLayout,
                              onChanged: (v) => setState(() {
                                _twoColumnPrintLayout = v;
                                if (v) _insertPageBreaks = false;
                              }),
                            ),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              title: const Text(
                                'Smart Paragraph Reflow (Full Page Width)',
                              ),
                              subtitle: const Text(
                                'Unwraps broken PDF lines into flowing paragraphs; separates new questions, English/Hindi switch & MCQ options',
                              ),
                              value: _smartParagraphReflow,
                              onChanged: (v) =>
                                  setState(() => _smartParagraphReflow = v),
                            ),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              title: const Text(
                                'Compact 4-Option MCQ Row',
                              ),
                              subtitle: const Text(
                                'Places short (a)–(d) options (<18 chars) on a single tab-aligned line',
                              ),
                              value: _compactMcqRows,
                              onChanged: (v) =>
                                  setState(() => _compactMcqRows = v),
                            ),
                            if (!usingCleanedImages) ...[
                              SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                dense: true,
                                title: const Text(
                                  'Blank Watermarks Before Hindi OCR',
                                ),
                                subtitle: const Text(
                                  'Turns faint grey/colored stamps white before ML Kit Devanagari OCR runs',
                                ),
                                value: _cleanWatermarkBeforeOcr,
                                onChanged: (v) =>
                                    setState(() => _cleanWatermarkBeforeOcr = v),
                              ),
                              if (_cleanWatermarkBeforeOcr) ...[
                                Text(
                                  'Watermark Removal Strength (${(_watermarkStrength * 100).round()}%)',
                                  style: theme.textTheme.labelSmall,
                                ),
                                Slider(
                                  value: _watermarkStrength,
                                  min: 0.1,
                                  max: 1.0,
                                  divisions: 18,
                                  onChanged: (v) =>
                                      setState(() => _watermarkStrength = v),
                                ),
                              ],
                            ],
                            const SizedBox(height: 8),
                            TextField(
                              controller: _titleCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Word Output Filename (.docx)',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                            const SizedBox(height: 14),
                            FilledButton.icon(
                              onPressed: _isBusy ? null : _convertToWord,
                              icon: const Icon(Icons.auto_stories_rounded),
                              label: const Text('Convert to MS Word (.docx)'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],

                  // 3. Export Result & Immediate Open / Share Card
                  if (_savedRecord != null && _lastResult != null) ...[
                    const SizedBox(height: 12),
                    Card(
                      color: AppColors.scannerEmerald.withValues(alpha: 0.09),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.check_circle_rounded,
                                  color: AppColors.scannerEmerald,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    '${_savedRecord!.title}.docx Saved',
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '${_lastResult!.pageCount} page(s) • ${_lastResult!.paragraphCount} lines • ${_lastResult!.boldQuestionCount} bold question/answer rows • ${AppFormatters.formatBytes(_savedRecord!.sizeBytes)}\n'
                              'Engine: ${_lastResult!.ocrPageCount} OCR / ${_lastResult!.digitalPageCount} Digital Unicode page(s)',
                              style: theme.textTheme.bodySmall,
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: FilledButton.icon(
                                    onPressed: () => _openDocx(_savedRecord!),
                                    icon: const Icon(Icons.open_in_new_rounded),
                                    label: const Text('Open in Word'),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: OutlinedButton.icon(
                                    onPressed: () => ref
                                        .read(fileSaveServiceProvider)
                                        .shareFile(_savedRecord!),
                                    icon: const Icon(Icons.share_rounded),
                                    label: const Text('Share .docx'),
                                  ),
                                ),
                              ],
                            ),
                            if (_lastResult!.previewText.isNotEmpty) ...[
                              const Divider(height: 20),
                              Text(
                                'Extracted Word Layout Preview',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Container(
                                constraints: const BoxConstraints(
                                  maxHeight: 200,
                                ),
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: colorScheme.surface,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: colorScheme.outlineVariant,
                                  ),
                                ),
                                child: SingleChildScrollView(
                                  child: SelectableText(
                                    _lastResult!.previewText,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      height: 1.4,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (_isBusy)
              ProgressOverlay(
                message: _busyMessage,
                current: _progressCurrent,
                total: _progressTotal,
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickPdf() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf'],
    );
    if (result == null || result.files.single.path == null || !mounted) return;
    final path = result.files.single.path!;

    try {
      await PdfErrorHelper.validatePdfFile(path);
      if (!mounted) return;
      _titleCtrl.text = '${p.basenameWithoutExtension(path)}_HindiWord';
      setState(() {
        _preCleanedPages = null;
        _preCleanedImagePaths = null;
        _manualBlankBoxes = const <ManualBlankBox>[];
        _pdfPath = path;
        _lastResult = null;
        _savedRecord = null;
      });
      await _inspectPdf();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(PdfErrorHelper.friendlyMessage(e))),
      );
    }
  }

  Future<void> _convertToWord() async {
    setState(() {
      _isBusy = true;
      _busyMessage = 'Extracting Hindi & English text layout...';
      _progressCurrent = null;
      _progressTotal = null;
    });

    String? stagingDirToClean;
    try {
      final config = PdfToWordConfig(
        columnMode: _columnMode,
        engine: _engine,
        ignoreHeaderFooter: _ignoreHeaderFooter,
        topIgnoreFraction: _topIgnoreFrac,
        bottomIgnoreFraction: _bottomIgnoreFrac,
        insertPageBreaks: _insertPageBreaks,
        twoColumnPrintLayout: _twoColumnPrintLayout,
        smartParagraphReflow: _smartParagraphReflow,
        compactMcqRows: _compactMcqRows,
        cleanWatermarkBeforeOcr: _cleanWatermarkBeforeOcr,
        watermarkStrength: _watermarkStrength,
        manualBlankBoxes: _manualBlankBoxes,
      );

      final service = ref.read(pdfToWordServiceProvider);
      final PdfToWordResult result;
      if (_preCleanedImagePaths != null &&
          _preCleanedImagePaths!.isNotEmpty) {
        result = await service.convertCleanedPagePathsToDisk(
          cleanedPageFiles: _preCleanedImagePaths!,
          config: config,
          onProgress: (c, t, msg) {
            if (!mounted) return;
            setState(() {
              _progressCurrent = c;
              _progressTotal = t;
              _busyMessage = msg;
            });
          },
        );
      } else if (_preCleanedPages != null && _preCleanedPages!.isNotEmpty) {
        result = await service.convertCleanedPages(
          cleanedPages: _preCleanedPages!,
          config: config,
          onProgress: (c, t, msg) {
            if (!mounted) return;
            setState(() {
              _progressCurrent = c;
              _progressTotal = t;
              _busyMessage = msg;
            });
          },
        );
      } else {
        result = await service.convertPdfToDisk(
          pdfPath: _pdfPath!,
          config: config,
          onProgress: (c, t, msg) {
            if (!mounted) return;
            setState(() {
              _progressCurrent = c;
              _progressTotal = t;
              _busyMessage = msg;
            });
          },
        );
      }
      stagingDirToClean = result.stagingDirPath;

      final title = _titleCtrl.text.trim().isEmpty
          ? 'PDF_Scanner_Hindi_Word'
          : _titleCtrl.text.trim();
      final saver = ref.read(fileSaveServiceProvider);
      final HistoryRecord saved;
      if (result.outputDocxFile != null) {
        saved = await saver.saveStreamedFile(
          sourceFile: result.outputDocxFile!,
          title: title,
          extension: 'docx',
          toolName: 'PDF to Word (.docx)',
          subFolder: 'WordDocs',
        );
      } else {
        saved = await saver.saveBytes(
          bytes: await result.readDocxBytes(),
          title: title,
          extension: 'docx',
          toolName: 'PDF to Word (.docx)',
          subFolder: 'WordDocs',
        );
      }
      ref.invalidate(historyListProvider);

      if (!mounted) return;
      setState(() {
        _lastResult = result;
        _savedRecord = saved;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Saved ${saved.title}.docx (${result.pageCount} pages)'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(PdfErrorHelper.friendlyMessage(e))),
      );
    } finally {
      if (stagingDirToClean != null) {
        final d = Directory(stagingDirToClean);
        if (await d.exists()) {
          try {
            await d.delete(recursive: true);
          } catch (_) {}
        }
      }
      if (mounted) {
        setState(() {
          _isBusy = false;
          _progressCurrent = null;
          _progressTotal = null;
        });
      }
    }
  }

  Future<void> _openDocx(HistoryRecord record) async {
    final res = await ref.read(fileSaveServiceProvider).openFile(record);
    if (!mounted || res.success) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(res.message ?? 'Could not open Word document.')),
    );
  }
}
