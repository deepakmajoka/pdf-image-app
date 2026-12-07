import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/database/history_db.dart';
import '../../../core/services/file_save_service.dart';
import '../../../core/services/permission_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/pdf_error_helper.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../../core/widgets/progress_overlay.dart';
import '../../home/providers/history_provider.dart';
import '../services/pdf_to_image_service.dart';

/// Offline PDF to High-DPI Images converter using `pdfx`.
class PdfToImageScreen extends ConsumerStatefulWidget {
  const PdfToImageScreen({super.key});

  @override
  ConsumerState<PdfToImageScreen> createState() => _PdfToImageScreenState();
}

class _PdfToImageScreenState extends ConsumerState<PdfToImageScreen> {
  String? _pdfPath;
  String? _pdfName;
  int _pageCount = 0;
  List<Uint8List?> _thumbnails = const <Uint8List?>[];
  final Set<int> _selectedPages = <int>{};

  PdfRenderDpi _dpi = PdfRenderDpi.dpi200;
  PdfToImageFormat _format = PdfToImageFormat.jpg;
  final TextEditingController _rangeController = TextEditingController();
  late final TextEditingController _baseNameController;

  bool _isBusy = false;
  String? _progressLabel;
  int? _progressCurrent;
  int? _progressTotal;
  bool _alsoSaveToGallery = false;

  @override
  void initState() {
    super.initState();
    _baseNameController = TextEditingController(text: 'PDF_Page');
  }

