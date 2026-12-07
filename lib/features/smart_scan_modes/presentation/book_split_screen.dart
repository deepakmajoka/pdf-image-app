import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/database/history_db.dart';
import '../../../core/services/file_save_service.dart';
import '../../../core/services/permission_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../../core/widgets/progress_overlay.dart';
import '../../home/providers/history_provider.dart';
import '../services/book_split_service.dart';

class _QueuedBookSpread {
  _QueuedBookSpread({required this.file});

  final File file;
  double splitRatio = 0.50;
  bool rightToLeft = false;
}

/// Captures/picks open two-page book spreads, previews an adjustable vertical
/// center split line, slices Left & Right pages cleanly, and builds a PDF.
class BookSplitScreen extends ConsumerStatefulWidget {
  const BookSplitScreen({super.key});

  @override
  ConsumerState<BookSplitScreen> createState() => _BookSplitScreenState();
}

class _BookSplitScreenState extends ConsumerState<BookSplitScreen> {
  final ImagePicker _picker = ImagePicker();
  final List<_QueuedBookSpread> _spreads = <_QueuedBookSpread>[];
  final TextEditingController _titleController = TextEditingController();

  int _selectedIndex = 0;
  bool _isBusy = false;
  String _busyMessage = 'Slicing pages...';
  int? _progressCurrent;
  int? _progressTotal;

  BookSplitPdfResult? _lastResult;
  HistoryRecord? _savedRecord;

  @override
  void initState() {
    super.initState();
    _titleController.text = _defaultTitle();
  }

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  String _defaultTitle() {
    final now = DateTime.now();
    return 'BookSplit_${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
  }

  _QueuedBookSpread? get _activeSpread =>
      _spreads.isEmpty ? null : _spreads[_selectedIndex.clamp(0, _spreads.length - 1)];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final active = _activeSpread;

