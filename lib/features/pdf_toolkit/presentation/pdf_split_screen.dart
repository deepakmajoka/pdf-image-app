import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/services/file_save_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/pdf_error_helper.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../../core/widgets/progress_overlay.dart';
import '../../home/providers/history_provider.dart';
import '../services/pdf_toolkit_service.dart';

/// Offline PDF Split / Extract Pages tool with thumbnails and range parser.
class PdfSplitScreen extends ConsumerStatefulWidget {
  const PdfSplitScreen({super.key});

  @override
  ConsumerState<PdfSplitScreen> createState() => _PdfSplitScreenState();
}

class _PdfSplitScreenState extends ConsumerState<PdfSplitScreen> {
  String? _pdfPath;
  String? _pdfName;
  int _pageCount = 0;
  List<Uint8List?> _thumbnails = const <Uint8List?>[];
  final Set<int> _selectedPages = <int>{};

  final TextEditingController _rangeController = TextEditingController();
  late final TextEditingController _nameController;
  bool _isBusy = false;
  String? _busyMessage;
  int? _progressCurrent;
  int? _progressTotal;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: 'Extracted_Pages');
  }

  @override
  void dispose() {
    _rangeController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      bottomNavigationBar: const AdBannerFooter(),
      appBar: AppBar(
        title: const Text('Split & Extract PDF'),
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
              _buildEmptyState(theme, colorScheme)
            else
              _buildWorkspace(theme, colorScheme),
            if (_isBusy)
              ProgressOverlay(
                message: _busyMessage ?? 'Processing PDF...',
                current: _progressCurrent,
                total: _progressTotal,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(ThemeData theme, ColorScheme colorScheme) {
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
                      color: AppColors.pdfRed.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Icon(
                      Icons.call_split_rounded,
                      size: 38,
                      color: AppColors.pdfRed,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Split & Extract PDF Pages',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Pick a local PDF, preview page thumbnails, and extract selected pages (e.g. 1, 3, 5-8) into a new PDF.',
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
                            _pdfName ?? 'PDF',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            '$_pageCount pages • ${_selectedPages.length} selected',
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _nameController,
                        decoration: const InputDecoration(
                          labelText: 'Output PDF Name',
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _rangeController,
                              decoration: const InputDecoration(
                                labelText: 'Pages to Extract',
                                hintText: 'e.g. 1, 3, 5-8',
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.tonal(
                            onPressed: _applyRange,
                            child: const Text('Apply'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: [
                          ActionChip(
                            label: const Text('All'),
                            onPressed: () => setState(() {
                              _selectedPages
                                ..clear()
                                ..addAll(
                                  List<int>.generate(_pageCount, (i) => i + 1),
                                );
                            }),
                          ),
                          ActionChip(
                            label: const Text('Odd'),
                            onPressed: () => setState(() {
                              _selectedPages
                                ..clear()
                                ..addAll(
                                  List<int>.generate(
                                    _pageCount,
                                    (i) => i + 1,
                                  ).where((p) => p.isOdd),
                                );
                            }),
                          ),
                          ActionChip(
                            label: const Text('Even'),
                            onPressed: () => setState(() {
                              _selectedPages
                                ..clear()
                                ..addAll(
                                  List<int>.generate(
                                    _pageCount,
                                    (i) => i + 1,
                                  ).where((p) => p.isEven),
                                );
                            }),
                          ),
                          ActionChip(
                            label: const Text('Clear'),
                            onPressed: () =>
                                setState(() => _selectedPages.clear()),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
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
                                    : Center(child: Text('P$pageNum')),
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
                  : _extractAndSave,
              icon: const Icon(Icons.call_split_rounded),
              label: Text(
                'Extract ${_selectedPages.length} ${_selectedPages.length == 1 ? 'Page' : 'Pages'} to PDF',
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
      _busyMessage = 'Generating page thumbnails...';
    });

    try {
      final info = await ref.read(pdfToolkitServiceProvider).inspectPdf(path);
      if (!mounted) return;
      final base = p.basenameWithoutExtension(path);
      setState(() {
        _pdfPath = path;
        _pdfName = p.basename(path);
        _pageCount = info.pageCount;
        _thumbnails = info.thumbnails;
        _selectedPages
          ..clear()
          ..add(1);
        _nameController.text = '${base.isNotEmpty ? base : 'PDF'}_extracted';
      });
    } catch (e) {
      if (!mounted) return;
      _showSnack(PdfErrorHelper.friendlyMessage(e));
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
          _progressCurrent = null;
          _progressTotal = null;
        });
      }
    }
  }

  void _applyRange() {
    final parsed = PdfToolkitService.parsePageSelection(
      _rangeController.text,
      _pageCount,
    );
    if (parsed.isEmpty) {
      _showSnack('Enter page numbers like 1, 3, 5-8 (max $_pageCount).');
      return;
    }
    setState(() {
      _selectedPages
        ..clear()
        ..addAll(parsed);
    });
  }

  Future<void> _extractAndSave() async {
    if (_pdfPath == null || _selectedPages.isEmpty) return;
    final pages = _selectedPages.toList()..sort();
    final title = _nameController.text.trim().isEmpty
        ? 'Extracted_Pages'
        : _nameController.text.trim();

    setState(() {
      _isBusy = true;
      _progressCurrent = 0;
      _progressTotal = pages.length;
      _busyMessage = 'Processing page 0 of ${pages.length}...';
    });

    try {
      final bytes = await ref
          .read(pdfToolkitServiceProvider)
          .extractPages(
            pdfPath: _pdfPath!,
            pageNumbers: pages,
            title: title,
            onProgress: (current, total) {
              if (!mounted) return;
              setState(() {
                _progressCurrent = current;
                _progressTotal = total;
                _busyMessage = 'Processing page $current of $total...';
              });
            },
          );

      final fileService = ref.read(fileSaveServiceProvider);
      final record = await fileService.saveBytes(
        bytes: bytes,
        title: title,
        extension: 'pdf',
        toolName: 'Split PDF',
        subFolder: 'PDFToolkit',
      );
      await ref.read(historyListProvider.notifier).refresh();
      if (!mounted) return;

      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          icon: const Icon(
            Icons.check_circle_rounded,
            color: AppColors.success,
            size: 40,
          ),
          title: const Text('Pages Extracted'),
          content: Text(
            '${record.title}.pdf (${AppFormatters.formatBytes(record.sizeBytes)}) saved locally.',
            textAlign: TextAlign.center,
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                fileService.shareFile(record);
              },
              child: const Text('Share'),
            ),
            OutlinedButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                fileService.openFile(record);
              },
              child: const Text('Open'),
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
      _showSnack('Extraction failed: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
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
