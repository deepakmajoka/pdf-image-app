import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:printing/printing.dart';

import '../../../core/services/file_save_service.dart';
import '../../../core/services/permission_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../../core/widgets/progress_overlay.dart';
import '../../home/providers/history_provider.dart';
import '../services/image_to_pdf_service.dart';

/// Multi-image to PDF converter with drag-and-drop reordering and layout options.
class ImageToPdfScreen extends ConsumerStatefulWidget {
  const ImageToPdfScreen({super.key});

  @override
  ConsumerState<ImageToPdfScreen> createState() => _ImageToPdfScreenState();
}

class _ImageToPdfScreenState extends ConsumerState<ImageToPdfScreen> {
  final List<File> _images = <File>[];
  PdfPageSizeOption _pageSize = PdfPageSizeOption.a4;
  PdfMarginOption _margin = PdfMarginOption.small;
  PdfOrientationOption _orientation = PdfOrientationOption.portrait;
  late final TextEditingController _nameController;
  bool _isBusy = false;
  int? _progressCurrent;
  int? _progressTotal;
  String? _progressMessage;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: _defaultTitle());
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  String _defaultTitle() {
    final now = DateTime.now();
    return 'Images_PDF_${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      bottomNavigationBar: const AdBannerFooter(),
      appBar: AppBar(
        title: const Text('Images to PDF'),
        actions: [
          if (_images.isNotEmpty)
            IconButton(
              tooltip: 'Preview PDF',
              onPressed: _isBusy ? null : _previewPdf,
              icon: const Icon(Icons.visibility_outlined),
            ),
          if (_images.isNotEmpty)
            TextButton(
              onPressed: _isBusy ? null : () => setState(() => _images.clear()),
              child: const Text('Clear'),
            ),
        ],
      ),
      body: SafeArea(
        child: Stack(
          children: [
            if (_images.isEmpty)
              _buildEmptyState(theme, colorScheme)
            else
              _buildWorkspace(theme, colorScheme),
            if (_isBusy)
              ProgressOverlay(
                message: _progressMessage ?? 'Building PDF offline...',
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
                      Icons.collections_bookmark_rounded,
                      size: 38,
                      color: AppColors.pdfRed,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Images to PDF Converter',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Select multiple photos, drag to reorder pages, customize page size, margins & orientation, and export offline.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.72),
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _isBusy ? null : _pickImages,
                      icon: const Icon(Icons.add_photo_alternate_outlined),
                      label: const Text('Pick Images from Gallery'),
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
          child: ReorderableListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            buildDefaultDragHandles: false,
            header: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _nameController,
                  decoration: const InputDecoration(
                    labelText: 'Output PDF Name',
                    prefixIcon: Icon(Icons.picture_as_pdf_outlined),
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
                          'Page Size',
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          child: SegmentedButton<PdfPageSizeOption>(
                            segments: [
                              for (final s in PdfPageSizeOption.values)
                                ButtonSegment(value: s, label: Text(s.label)),
                            ],
                            selected: <PdfPageSizeOption>{_pageSize},
                            onSelectionChanged: (sel) =>
                                setState(() => _pageSize = sel.first),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Margin',
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          child: SegmentedButton<PdfMarginOption>(
                            segments: [
                              for (final m in PdfMarginOption.values)
                                ButtonSegment(value: m, label: Text(m.label)),
                            ],
                            selected: <PdfMarginOption>{_margin},
                            onSelectionChanged: (sel) =>
                                setState(() => _margin = sel.first),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Orientation',
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          child: SegmentedButton<PdfOrientationOption>(
                            segments: [
                              for (final o in PdfOrientationOption.values)
                                ButtonSegment(value: o, label: Text(o.label)),
                            ],
                            selected: <PdfOrientationOption>{_orientation},
                            onSelectionChanged: (sel) =>
                                setState(() => _orientation = sel.first),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Pages (${_images.length}) — Drag to reorder',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _isBusy ? null : _pickImages,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Add More'),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
              ],
            ),
            itemCount: _images.length,
            onReorder: (oldIndex, newIndex) {
              setState(() {
                if (newIndex > oldIndex) newIndex -= 1;
                final item = _images.removeAt(oldIndex);
                _images.insert(newIndex, item);
              });
            },
            itemBuilder: (context, index) {
              final file = _images[index];
              final size = file.existsSync() ? file.lengthSync() : 0;
              return Padding(
                key: ValueKey('${file.path}_$index'),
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
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.file(
                            file,
                            width: 44,
                            height: 44,
                            fit: BoxFit.cover,
                          ),
                        ),
                      ],
                    ),
                    title: Text('Image ${index + 1}'),
                    subtitle: Text(AppFormatters.formatBytes(size)),
                    trailing: IconButton(
                      tooltip: 'Remove image',
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        color: colorScheme.error,
                      ),
                      onPressed: () => setState(() => _images.removeAt(index)),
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
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isBusy ? null : _previewPdf,
                  icon: const Icon(Icons.visibility_outlined, size: 18),
                  label: const Text('Preview'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: FilledButton.icon(
                  onPressed: _isBusy ? null : _generateAndSave,
                  icon: const Icon(Icons.picture_as_pdf_rounded, size: 18),
                  label: const Text('Generate & Save PDF'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _pickImages() async {
    final allowed = await PermissionService.ensurePhotosReadPermission(context);
    if (!allowed) return;
    try {
      final picked = await ref.read(imageToPdfServiceProvider).pickImages();
      if (!mounted || picked.isEmpty) return;
      setState(() => _images.addAll(picked));
    } catch (e) {
      if (!mounted) return;
      _showSnack('Failed to pick images: $e');
    }
  }

  Future<Uint8List> _buildPdfBytes({
    void Function(int current, int total)? onProgress,
  }) {
    return ref
        .read(imageToPdfServiceProvider)
        .buildPdf(
          imageFiles: _images,
          pageSize: _pageSize,
          margin: _margin,
          orientation: _orientation,
          onProgress: onProgress,
          title: _nameController.text,
        );
  }

  Future<void> _previewPdf() async {
    if (_images.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('PDF Preview')),
          body: PdfPreview(
            build: (_) => _buildPdfBytes(),
            canChangePageFormat: false,
            canChangeOrientation: false,
            canDebug: false,
          ),
        ),
      ),
    );
  }

  Future<void> _generateAndSave() async {
    if (_images.isEmpty) return;
    final rawTitle = _nameController.text.trim();
    final title = rawTitle.isEmpty ? _defaultTitle() : rawTitle;

    setState(() {
      _isBusy = true;
      _progressCurrent = 0;
      _progressTotal = _images.length;
      _progressMessage = 'Preparing ${_images.length} images...';
    });
    try {
      final bytes = await _buildPdfBytes(
        onProgress: (current, total) {
          if (!mounted) return;
          setState(() {
            _progressCurrent = current;
            _progressTotal = total;
            _progressMessage = 'Processing image $current of $total...';
          });
        },
      );
      final fileService = ref.read(fileSaveServiceProvider);
      final record = await fileService.saveBytes(
        bytes: bytes,
        title: title,
        extension: 'pdf',
        toolName: 'Images to PDF',
        subFolder: 'Converters',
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
          title: const Text('PDF Created'),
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
      _showSnack('Failed to generate PDF: $e');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}