    return Scaffold(
      bottomNavigationBar: const AdBannerFooter(),
      appBar: AppBar(title: const Text('Book Split Mode (2-Page Cutter)')),
      body: SafeArea(
        child: Stack(
          children: [
            SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.menu_book_rounded,
                                color: AppColors.tealAccent,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Pick or Capture Open 2-Page Spread',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Drag the center divider to align with the book spine. Each spread automatically slices into Left Page & Right Page inside a clean multi-page PDF.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.72,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton.icon(
                                onPressed: _isBusy ? null : _captureCamera,
                                icon: const Icon(Icons.photo_camera_outlined),
                                label: const Text('Capture Spread'),
                              ),
                              OutlinedButton.icon(
                                onPressed: _isBusy ? null : _pickGallery,
                                icon: const Icon(Icons.photo_library_outlined),
                                label: const Text('Add From Gallery'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (active != null) ...[
                    const SizedBox(height: 12),
                    if (_spreads.length > 1)
                      SizedBox(
                        height: 44,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: _spreads.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 8),
                          itemBuilder: (_, index) {
                            final selected = index == _selectedIndex;
                            return ChoiceChip(
                              label: Text('Spread ${index + 1}'),
                              selected: selected,
                              onSelected: (_) =>
                                  setState(() => _selectedIndex = index),
                            );
                          },
                        ),
                      ),
                    const SizedBox(height: 10),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Adjust Center Split Line (${(active.splitRatio * 100).round()}%)',
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Remove this spread',
                                  onPressed: _isBusy
                                      ? null
                                      : () => setState(() {
                                          _spreads.removeAt(_selectedIndex);
                                          if (_selectedIndex >= _spreads.length &&
                                              _spreads.isNotEmpty) {
                                            _selectedIndex = _spreads.length - 1;
                                          }
                                          _lastResult = null;
                                          _savedRecord = null;
                                        }),
                                  icon: const Icon(Icons.delete_outline_rounded),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            AspectRatio(
                              aspectRatio: 1.45,
                              child: LayoutBuilder(
                                builder: (context, constraints) {
                                  final w = constraints.maxWidth;
                                  final lineX = w * active.splitRatio;
                                  return GestureDetector(
                                    onHorizontalDragUpdate: (details) {
                                      setState(() {
                                        active.splitRatio =
                                            ((details.localPosition.dx) / w)
                                                .clamp(0.15, 0.85);
                                      });
                                    },
                                    onTapDown: (details) {
                                      setState(() {
                                        active.splitRatio =
                                            ((details.localPosition.dx) / w)
                                                .clamp(0.15, 0.85);
                                      });
                                    },
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(12),
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          Container(
                                            color: Colors.black12,
                                            child: Image.file(
                                              active.file,
                                              fit: BoxFit.fill,
                                            ),
                                          ),
                                          Positioned(
                                            left: lineX - 1.5,
                                            top: 0,
                                            bottom: 0,
                                            child: Container(
                                              width: 3,
                                              color: AppColors.tealAccent,
                                            ),
                                          ),
                                          Positioned(
                                            left: (lineX - 18).clamp(
                                              0.0,
                                              w - 36,
                                            ),
                                            top: constraints.maxHeight / 2 - 18,
                                            child: Container(
                                              width: 36,
                                              height: 36,
                                              decoration: BoxDecoration(
                                                color: AppColors.tealAccent,
                                                shape: BoxShape.circle,
                                                border: Border.all(
                                                  color: Colors.white,
                                                  width: 2,
                                                ),
                                                boxShadow: const [
                                                  BoxShadow(
                                                    blurRadius: 6,
                                                    color: Colors.black38,
                                                  ),
                                                ],
                                              ),
                                              child: const Icon(
                                                Icons.compare_arrows_rounded,
                                                color: Colors.white,
                                                size: 18,
                                              ),
                                            ),
                                          ),
                                          Positioned(
                                            left: 8,
                                            top: 8,
                                            child: _PageOrderPill(
                                              label: active.rightToLeft
                                                  ? 'Page 2'
                                                  : 'Page 1',
                                            ),
                                          ),
                                          Positioned(
                                            right: 8,
                                            top: 8,
                                            child: _PageOrderPill(
                                              label: active.rightToLeft
                                                  ? 'Page 1'
                                                  : 'Page 2',
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: Slider(
                                    min: 0.15,
                                    max: 0.85,
                                    value: active.splitRatio,
                                    onChanged: (v) =>
                                        setState(() => active.splitRatio = v),
                                  ),
                                ),
                                TextButton(
                                  onPressed: () =>
                                      setState(() => active.splitRatio = 0.50),
                                  child: const Text('Center 50%'),
                                ),
                              ],
                            ),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              title: const Text('Right-to-Left Book Order'),
                              subtitle: const Text(
                                'Save Right page before Left page (e.g. Urdu / Arabic / Manga)',
                              ),
                              value: active.rightToLeft,
                              onChanged: (v) =>
                                  setState(() => active.rightToLeft = v),
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              controller: _titleController,
                              decoration: const InputDecoration(
                                labelText: 'Output PDF Title',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                            const SizedBox(height: 12),
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton.icon(
                                onPressed: _isBusy ? null : _sliceAndBuildPdf,
                                icon: const Icon(Icons.content_cut_rounded),
                                label: Text(
                                  'Slice ${_spreads.length} Spread(s) → ${_spreads.length * 2} PDF Pages',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  if (_lastResult != null && _savedRecord != null) ...[
                    const SizedBox(height: 12),
                    Card(
                      color: AppColors.scannerEmerald.withValues(alpha: 0.08),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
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
                                    'Split PDF Saved (${_lastResult!.totalPages} Pages • ${AppFormatters.formatBytes(_savedRecord!.sizeBytes)})',
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            SizedBox(
                              height: 108,
                              child: ListView.separated(
                                scrollDirection: Axis.horizontal,
                                itemCount: _lastResult!.pageBytesList.length,
                                separatorBuilder: (_, _) =>
                                    const SizedBox(width: 8),
                                itemBuilder: (_, i) {
                                  final Uint8List bytes =
                                      _lastResult!.pageBytesList[i];
                                  return Column(
                                    children: [
                                      Expanded(
                                        child: ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          child: Image.memory(
                                            bytes,
                                            fit: BoxFit.cover,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        'Page ${i + 1}',
                                        style: theme.textTheme.labelSmall,
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                FilledButton.tonalIcon(
                                  onPressed: () => ref
                                      .read(fileSaveServiceProvider)
                                      .openFile(_savedRecord!),
                                  icon: const Icon(Icons.open_in_new_rounded),
                                  label: const Text('Open PDF'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: _saveToDownloads,
                                  icon: const Icon(Icons.download_rounded),
                                  label: const Text('Downloads'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: () => ref
                                      .read(fileSaveServiceProvider)
                                      .shareFile(_savedRecord!),
                                  icon: const Icon(Icons.share_rounded),
                                  label: const Text('Share'),
                                ),
                              ],
                            ),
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

  Future<void> _captureCamera() async {
    final granted = await PermissionService.ensureCameraPermission(context);
    if (!granted || !mounted) return;
    try {
      final picked = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 95,
      );
      if (picked == null) return;
      setState(() {
        _spreads.add(_QueuedBookSpread(file: File(picked.path)));
        _selectedIndex = _spreads.length - 1;
        _lastResult = null;
        _savedRecord = null;
      });
    } catch (e) {
      if (!mounted) return;
      await PermissionService.handleCameraError(context, e);
    }
  }

  Future<void> _pickGallery() async {
    final granted = await PermissionService.ensurePhotosReadPermission(context);
    if (!granted || !mounted) return;
    final picked = await _picker.pickMultiImage(imageQuality: 95);
    if (picked.isEmpty) return;
    setState(() {
      _spreads.addAll(picked.map((x) => _QueuedBookSpread(file: File(x.path))));
      _selectedIndex = _spreads.length - 1;
      _lastResult = null;
      _savedRecord = null;
    });
  }

  Future<void> _sliceAndBuildPdf() async {
    setState(() {
      _isBusy = true;
      _busyMessage = 'Slicing spread 1 of ${_spreads.length}...';
      _progressCurrent = 0;
      _progressTotal = _spreads.length;
    });

    try {
      final result = await ref
          .read(bookSplitServiceProvider)
          .sliceFilesAndBuildPdf(
            items: _spreads
                .map(
                  (s) => (
                    file: s.file,
                    splitRatio: s.splitRatio,
                    rightToLeft: s.rightToLeft,
                  ),
                )
                .toList(growable: false),
            onProgress: (current, total) {
              if (!mounted) return;
              setState(() {
                _progressCurrent = current;
                _progressTotal = total;
                _busyMessage = 'Slicing spread $current of $total...';
              });
            },
          );

      final title = _titleController.text.trim().isEmpty
          ? _defaultTitle()
          : _titleController.text.trim();
      final record = await ref
          .read(fileSaveServiceProvider)
          .saveBytes(
            bytes: result.pdfBytes,
            title: title,
            extension: 'pdf',
            toolName: 'Book Split Mode',
            subFolder: 'BookSplits',
          );
      ref.invalidate(historyListProvider);

      if (!mounted) return;
      setState(() {
        _lastResult = result;
        _savedRecord = record;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Split failed: $e')));
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _progressCurrent = null;
          _progressTotal = null;
        });
      }
    }
  }

  Future<void> _saveToDownloads() async {
    final rec = _savedRecord;
    if (rec == null) return;
    final file = File(rec.filePath);
    if (!await file.exists()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Saved PDF no longer exists on device.')),
      );
      return;
    }
    final bytes = await file.readAsBytes();
    final res = await ref
        .read(fileSaveServiceProvider)
        .saveToDownloadsOrFiles(
          bytes: bytes,
          fileName: '${AppFormatters.sanitizeFileName(rec.title)}.pdf',
        );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          res.message ?? (res.success ? 'Exported to Downloads.' : 'Canceled'),
        ),
      ),
    );
  }
}

class _PageOrderPill extends StatelessWidget {
  const _PageOrderPill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
