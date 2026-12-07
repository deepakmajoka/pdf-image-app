import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:printing/printing.dart';

import '../../../core/database/history_db.dart';
import '../../../core/services/file_save_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/pdf_error_helper.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/progress_overlay.dart';
import '../../home/providers/history_provider.dart';
import '../services/pdf_advanced_service.dart';

/// PDF Page Organizer: inspect thumbnails, rotate (90°/180°/270°), delete & reorder.
class PdfOrganizerScreen extends ConsumerStatefulWidget {
  const PdfOrganizerScreen({super.key, this.initialTestItems});

  @visibleForTesting
  final List<PdfOrganizerPageItem>? initialTestItems;

  @override
  ConsumerState<PdfOrganizerScreen> createState() => _PdfOrganizerScreenState();
}

class _PdfOrganizerScreenState extends ConsumerState<PdfOrganizerScreen> {
  static const double _itemExtent = 96.0;

  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _jumpController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  String? _sourcePdfPath;
  List<PdfOrganizerPageItem> _originalItems = <PdfOrganizerPageItem>[];
  List<PdfOrganizerPageItem> _items = <PdfOrganizerPageItem>[];
  final List<List<PdfOrganizerPageItem>> _undoStack =
      <List<PdfOrganizerPageItem>>[];
  int? _highlightedOriginalPage;
  Timer? _highlightTimer;

  bool _isProcessing = false;
  String _progressMessage = 'Loading PDF pages...';
  int? _progressCurrent;
  int? _progressTotal;
  HistoryRecord? _savedRecord;

  @override
  void initState() {
    super.initState();
    final testItems = widget.initialTestItems;
    if (testItems != null && testItems.isNotEmpty) {
      _originalItems = List<PdfOrganizerPageItem>.from(testItems);
      _items = List<PdfOrganizerPageItem>.from(testItems);
      _nameController.text = 'test_organized';
    }
  }

