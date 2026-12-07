import 'dart:io';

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

class _MergePdfEntry {
  const _MergePdfEntry({
    required this.path,
    required this.name,
    required this.sizeBytes,
    required this.pageCount,
  });

  final String path;
  final String name;
  final int sizeBytes;
  final int pageCount;
}

/// Offline PDF Merger: pick 2+ local PDFs, reorder, and combine all pages.
class PdfMergeScreen extends ConsumerStatefulWidget {
  const PdfMergeScreen({super.key});

  @override
  ConsumerState<PdfMergeScreen> createState() => _PdfMergeScreenState();
}

class _PdfMergeScreenState extends ConsumerState<PdfMergeScreen> {
  final List<_MergePdfEntry> _entries = <_MergePdfEntry>[];
  late final TextEditingController _nameController;
  bool _isBusy = false;
  String? _busyMessage;
  int? _progressCurrent;
  int? _progressTotal;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: _defaultName());
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  String _defaultName() {
    final now = DateTime.now();
    return 'Merged_${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
  }

  int get _totalPages => _entries.fold<int>(0, (sum, e) => sum + e.pageCount);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      bottomNavigationBar: const AdBannerFooter(),
      appBar: AppBar(
        title: const Text('Merge PDFs'),
        actions: [
          if (_entries.isNotEmpty)
            TextButton(
              onPressed: _isBusy ? null : () => setState(() => _entries.clear()),
              child: const Text('Clear'),
            ),
        ],
      ),
      body: SafeArea(
        child: Stack(
          children: [
            if (_entries.isEmpty)
              _buildEmptyState(theme, colorScheme)
            else
              _buildWorkspace(theme, colorScheme),
            if (_isBusy)
              ProgressOverlay(
                message: _busyMessage ?? 'Merging PDFs offline...',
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
                      Icons.call_merge_rounded,
                      size: 38,
                      color: AppColors.pdfRed,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Merge Multiple PDFs',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Pick 2 or more local PDF files, drag to arrange their order, and combine all pages into one PDF offline.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.72),
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _isBusy ? null : _pickPdfs,
                      icon: const Icon(Icons.folder_open_rounded),
                      label: const Text('Select PDF Files'),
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
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: 'Merged PDF Name',
                  prefixIcon: Icon(Icons.picture_as_pdf_outlined),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '${_entries.length} PDFs • $_totalPages total pages',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _isBusy ? null : _pickPdfs,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Add PDFs'),
                  ),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: ReorderableListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            buildDefaultDragHandles: false,
            itemCount: _entries.length,
            onReorder: (oldIndex, newIndex) {
              setState(() {
                if (newIndex > oldIndex) newIndex -= 1;
                final item = _entries.removeAt(oldIndex);
                _entries.insert(newIndex, item);
              });
            },
            itemBuilder: (context, index) {
              final item = _entries[index];
              return Padding(
                key: ValueKey('${item.path}_$index'),
                padding: const EdgeInsets.only(bottom: 8),
                child: Card(
                  child: ListTile(
                    leading: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ReorderableDragStartListener(
                          index: index,
                          child: const Icon(Icons.drag_handle_rounded),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: AppColors.pdfRed.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.picture_as_pdf_rounded,
                            color: AppColors.pdfRed,
                            size: 20,
                          ),
                        ),
                      ],
                    ),
                    title: Text(
                      item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '${item.pageCount} ${item.pageCount == 1 ? 'page' : 'pages'} • ${AppFormatters.formatBytes(item.sizeBytes)}',
                    ),
                    trailing: IconButton(
                      tooltip: 'Remove',
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        color: colorScheme.error,
                      ),
                      onPressed: () => setState(() => _entries.removeAt(index)),
                    ),
                  ),
                ),
              );
            },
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
              onPressed: _isBusy || _entries.length < 2 ? null : _mergeAndSave,
              icon: const Icon(Icons.call_merge_rounded),
              label: Text(
                _entries.length < 2
                    ? 'Add at least ${2 - _entries.length} more PDF'
                    : 'Merge ${_entries.length} PDFs ($_totalPages pages)',
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _pickPdfs() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf'],
      allowMultiple: true,
    );
    if (!mounted || picked == null || picked.files.isEmpty) return;

    setState(() {
      _isBusy = true;
      _busyMessage = 'Reading PDF metadata...';
    });

    try {
      final toolkit = ref.read(pdfToolkitServiceProvider);
      final added = <_MergePdfEntry>[];
      for (final pf in picked.files) {
        final path = pf.path;
        if (path == null) continue;
        final info = await toolkit.inspectPdf(path, maxThumbnails: 0);
        final fileSize = await File(path).length();
        added.add(
          _MergePdfEntry(
            path: path,
            name: p.basename(path),
            sizeBytes: fileSize,
            pageCount: info.pageCount,
          ),
        );
      }
      if (!mounted) return;
      setState(() => _entries.addAll(added));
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

  Future<void> _mergeAndSave() async {
    if (_entries.length < 2) return;
    final rawTitle = _nameController.text.trim();
    final title = rawTitle.isEmpty ? _defaultName() : rawTitle;

    setState(() {
      _isBusy = true;
      _progressCurrent = 0;
      _progressTotal = _totalPages;
      _busyMessage = 'Processing page 0 of $_totalPages...';
    });

    try {
      final toolkit = ref.read(pdfToolkitServiceProvider);
      final bytes = await toolkit.mergePdfs(
        pdfPaths: _entries.map((e) => e.path).toList(),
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
        toolName: 'Merge PDFs',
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
          title: const Text('PDFs Merged'),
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
      _showSnack('Merge failed: $e');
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