  @override
  void dispose() {
    _rangeController.dispose();
    _baseNameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      bottomNavigationBar: const AdBannerFooter(),
      appBar: AppBar(
        title: const Text('PDF to Images'),
        actions: [
          if (_pdfPath != null)
            TextButton.icon(
              onPressed: _isBusy ? null : _pickPdf,
              icon: const Icon(Icons.folder_open_rounded, size: 18),
              label: const Text('Change PDF'),
            ),
        ],
      ),
      body: SafeArea(
        child: Stack(
          children: [
            if (_pdfPath == null)
              _buildPickerState(theme, colorScheme)
            else
              _buildWorkspace(theme, colorScheme),
            if (_isBusy)
              ProgressOverlay(
                message: _progressLabel ?? 'Rendering pages offline...',
                current: _progressCurrent,
                total: _progressTotal,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildPickerState(ThemeData theme, ColorScheme colorScheme) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      color: AppColors.imageBlue.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Icon(
                      Icons.burst_mode_rounded,
                      size: 38,
                      color: AppColors.imageBlue,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'PDF to High-DPI Images',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Render any local PDF page at 200–300 DPI offline. Select all or specific pages and save as JPG or PNG.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.72),
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _isBusy ? null : _pickPdf,
                      icon: const Icon(Icons.picture_as_pdf_outlined),
                      label: const Text('Select Local PDF'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWorkspace(ThemeData theme, ColorScheme colorScheme) {
    return Column(
      children: [
        Expanded(
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Card(
                        child: ListTile(
                          leading: const Icon(
                            Icons.picture_as_pdf_rounded,
                            color: AppColors.pdfRed,
                          ),
                          title: Text(
                            _pdfName ?? 'Selected PDF',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            '$_pageCount ${_pageCount == 1 ? 'page' : 'pages'} • ${_selectedPages.length} selected',
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _baseNameController,
                        decoration: const InputDecoration(
                          labelText: 'Output File Prefix',
                          hintText: 'e.g. Contract',
                        ),
                      ),
                      const SizedBox(height: 12),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Render Quality (DPI)',
                                style: theme.textTheme.labelLarge?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 8),
                              SizedBox(
                                width: double.infinity,
                                child: SegmentedButton<PdfRenderDpi>(
                                  segments: [
                                    for (final d in PdfRenderDpi.values)
                                      ButtonSegment(
                                        value: d,
                                        label: Text(d.label),
                                      ),
                                  ],
                                  selected: <PdfRenderDpi>{_dpi},
                                  onSelectionChanged: (sel) =>
                                      setState(() => _dpi = sel.first),
                                ),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'Image Format',
                                style: theme.textTheme.labelLarge?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 8),
                              SizedBox(
                                width: double.infinity,
                                child: SegmentedButton<PdfToImageFormat>(
                                  segments: [
                                    for (final f in PdfToImageFormat.values)
                                      ButtonSegment(
                                        value: f,
                                        label: Text(f.label),
                                      ),
                                  ],
                                  selected: <PdfToImageFormat>{_format},
                                  onSelectionChanged: (sel) =>
                                      setState(() => _format = sel.first),
                                ),
                              ),
                              const SizedBox(height: 8),
                              SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text(
                                  'Also Save to Photos Gallery',
                                ),
                                subtitle: const Text(
                                  'Save rendered images directly to your phone gallery',
                                ),
                                value: _alsoSaveToGallery,
                                onChanged: (val) =>
                                    setState(() => _alsoSaveToGallery = val),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _rangeController,
                              decoration: const InputDecoration(
                                labelText: 'Page Range (optional)',
                                hintText: 'e.g. 1-3, 5',
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.tonal(
                            onPressed: _applyRangeExpression,
                            child: const Text('Apply'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Tap pages to select',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Row(
                            children: [
                              TextButton(
                                onPressed: _selectAll,
                                child: const Text('Select All'),
                              ),
                              TextButton(
                                onPressed: () =>
                                    setState(() => _selectedPages.clear()),
                                child: const Text('None'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                sliver: SliverGrid(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 150,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 0.74,
                  ),
                  delegate: SliverChildBuilderDelegate((context, index) {
                    final pageNum = index + 1;
                    final isSelected = _selectedPages.contains(pageNum);
                    final thumb = index < _thumbnails.length
                        ? _thumbnails[index]
                        : null;

                    return InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () {
                        setState(() {
                          if (isSelected) {
                            _selectedPages.remove(pageNum);
                          } else {
                            _selectedPages.add(pageNum);
                          }
                        });
                      },
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isSelected
                                ? colorScheme.primary
                                : colorScheme.outlineVariant,
                            width: isSelected ? 2.2 : 1,
                          ),
                          color: colorScheme.surface,
                        ),
                        child: Column(
                          children: [
                            Expanded(
                              child: ClipRRect(
                                borderRadius: const BorderRadius.vertical(
                                  top: Radius.circular(10),
                                ),
                                child: thumb != null
                                    ? Image.memory(thumb, fit: BoxFit.contain)
                                    : Center(
                                        child: Text(
                                          'P$pageNum',
                                          style: theme.textTheme.titleMedium,
                                        ),
                                      ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? colorScheme.primaryContainer
                                    : colorScheme.surfaceContainerLow,
                                borderRadius: const BorderRadius.vertical(
                                  bottom: Radius.circular(10),
                                ),
                              ),
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'Page $pageNum',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: isSelected
                                          ? colorScheme.onPrimaryContainer
                                          : null,
                                    ),
                                  ),
                                  Icon(
                                    isSelected
                                        ? Icons.check_circle_rounded
                                        : Icons.radio_button_unchecked_rounded,
                                    size: 16,
                                    color: isSelected
                                        ? colorScheme.primary
                                        : colorScheme.onSurface.withValues(
                                            alpha: 0.45,
                                          ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }, childCount: _pageCount),
                ),
              ),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            border: Border(top: BorderSide(color: colorScheme.outlineVariant)),
          ),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _isBusy || _selectedPages.isEmpty
                  ? null
                  : _exportSelectedPages,
              icon: const Icon(Icons.image_rounded),
              label: Text(
                'Export ${_selectedPages.length} ${_selectedPages.length == 1 ? 'Page' : 'Pages'} as ${_format.label}',
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _pickPdf() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf'],
    );
    if (!mounted || result == null || result.files.isEmpty) return;
    final path = result.files.single.path;
    if (path == null) return;

    setState(() {
      _isBusy = true;
      _progressLabel = 'Loading PDF pages...';
    });

    try {
      final summary = await ref
          .read(pdfToImageServiceProvider)
          .loadPdfSummary(path);
      if (!mounted) return;
      final base = p.basenameWithoutExtension(path);
      setState(() {
        _pdfPath = path;
        _pdfName = p.basename(path);
        _pageCount = summary.pageCount;
        _thumbnails = summary.thumbnails;
        _selectedPages
          ..clear()
          ..addAll(List<int>.generate(summary.pageCount, (i) => i + 1));
        _baseNameController.text = base.isNotEmpty ? base : 'PDF_Page';
      });
    } catch (e) {
      if (!mounted) return;
      _showSnack(PdfErrorHelper.friendlyMessage(e));
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _progressLabel = null;
          _progressCurrent = null;
          _progressTotal = null;
        });
      }
    }
  }

  void _selectAll() {
    setState(() {
      _selectedPages
        ..clear()
        ..addAll(List<int>.generate(_pageCount, (i) => i + 1));
    });
  }

  void _applyRangeExpression() {
    final parsed = PdfToImageService.parsePageRange(
      _rangeController.text,
      _pageCount,
    );
    if (parsed.isEmpty) {
      _showSnack('Enter valid page numbers between 1 and $_pageCount.');
      return;
    }
    setState(() {
      _selectedPages
        ..clear()
        ..addAll(parsed);
    });
  }

  Future<void> _exportSelectedPages() async {
    if (_pdfPath == null || _selectedPages.isEmpty) return;
    if (_alsoSaveToGallery) {
      final allowed = await PermissionService.ensureGalleryWritePermission(
        context,
      );
      if (!allowed || !mounted) return;
    }
    final prefix = _baseNameController.text.trim().isEmpty
        ? 'PDF_Page'
        : _baseNameController.text.trim();

    setState(() {
      _isBusy = true;
      _progressCurrent = 0;
      _progressTotal = _selectedPages.length;
      _progressLabel =
          'Processing page 0 of ${_selectedPages.length} at ${_dpi.label}...';
    });

    try {
      final service = ref.read(pdfToImageServiceProvider);
      final fileService = ref.read(fileSaveServiceProvider);
      final savedRecords = <HistoryRecord>[];

      await service.renderPagesStreamed(
        pdfPath: _pdfPath!,
        pageNumbers: _selectedPages.toList(),
        dpi: _dpi.dpi,
        format: _format,
        onProgress: (completed, total) {
          if (!mounted) return;
          setState(() {
            _progressCurrent = completed;
            _progressTotal = total;
            _progressLabel =
                'Processing page $completed of $total at ${_dpi.label}...';
          });
        },
        onPageRendered: (page) async {
          final pageTitle = '${prefix}_p${page.pageNumber}';
          final rec = await fileService.saveBytes(
            bytes: page.bytes,
            title: pageTitle,
            extension: _format.extension,
            toolName: 'PDF to Images',
            subFolder: 'PDFImages',
          );
          savedRecords.add(rec);
          if (_alsoSaveToGallery) {
            await fileService.saveImageToGallery(
              bytes: page.bytes,
              name: pageTitle,
            );
          }
        },
      );

      await ref.read(historyListProvider.notifier).refresh();
      if (!mounted || savedRecords.isEmpty) return;

      final totalBytes = savedRecords.fold<int>(
        0,
        (sum, r) => sum + r.sizeBytes,
      );
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          icon: const Icon(
            Icons.check_circle_rounded,
            color: AppColors.success,
            size: 40,
          ),
          title: Text('${savedRecords.length} Images Saved'),
          content: Text(
            'Rendered at ${_dpi.label} (${AppFormatters.formatBytes(totalBytes)})${_alsoSaveToGallery ? ' and saved to Photos Gallery' : ''}.',
            textAlign: TextAlign.center,
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                fileService.shareFile(savedRecords.first);
              },
              child: const Text('Share First'),
            ),
            OutlinedButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                fileService.openFile(savedRecords.first);
              },
              child: const Text('Open First'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Done'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      _showSnack('Export failed: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _progressLabel = null;
        });
      }
    }
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}
