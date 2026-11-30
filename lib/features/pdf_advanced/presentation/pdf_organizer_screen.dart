import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/database/history_db.dart';
import '../../../core/services/file_save_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/pdf_error_helper.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/progress_overlay.dart';
import '../../home/providers/history_provider.dart';
import '../services/pdf_advanced_service.dart';

/// PDF Page Organizer: inspect thumbnails, rotate (90°/180°/270°), delete & reorder.
class PdfOrganizerScreen extends ConsumerStatefulWidget {
  const PdfOrganizerScreen({super.key});

  @override
  ConsumerState<PdfOrganizerScreen> createState() => _PdfOrganizerScreenState();
}

class _PdfOrganizerScreenState extends ConsumerState<PdfOrganizerScreen> {
  final TextEditingController _nameController = TextEditingController();

  String? _sourcePdfPath;
  List<PdfOrganizerPageItem> _originalItems = <PdfOrganizerPageItem>[];
  List<PdfOrganizerPageItem> _items = <PdfOrganizerPageItem>[];

  bool _isProcessing = false;
  String _progressMessage = 'Loading PDF pages...';
  int? _progressCurrent;
  int? _progressTotal;
  HistoryRecord? _savedRecord;
  Uint8List? _lastOutputBytes;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _pickPdf() async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
      );
      final path = result?.files.single.path;
      if (path == null || !mounted) return;

      setState(() {
        _isProcessing = true;
        _progressMessage = 'Rendering PDF page thumbnails...';
        _progressCurrent = 0;
        _progressTotal = 1;
        _savedRecord = null;
        _lastOutputBytes = null;
      });

      final pages = await ref
          .read(pdfAdvancedServiceProvider)
          .inspectAllPages(
            path,
            onProgress: (current, total) {
              if (!mounted) return;
              setState(() {
                _progressCurrent = current;
                _progressTotal = total;
                _progressMessage = 'Loading page $current of $total...';
              });
            },
          );

      if (!mounted) return;
      _nameController.text = '${p.basenameWithoutExtension(path)}_organized';
      setState(() {
        _sourcePdfPath = path;
        _originalItems = pages;
        _items = List<PdfOrganizerPageItem>.from(pages);
      });
    } catch (error) {
      if (mounted) {
        _showSnack(PdfErrorHelper.friendlyMessage(error), isError: true);
      }
    } finally {
      if (mounted) {
        setState(() {
          _isProcessing = false;
          _progressCurrent = null;
          _progressTotal = null;
        });
      }
    }
  }

  void _rotatePage(int index) {
    setState(() {
      final current = _items[index];
      _items[index] = current.copyWith(
        rotationDegrees: (current.rotationDegrees + 90) % 360,
      );
      _savedRecord = null;
      _lastOutputBytes = null;
    });
  }

  void _rotateAllPages() {
    if (_items.isEmpty) return;
    setState(() {
      _items = _items
          .map(
            (item) => item.copyWith(
              rotationDegrees: (item.rotationDegrees + 90) % 360,
            ),
          )
          .toList();
      _savedRecord = null;
      _lastOutputBytes = null;
    });
  }

  void _deletePage(int index) {
    if (_items.length <= 1) {
      _showSnack('A PDF must keep at least 1 page.', isError: true);
      return;
    }
    setState(() {
      _items.removeAt(index);
      _savedRecord = null;
      _lastOutputBytes = null;
    });
  }

  void _restoreAllPages() {
    setState(() {
      _items = List<PdfOrganizerPageItem>.from(_originalItems);
      _savedRecord = null;
      _lastOutputBytes = null;
    });
  }

  void _onReorder(int oldIndex, int newIndex) {
    setState(() {
      var targetIndex = newIndex;
      if (targetIndex > oldIndex) {
        targetIndex -= 1;
      }
      final moved = _items.removeAt(oldIndex);
      _items.insert(targetIndex, moved);
      _savedRecord = null;
      _lastOutputBytes = null;
    });
  }

  Future<void> _rebuildAndSave() async {
    final path = _sourcePdfPath;
    if (path == null || _items.isEmpty) return;

    setState(() {
      _isProcessing = true;
      _progressMessage = 'Rebuilding organized PDF...';
      _progressCurrent = 0;
      _progressTotal = _items.length;
    });

    try {
      final title = _nameController.text.trim().isEmpty
          ? 'organized_pdf_${DateTime.now().millisecondsSinceEpoch}'
          : _nameController.text.trim();

      final bytes = await ref
          .read(pdfAdvancedServiceProvider)
          .rebuildOrganizedPdf(
            pdfPath: path,
            items: _items,
            title: title,
            onProgress: (current, total) {
              if (!mounted) return;
              setState(() {
                _progressCurrent = current;
                _progressTotal = total;
                _progressMessage = 'Processing page $current of $total...';
              });
            },
          );

      final record = await ref
          .read(fileSaveServiceProvider)
          .saveBytes(
            bytes: bytes,
            title: title,
            extension: 'pdf',
            toolName: 'PDF Page Organizer',
            subFolder: 'OrganizedPDFs',
          );

      ref.invalidate(historyListProvider);
      ref.invalidate(totalStorageBytesProvider);

      if (!mounted) return;
      setState(() {
        _lastOutputBytes = bytes;
        _savedRecord = record;
      });
      _showSnack(
        'Saved ${record.title}.pdf (${AppFormatters.formatBytes(bytes.length)})',
      );
    } catch (error) {
      if (mounted) {
        _showSnack(PdfErrorHelper.friendlyMessage(error), isError: true);
      }
    } finally {
      if (mounted) {
        setState(() {
          _isProcessing = false;
          _progressCurrent = null;
          _progressTotal = null;
        });
      }
    }
  }

  Future<void> _saveToDownloads() async {
    final bytes = _lastOutputBytes;
    if (bytes == null) return;
    final title = _nameController.text.trim().isEmpty
        ? 'organized_pdf'
        : _nameController.text.trim();
    final res = await ref
        .read(fileSaveServiceProvider)
        .saveToDownloadsOrFiles(
          bytes: bytes,
          fileName: '${AppFormatters.sanitizeFileName(title)}.pdf',
        );
    if (!mounted) return;
    _showSnack(
      res.message ?? (res.success ? 'Exported.' : 'Export cancelled.'),
      isError: !res.success && res.message != null,
    );
  }

  Future<void> _sharePdf() async {
    if (_savedRecord != null) {
      await ref.read(fileSaveServiceProvider).shareFile(_savedRecord!);
      return;
    }
    final bytes = _lastOutputBytes;
    if (bytes == null) return;
    final tempDir = await getTemporaryDirectory();
    final tempFile = File(
      p.join(
        tempDir.path,
        'organized_${DateTime.now().millisecondsSinceEpoch}.pdf',
      ),
    );
    await tempFile.writeAsBytes(bytes, flush: true);
    await SharePlus.instance.share(ShareParams(files: [XFile(tempFile.path)]));
  }

  void _showSnack(String message, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Theme.of(context).colorScheme.error : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Stack(
      children: [
        Scaffold(
          appBar: AppBar(
            title: const Text('PDF Page Organizer'),
            actions: [
              if (_items.isNotEmpty) ...[
                IconButton(
                  tooltip: 'Rotate All 90°',
                  onPressed: _isProcessing ? null : _rotateAllPages,
                  icon: const Icon(Icons.rotate_right_rounded),
                ),
                IconButton(
                  tooltip: 'Reset Changes',
                  onPressed: _isProcessing ? null : _restoreAllPages,
                  icon: const Icon(Icons.restart_alt_rounded),
                ),
              ],
            ],
          ),
          body: _items.isEmpty
              ? ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    FilledButton.icon(
                      onPressed: _isProcessing ? null : _pickPdf,
                      icon: const Icon(Icons.picture_as_pdf_rounded),
                      label: const Text('Pick Local PDF'),
                    ),
                    const SizedBox(height: 16),
                    ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 280),
                      child: Card(
                        child: EmptyStateView(
                          icon: Icons.swap_vert_rounded,
                          badgeIcon: Icons.rotate_90_degrees_cw_rounded,
                          accentColor: AppColors.pdfRed,
                          title: 'Rotate, Delete & Reorder Pages',
                          subtitle:
                              'Pick any local PDF to inspect page thumbnails, rotate pages by 90°/180°/270°, remove unwanted pages, and drag to reorder.',
                          actionLabel: 'Choose PDF',
                          actionIcon: Icons.folder_open_rounded,
                          onAction: _pickPdf,
                        ),
                      ),
                    ),
                  ],
                )
              : Column(
                  children: [
                    // Summary + Pick Another Bar
                    Container(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                      color: scheme.surfaceContainerLow,
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${_items.length} of ${_originalItems.length} pages kept • Drag handles to reorder',
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          TextButton.icon(
                            onPressed: _isProcessing ? null : _pickPdf,
                            icon: const Icon(Icons.folder_open_rounded, size: 18),
                            label: const Text('Change PDF'),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: ReorderableListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                        itemCount: _items.length,
                        onReorder: _onReorder,
                        itemBuilder: (context, index) {
                          final item = _items[index];
                          return Card(
                            key: ValueKey(
                              'org_page_${item.originalPageNumber}',
                            ),
                            margin: const EdgeInsets.only(bottom: 10),
                            child: ListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              leading: SizedBox(
                                width: 54,
                                height: 68,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: scheme.outlineVariant,
                                    ),
                                  ),
                                  child: item.thumbnailBytes != null
                                      ? ClipRRect(
                                          borderRadius: BorderRadius.circular(7),
                                          child: RotatedBox(
                                            quarterTurns:
                                                item.rotationDegrees ~/ 90,
                                            child: Image.memory(
                                              item.thumbnailBytes!,
                                              fit: BoxFit.contain,
                                            ),
                                          ),
                                        )
                                      : const Icon(Icons.description_outlined),
                                ),
                              ),
                              title: Text(
                                'Position #${index + 1} (Original Page ${item.originalPageNumber})',
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              subtitle: Text(
                                item.rotationDegrees == 0
                                    ? 'Orientation: 0°'
                                    : 'Rotated ${item.rotationDegrees}° CW',
                                style: theme.textTheme.bodySmall,
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: 'Rotate 90° CW',
                                    onPressed: () => _rotatePage(index),
                                    icon: const Icon(Icons.rotate_right_rounded),
                                  ),
                                  IconButton(
                                    tooltip: 'Delete Page',
                                    onPressed: () => _deletePage(index),
                                    icon: Icon(
                                      Icons.delete_outline_rounded,
                                      color: scheme.error,
                                    ),
                                  ),
                                  const Icon(Icons.drag_handle_rounded),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    // Bottom Rebuild & Save Controls
                    Material(
                      elevation: 6,
                      color: scheme.surface,
                      child: SafeArea(
                        top: false,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              TextField(
                                controller: _nameController,
                                decoration: const InputDecoration(
                                  labelText: 'Output PDF Name',
                                  isDense: true,
                                  prefixIcon: Icon(Icons.edit_rounded),
                                ),
                              ),
                              const SizedBox(height: 10),
                              FilledButton.icon(
                                onPressed: _isProcessing ? null : _rebuildAndSave,
                                icon: const Icon(Icons.save_alt_rounded),
                                label: const Text('Rebuild & Save PDF'),
                              ),
                              if (_lastOutputBytes != null) ...[
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    Expanded(
                                      child: OutlinedButton.icon(
                                        onPressed: _saveToDownloads,
                                        icon: const Icon(
                                          Icons.download_rounded,
                                          size: 18,
                                        ),
                                        label: const Text('Downloads'),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: OutlinedButton.icon(
                                        onPressed: () => Printing.layoutPdf(
                                          onLayout: (_) async =>
                                              _lastOutputBytes!,
                                        ),
                                        icon: const Icon(
                                          Icons.print_rounded,
                                          size: 18,
                                        ),
                                        label: const Text('Print'),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: OutlinedButton.icon(
                                        onPressed: _sharePdf,
                                        icon: const Icon(
                                          Icons.share_rounded,
                                          size: 18,
                                        ),
                                        label: const Text('Share'),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
        ),
        if (_isProcessing)
          ProgressOverlay(
            message: _progressMessage,
            current: _progressCurrent,
            total: _progressTotal,
          ),
      ],
    );
  }
}
