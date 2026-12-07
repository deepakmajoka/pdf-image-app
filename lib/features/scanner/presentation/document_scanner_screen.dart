import 'dart:io';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/history_db.dart';
import '../../../core/services/file_save_service.dart';
import '../../../core/services/permission_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../../core/widgets/progress_overlay.dart';
import '../../home/providers/history_provider.dart';
import '../services/document_scanner_service.dart';

/// Multi-page offline Document Scanner with reorder, delete, rename, and PDF/JPG export.
class DocumentScannerScreen extends ConsumerStatefulWidget {
  const DocumentScannerScreen({super.key});

  @override
  ConsumerState<DocumentScannerScreen> createState() =>
      _DocumentScannerScreenState();
}

class _DocumentScannerScreenState extends ConsumerState<DocumentScannerScreen> {
  final List<File> _pages = <File>[];
  late final TextEditingController _nameController;
  bool _isBusy = false;
  String? _busyMessage;
  int? _progressCurrent;
  int? _progressTotal;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: _defaultFileName());
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  String _defaultFileName() {
    final now = DateTime.now();
    final y = now.year.toString();
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    return 'Scan_$y$m${d}_$hh$mm';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      bottomNavigationBar: const AdBannerFooter(),
      appBar: AppBar(
        title: const Text('Document Scanner'),
        actions: [
          if (_pages.isNotEmpty)
            TextButton.icon(
              onPressed: _isBusy ? null : _confirmClearAll,
              icon: const Icon(Icons.delete_sweep_outlined, size: 18),
              label: const Text('Clear'),
            ),
        ],
      ),
      body: SafeArea(
        child: Stack(
          children: [
            if (_pages.isEmpty)
              _buildEmptyState(theme, colorScheme)
            else
              _buildWorkspace(theme, colorScheme),
            if (_isBusy)
              ProgressOverlay(
                message: _busyMessage ?? 'Processing offline...',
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
                      color: AppColors.scannerEmerald.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Icon(
                      Icons.document_scanner_rounded,
                      size: 38,
                      color: AppColors.scannerEmerald,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Smart Multi-Page Scanner',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Auto-detect edges, perspective-crop, and scan multiple pages completely offline on your device.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.72),
                    ),
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _isBusy
                          ? null
                          : () => _scanPages(ScannerSource.cameraAndGallery),
                      icon: const Icon(Icons.document_scanner_outlined),
                      label: const Text('Start Scanning Documents'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _isBusy
                              ? null
                              : () => _scanPages(ScannerSource.camera),
                          icon: const Icon(Icons.camera_alt_outlined, size: 18),
                          label: const Text('Camera'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _isBusy ? null : _pickFromGallery,
                          icon: const Icon(
                            Icons.photo_library_outlined,
                            size: 18,
                          ),
                          label: const Text('Gallery'),
                        ),
                      ),
                    ],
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
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _nameController,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  labelText: 'Output File Name',
                  hintText: 'Enter document title',
                  prefixIcon: const Icon(Icons.drive_file_rename_outline),
                  suffixIcon: IconButton(
                    tooltip: 'Reset default name',
                    onPressed: () {
                      _nameController.text = _defaultFileName();
                    },
                    icon: const Icon(Icons.refresh_rounded, size: 20),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.scannerEmerald.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '${_pages.length} ${_pages.length == 1 ? 'page' : 'pages'}',
                      style: const TextStyle(
                        color: AppColors.scannerEmerald,
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Drag ≡ to reorder pages • Tap thumbnail to inspect',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.65),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: ReorderableListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            buildDefaultDragHandles: false,
            itemCount: _pages.length,
            onReorder: _reorderPages,
            itemBuilder: (context, index) {
              final pageFile = _pages[index];
              return Padding(
                key: ValueKey('${pageFile.path}_$index'),
                padding: const EdgeInsets.only(bottom: 10),
                child: _ScannedPageCard(
                  index: index,
                  file: pageFile,
                  onTap: () => _openFullPreview(pageFile, index + 1),
                  onCrop: () => _cropPageAt(index),
                  onDelete: () => _deletePageAt(index),
                ),
              );
            },
          ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            border: Border(top: BorderSide(color: colorScheme.outlineVariant)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _isBusy
                          ? null
                          : () => _scanPages(ScannerSource.cameraAndGallery),
                      icon: const Icon(Icons.add_a_photo_outlined, size: 18),
                      label: const Text('Add Scan'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _isBusy ? null : _pickFromGallery,
                      icon: const Icon(
                        Icons.add_photo_alternate_outlined,
                        size: 18,
                      ),
                      label: const Text('Add Photos'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _isBusy ? null : _exportAsJpgs,
                      icon: const Icon(Icons.image_outlined, size: 18),
                      label: const Text('Export JPGs'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      onPressed: _isBusy ? null : _exportAsPdf,
                      icon: const Icon(Icons.picture_as_pdf_rounded, size: 18),
                      label: const Text('Save Merged PDF'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _scanPages(ScannerSource source) async {
    if (source == ScannerSource.camera ||
        source == ScannerSource.cameraAndGallery) {
      final allowed = await PermissionService.ensureCameraPermission(context);
      if (!allowed || !mounted) return;
    }

    setState(() {
      _isBusy = true;
      _progressCurrent = null;
      _progressTotal = null;
      _busyMessage = 'Opening offline document scanner...';
    });

    try {
      final scanner = ref.read(documentScannerServiceProvider);
      final scanned = await scanner.scanWithNativeScanner(source: source);
      if (!mounted) return;
      if (scanned.isNotEmpty) {
        setState(() => _pages.addAll(scanned));
      }
    } on CunningDocumentScannerException catch (e) {
      if (!mounted) return;
      if (await PermissionService.handleCameraError(context, e)) return;
      if (!mounted) return;
      _showMessage(e.message.isNotEmpty ? e.message : 'Document scan failed.');
    } on PlatformException catch (e) {
      if (!mounted) return;
      if (await PermissionService.handleCameraError(context, e)) return;
      if (!mounted) return;
      _showMessage(e.message ?? 'Scanner unavailable on this device.');
    } catch (e) {
      if (!mounted) return;
      if (await PermissionService.handleCameraError(context, e)) return;
      if (!mounted) return;
      _showMessage('Scan error: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
        });
      }
    }
  }

  Future<void> _pickFromGallery() async {
    final allowed = await PermissionService.ensurePhotosReadPermission(context);
    if (!allowed || !mounted) return;

    setState(() {
      _isBusy = true;
      _progressCurrent = null;
      _progressTotal = null;
      _busyMessage = 'Importing images from gallery...';
    });

    try {
      final scanner = ref.read(documentScannerServiceProvider);
      final picked = await scanner.pickFromGallery(allowMultiple: true);
      if (!mounted) return;
      if (picked.isNotEmpty) {
        setState(() => _pages.addAll(picked));
      }
    } catch (e) {
      if (!mounted) return;
      _showMessage('Failed to import images: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
        });
      }
    }
  }

  Future<void> _cropPageAt(int index) async {
    final primaryColor = Theme.of(context).colorScheme.primary;
    final scanner = ref.read(documentScannerServiceProvider);
    try {
      final cropped = await scanner.cropPage(
        _pages[index],
        primaryColor: primaryColor,
        title: 'Crop Page ${index + 1}',
      );
      if (!mounted || cropped == null) return;
      setState(() => _pages[index] = cropped);
    } catch (e) {
      if (!mounted) return;
      _showMessage('Crop failed: $e');
    }
  }

  void _reorderPages(int oldIndex, int newIndex) {
    setState(() {
      if (newIndex > oldIndex) {
        newIndex -= 1;
      }
      final moved = _pages.removeAt(oldIndex);
      _pages.insert(newIndex, moved);
    });
  }

  void _deletePageAt(int index) {
    final removed = _pages[index];
    setState(() => _pages.removeAt(index));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Removed Page ${index + 1}'),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            if (!mounted) return;
            setState(() {
              final insertIndex = index.clamp(0, _pages.length);
              _pages.insert(insertIndex, removed);
            });
          },
        ),
      ),
    );
  }

  Future<void> _confirmClearAll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear Scanned Pages?'),
        content: Text(
          'Discard all ${_pages.length} pages from this scan session?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      setState(() => _pages.clear());
    }
  }

  Future<void> _exportAsPdf() async {
    if (_pages.isEmpty) return;
    final rawTitle = _nameController.text.trim();
    final title = rawTitle.isEmpty ? _defaultFileName() : rawTitle;

    setState(() {
      _isBusy = true;
      _progressCurrent = 0;
      _progressTotal = _pages.length;
      _busyMessage = 'Building merged PDF offline...';
    });

    try {
      final scanner = ref.read(documentScannerServiceProvider);
      final fileService = ref.read(fileSaveServiceProvider);

      final pdfBytes = await scanner.buildMergedPdf(
        _pages,
        documentTitle: title,
        onProgress: (current, total) {
          if (!mounted) return;
          setState(() {
            _progressCurrent = current;
            _progressTotal = total;
            _busyMessage = 'Processing page $current of $total...';
          });
        },
      );
      final savedRecord = await fileService.saveBytes(
        bytes: pdfBytes,
        title: title,
        extension: 'pdf',
        toolName: 'Document Scanner',
        subFolder: 'Scans',
      );

      await ref.read(historyListProvider.notifier).refresh();
      if (!mounted) return;
      await _showSavedDialog(
        title: 'Merged PDF Saved',
        subtitle:
            '${savedRecord.title}.pdf (${AppFormatters.formatBytes(savedRecord.sizeBytes)}) saved locally.',
        primaryRecord: savedRecord,
      );
    } catch (e) {
      if (!mounted) return;
      _showMessage('PDF export failed: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
        });
      }
    }
  }

  Future<void> _exportAsJpgs() async {
    if (_pages.isEmpty) return;
    final rawTitle = _nameController.text.trim();
    final baseTitle = rawTitle.isEmpty ? _defaultFileName() : rawTitle;

    setState(() {
      _isBusy = true;
      _busyMessage = 'Exporting ${_pages.length} JPG images offline...';
    });

    try {
      final scanner = ref.read(documentScannerServiceProvider);
      final fileService = ref.read(fileSaveServiceProvider);
      final savedRecords = <HistoryRecord>[];

      for (var i = 0; i < _pages.length; i++) {
        final jpgBytes = await scanner.encodeAsJpg(_pages[i]);
        final pageTitle = _pages.length == 1
            ? baseTitle
            : '${baseTitle}_page_${i + 1}';
        final record = await fileService.saveBytes(
          bytes: jpgBytes,
          title: pageTitle,
          extension: 'jpg',
          toolName: 'Document Scanner',
          subFolder: 'Scans',
        );
        savedRecords.add(record);
      }

      await ref.read(historyListProvider.notifier).refresh();
      if (!mounted) return;

      final totalBytes = savedRecords.fold<int>(
        0,
        (sum, r) => sum + r.sizeBytes,
      );
      await _showSavedDialog(
        title: '${savedRecords.length} JPGs Saved',
        subtitle:
            'Saved ${savedRecords.length} ${savedRecords.length == 1 ? 'image' : 'images'} (${AppFormatters.formatBytes(totalBytes)}) to local history.',
        primaryRecord: savedRecords.first,
      );
    } catch (e) {
      if (!mounted) return;
      _showMessage('JPG export failed: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
        });
      }
    }
  }

  Future<void> _showSavedDialog({
    required String title,
    required String subtitle,
    required HistoryRecord primaryRecord,
  }) async {
    final fileService = ref.read(fileSaveServiceProvider);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(
          Icons.check_circle_rounded,
          color: AppColors.success,
          size: 40,
        ),
        title: Text(title),
        content: Text(subtitle, textAlign: TextAlign.center),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              fileService.shareFile(primaryRecord);
            },
            child: const Text('Share'),
          ),
          OutlinedButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              fileService.openFile(primaryRecord);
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
  }

  void _openFullPreview(File file, int pageNumber) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text('Page $pageNumber Preview')),
          backgroundColor: Colors.black,
          body: Center(
            child: InteractiveViewer(
              minScale: 0.5,
              maxScale: 4.0,
              child: Image.file(file, fit: BoxFit.contain),
            ),
          ),
        ),
      ),
    );
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}

class _ScannedPageCard extends StatelessWidget {
  const _ScannedPageCard({
    required this.index,
    required this.file,
    required this.onTap,
    required this.onCrop,
    required this.onDelete,
  });

  final int index;
  final File file;
  final VoidCallback onTap;
  final VoidCallback onCrop;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final sizeBytes = file.existsSync() ? file.lengthSync() : 0;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              ReorderableDragStartListener(
                index: index,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 12,
                  ),
                  child: Icon(
                    Icons.drag_handle_rounded,
                    color: colorScheme.onSurface.withValues(alpha: 0.5),
                  ),
                ),
              ),
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.file(
                  file,
                  width: 60,
                  height: 76,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Container(
                    width: 60,
                    height: 76,
                    color: colorScheme.surfaceContainerHighest,
                    child: const Icon(Icons.broken_image_outlined),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Page ${index + 1}',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      AppFormatters.formatBytes(sizeBytes),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.65),
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Crop page',
                onPressed: onCrop,
                icon: const Icon(Icons.crop_rounded, size: 20),
              ),
              IconButton(
                tooltip: 'Delete page',
                onPressed: onDelete,
                icon: Icon(
                  Icons.delete_outline_rounded,
                  size: 20,
                  color: colorScheme.error,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