  @override
  void dispose() {
    _highlightTimer?.cancel();
    _nameController.dispose();
    _jumpController.dispose();
    _scrollController.dispose();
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
        _undoStack.clear();
        _highlightedOriginalPage = null;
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
      _jumpController.clear();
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

  void _pushUndoSnapshot() {
    _undoStack.add(List<PdfOrganizerPageItem>.from(_items));
    if (_undoStack.length > 20) {
      _undoStack.removeAt(0);
    }
  }

  void _undoLastChange() {
    if (_undoStack.isEmpty) return;
    setState(() {
      _items = _undoStack.removeLast();
      _savedRecord = null;
    });
    _showSnack('Reverted last change (${_items.length} pages).');
  }

  void _jumpToPage() {
    if (_items.isEmpty) return;
    final typed = int.tryParse(_jumpController.text.trim());
    if (typed == null || typed < 1 || typed > _items.length) {
      _showSnack(
        'Enter a valid page number between 1 and ${_items.length}.',
        isError: true,
      );
      return;
    }

    FocusScope.of(context).unfocus();
    final targetIdx = typed - 1;
    final targetItem = _items[targetIdx];

    if (_scrollController.hasClients) {
      final rawOffset = targetIdx * _itemExtent;
      final clamped = rawOffset.clamp(
        0.0,
        _scrollController.position.maxScrollExtent,
      );
      _scrollController.animateTo(
        clamped,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
      );
    }

    _highlightTimer?.cancel();
    setState(() {
      _highlightedOriginalPage = targetItem.originalPageNumber;
    });
    _highlightTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() => _highlightedOriginalPage = null);
      }
    });
  }

  Future<void> _showDeleteByNumberDialog() async {
    if (_items.isEmpty) return;
    final total = _items.length;

    final deletedIndices = await showDialog<Set<int>>(
      context: context,
      builder: (_) => _DeletePagesDialog(totalPages: total),
    );
    if (deletedIndices == null || deletedIndices.isEmpty || !mounted) return;

    _pushUndoSnapshot();
    final updated = <PdfOrganizerPageItem>[];
    for (var i = 0; i < _items.length; i++) {
      if (!deletedIndices.contains(i + 1)) {
        updated.add(_items[i]);
      }
    }

    setState(() {
      _items = updated;
      _savedRecord = null;
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Removed ${deletedIndices.length} page(s). ${updated.length} remaining.',
        ),
        action: SnackBarAction(
          label: 'UNDO',
          onPressed: _undoLastChange,
        ),
      ),
    );
  }

  void _rotatePage(int index) {
    _pushUndoSnapshot();
    setState(() {
      final current = _items[index];
      _items[index] = current.copyWith(
        rotationDegrees: (current.rotationDegrees + 90) % 360,
      );
      _savedRecord = null;
    });
  }

  void _rotateAllPages() {
    if (_items.isEmpty) return;
    _pushUndoSnapshot();
    setState(() {
      _items = _items
          .map(
            (item) => item.copyWith(
              rotationDegrees: (item.rotationDegrees + 90) % 360,
            ),
          )
          .toList();
      _savedRecord = null;
    });
  }

  void _deletePage(int index) {
    if (_items.length <= 1) {
      _showSnack('A PDF must keep at least 1 page.', isError: true);
      return;
    }
    _pushUndoSnapshot();
    setState(() {
      _items.removeAt(index);
      _savedRecord = null;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Removed page (${_items.length} remaining).'),
        action: SnackBarAction(label: 'UNDO', onPressed: _undoLastChange),
      ),
    );
  }

  void _restoreAllPages() {
    _pushUndoSnapshot();
    setState(() {
      _items = List<PdfOrganizerPageItem>.from(_originalItems);
      _savedRecord = null;
    });
  }

  void _onReorder(int oldIndex, int newIndex) {
    _pushUndoSnapshot();
    setState(() {
      var targetIndex = newIndex;
      if (targetIndex > oldIndex) {
        targetIndex -= 1;
      }
      final moved = _items.removeAt(oldIndex);
      _items.insert(targetIndex, moved);
      _savedRecord = null;
    });
  }

  Future<void> _rebuildAndSave() async {
    final path = _sourcePdfPath;
    if (path == null || _items.isEmpty) return;

    setState(() {
      _isProcessing = true;
      _progressMessage = 'Streaming organized PDF in isolate...';
      _progressCurrent = 0;
      _progressTotal = _items.length;
    });

    String? stagingDirToClean;
    try {
      final title = _nameController.text.trim().isEmpty
          ? 'organized_pdf_${DateTime.now().millisecondsSinceEpoch}'
          : _nameController.text.trim();

      final sw = Stopwatch()..start();
      final outRes = await ref
          .read(pdfAdvancedServiceProvider)
          .rebuildOrganizedPdfToDisk(
            pdfPath: path,
            items: _items,
            title: title,
            onProgress: (current, total) {
              if (!mounted) return;
              setState(() {
                _progressCurrent = current;
                _progressTotal = total;
                _progressMessage = 'Writing page $current of $total...';
              });
            },
          );
      stagingDirToClean = outRes.stagingDirPath;

      final record = await ref
          .read(fileSaveServiceProvider)
          .saveStreamedFile(
            sourceFile: outRes.outputFile,
            title: title,
            extension: 'pdf',
            toolName: 'PDF Page Organizer',
            subFolder: 'OrganizedPDFs',
          );
      sw.stop();

      ref.invalidate(historyListProvider);
      ref.invalidate(totalStorageBytesProvider);

      if (!mounted) return;
      setState(() {
        _savedRecord = record;
      });
      _showSnack(
        'Saved ${record.title}.pdf (${AppFormatters.formatBytes(record.sizeBytes)}) in ${(sw.elapsedMilliseconds / 1000).toStringAsFixed(2)}s',
      );
    } catch (error) {
      if (mounted) {
        _showSnack(PdfErrorHelper.friendlyMessage(error), isError: true);
      }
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
          _isProcessing = false;
          _progressCurrent = null;
          _progressTotal = null;
        });
      }
    }
  }

  Future<void> _saveToDownloads() async {
    final record = _savedRecord;
    if (record == null) return;
    final file = File(record.filePath);
    if (!await file.exists()) return;
    final bytes = await file.readAsBytes();
    final res = await ref
        .read(fileSaveServiceProvider)
        .saveToDownloadsOrFiles(
          bytes: bytes,
          fileName: '${AppFormatters.sanitizeFileName(record.title)}.pdf',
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
    }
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
          bottomNavigationBar: const AdBannerFooter(),
          appBar: AppBar(
            title: const Text('PDF Page Organizer'),
            actions: [
              if (_items.isNotEmpty) ...[
                if (_undoStack.isNotEmpty)
                  IconButton(
                    tooltip: 'Undo Last Change',
                    onPressed: _isProcessing ? null : _undoLastChange,
                    icon: const Icon(Icons.undo_rounded),
                  ),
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
                    // Summary + Jump Bar + Bulk Delete Bar
                    Container(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                      color: scheme.surfaceContainerLow,
                      child: Column(
                        children: [
                          Row(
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
                                icon: const Icon(
                                  Icons.folder_open_rounded,
                                  size: 18,
                                ),
                                label: const Text('Change PDF'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _jumpController,
                                  keyboardType: TextInputType.number,
                                  inputFormatters: [
                                    FilteringTextInputFormatter.digitsOnly,
                                  ],
                                  onSubmitted: (_) => _jumpToPage(),
                                  decoration: InputDecoration(
                                    hintText:
                                        'Go to page # (1–${_items.length})',
                                    isDense: true,
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 8,
                                    ),
                                    border: const OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              FilledButton.tonal(
                                onPressed: _isProcessing ? null : _jumpToPage,
                                child: const Text('Jump'),
                              ),
                              const SizedBox(width: 6),
                              OutlinedButton.icon(
                                onPressed: _isProcessing
                                    ? null
                                    : _showDeleteByNumberDialog,
                                icon: Icon(
                                  Icons.delete_sweep_rounded,
                                  size: 18,
                                  color: scheme.error,
                                ),
                                label: Text(
                                  'Delete Pages',
                                  style: TextStyle(color: scheme.error),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: ReorderableListView.builder(
                        scrollController: _scrollController,
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                        itemCount: _items.length,
                        onReorder: _onReorder,
                        itemBuilder: (context, index) {
                          final item = _items[index];
                          final isHighlighted =
                              _highlightedOriginalPage ==
                              item.originalPageNumber;
                          return SizedBox(
                            key: ValueKey(
                              'org_page_${item.originalPageNumber}',
                            ),
                            height: _itemExtent,
                            child: Card(
                              margin: const EdgeInsets.only(bottom: 10),
                              color: isHighlighted
                                  ? AppColors.indigoPrimary.withValues(
                                      alpha: 0.12,
                                    )
                                  : null,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                                side: BorderSide(
                                  color: isHighlighted
                                      ? AppColors.indigoPrimary
                                      : scheme.outlineVariant.withValues(
                                          alpha: 0.5,
                                        ),
                                  width: isHighlighted ? 2.2 : 1.0,
                                ),
                              ),
                              child: Center(
                                child: ListTile(
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 4,
                                  ),
                                  leading: SizedBox(
                                    width: 52,
                                    height: 66,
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
                                              borderRadius:
                                                  BorderRadius.circular(7),
                                              child: RotatedBox(
                                                quarterTurns:
                                                    item.rotationDegrees ~/ 90,
                                                child: Image.memory(
                                                  item.thumbnailBytes!,
                                                  fit: BoxFit.contain,
                                                ),
                                              ),
                                            )
                                          : const Icon(
                                              Icons.description_outlined,
                                            ),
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
                                        icon: const Icon(
                                          Icons.rotate_right_rounded,
                                        ),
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
                              if (_savedRecord != null) ...[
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
                                        onPressed: () async {
                                          final f = File(
                                            _savedRecord!.filePath,
                                          );
                                          if (!await f.exists()) return;
                                          final b = await f.readAsBytes();
                                          await Printing.layoutPdf(
                                            onLayout: (_) async => b,
                                          );
                                        },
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

class _DeletePagesDialog extends StatefulWidget {
  const _DeletePagesDialog({required this.totalPages});

  final int totalPages;

  @override
  State<_DeletePagesDialog> createState() => _DeletePagesDialogState();
}

class _DeletePagesDialogState extends State<_DeletePagesDialog> {
  final TextEditingController _inputCtrl = TextEditingController();

  @override
  void dispose() {
    _inputCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.totalPages;
    final parsed = PdfAdvancedService.parsePageSelectionDetailed(
      _inputCtrl.text,
      maxPages: total,
    );
    final allDeleted =
        parsed.error == null &&
        parsed.pages.isNotEmpty &&
        parsed.pages.length >= total;
    final effectiveError = allDeleted
        ? 'A PDF must keep at least 1 page.'
        : parsed.error;
    final canDelete = effectiveError == null && parsed.pages.isNotEmpty;
    final remaining = total - parsed.pages.length;

    return AlertDialog(
      title: const Text('Delete Pages by Number'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Enter page numbers or ranges to remove from the current $total-page list (e.g. 5 or 4, 12, 45-50):',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _inputCtrl,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Pages / Ranges',
              hintText: 'e.g. 5 or 4, 12, 45-50',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 10),
          if (effectiveError != null)
            Text(
              effectiveError,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.error,
                fontWeight: FontWeight.w600,
              ),
            )
          else if (parsed.pages.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.securityAmber.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '${parsed.pages.length} page(s) will be removed • $remaining page(s) will remain',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: canDelete
              ? () => Navigator.of(context).pop(parsed.pages)
              : null,
          icon: const Icon(Icons.delete_sweep_rounded, size: 18),
          label: Text(
            parsed.pages.isEmpty ? 'Delete' : 'Delete ${parsed.pages.length}',
          ),
        ),
      ],
    );
  }
}
