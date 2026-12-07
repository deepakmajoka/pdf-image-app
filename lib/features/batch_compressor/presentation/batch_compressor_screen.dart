import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/database/history_db.dart';
import '../../../core/services/file_save_service.dart';
import '../../../core/services/permission_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/progress_overlay.dart';
import '../../home/providers/history_provider.dart';
import '../../photo_resizer/services/batch_photo_compressor_service.dart';
import '../../photo_resizer/services/photo_resizer_service.dart';
import '../services/batch_zip_service.dart';

/// Phase 9 Batch Photo Compressor & Zipper screen (up to 25 images sequentially).
class BatchCompressorScreen extends ConsumerStatefulWidget {
  const BatchCompressorScreen({super.key});

  @override
  ConsumerState<BatchCompressorScreen> createState() =>
      _BatchCompressorScreenState();
}

class _BatchCompressorScreenState extends ConsumerState<BatchCompressorScreen> {
  final List<File> _selectedFiles = <File>[];
  final TextEditingController _targetController = TextEditingController(
    text: '100',
  );
  late final TextEditingController _batchNameController;

  PhotoOutputFormat _format = PhotoOutputFormat.jpg;
  FileSizeUnit _unit = FileSizeUnit.kb;
  BatchExportMode _exportMode = BatchExportMode.zipArchive;
  bool _alsoSaveToGallery = false;

  bool _isBusy = false;
  int? _progressCurrent;
  int? _progressTotal;
  String _progressMessage = 'Preparing batch...';

  BatchCompressionResult? _result;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _batchNameController = TextEditingController(
      text:
          'Batch_Zip_${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}',
    );
  }

  @override
  void dispose() {
    _targetController.dispose();
    _batchNameController.dispose();
    super.dispose();
  }

  Future<void> _pickImages() async {
    if (_selectedFiles.length >= BatchZipService.maxImages) {
      _showSnack(
        'Maximum ${BatchZipService.maxImages} images selected. Remove some or clear first.',
      );
      return;
    }

    final allowed = await PermissionService.ensurePhotosReadPermission(context);
    if (!allowed || !mounted) return;

    try {
      final picked = await ImagePicker().pickMultiImage(imageQuality: 100);
      if (!mounted || picked.isEmpty) return;

      final merged = BatchZipService.mergeWithCap(
        _selectedFiles,
        picked.map((x) => File(x.path)).toList(),
      );

      setState(() {
        _selectedFiles
          ..clear()
          ..addAll(merged.merged);
        _result = null;
      });

      if (merged.droppedCount > 0) {
        _showSnack(
          'Added ${BatchZipService.maxImages} image cap cleanly (${merged.droppedCount} extra image(s) skipped).',
        );
      }
    } catch (error) {
      if (mounted) _showSnack('Could not pick images: $error', isError: true);
    }
  }

  Future<void> _runBatch() async {
    if (_selectedFiles.isEmpty) return;

    final rawValue = double.tryParse(_targetController.text.trim());
    if (rawValue == null || rawValue <= 0) {
      _showSnack('Enter a valid Max File Size greater than 0.', isError: true);
      return;
    }

    if (_alsoSaveToGallery) {
      final ok = await PermissionService.ensureGalleryWritePermission(context);
      if (!ok || !mounted) return;
    }

    final targetBytes = (rawValue * _unit.multiplierBytes).round();
    final batchTitle = _batchNameController.text.trim().isEmpty
        ? 'Batch_Zip_${DateTime.now().millisecondsSinceEpoch}'
        : _batchNameController.text.trim();

    setState(() {
      _isBusy = true;
      _progressCurrent = 0;
      _progressTotal = _selectedFiles.length;
      _progressMessage = 'Compressing 1 of ${_selectedFiles.length}...';
      _result = null;
    });

    try {
      final res = await ref
          .read(batchZipServiceProvider)
          .processBatch(
            files: _selectedFiles,
            format: _format,
            targetBytes: targetBytes,
            exportMode: _exportMode,
            batchTitle: batchTitle,
            alsoSaveToGallery: _alsoSaveToGallery,
            onProgress: (current, total, _) {
              if (!mounted) return;
              setState(() {
                _progressCurrent = current;
                _progressTotal = total;
                _progressMessage = 'Compressing $current of $total...';
              });
            },
          );

      ref.invalidate(historyListProvider);
      ref.invalidate(totalStorageBytesProvider);

      if (!mounted) return;
      setState(() => _result = res);
      _showSnack(
        'Batch complete: ${res.items.length} images compressed cleanly.',
      );
    } catch (error) {
      if (mounted) _showSnack('Batch failed: $error', isError: true);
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

  Future<void> _exportRecordToDownloads(HistoryRecord record) async {
    final res = await ref
        .read(batchZipServiceProvider)
        .exportRecordToDownloads(record);
    if (!mounted) return;
    _showSnack(
      res.message ?? (res.success ? 'Exported.' : 'Cancelled.'),
      isError: !res.success && res.message != null,
    );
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
            title: const Text('Batch Compressor & Zipper'),
            actions: [
              if (_selectedFiles.isNotEmpty)
                TextButton(
                  onPressed: _isBusy
                      ? null
                      : () => setState(() {
                          _selectedFiles.clear();
                          _result = null;
                        }),
                  child: const Text('Clear'),
                ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
            children: [
              FilledButton.icon(
                onPressed: _isBusy ? null : _pickImages,
                icon: const Icon(Icons.add_photo_alternate_rounded),
                label: Text(
                  _selectedFiles.isEmpty
                      ? 'Select Photos (Up to 25)'
                      : 'Add More Photos (${_selectedFiles.length}/25)',
                ),
              ),
              const SizedBox(height: 14),

              if (_selectedFiles.isEmpty)
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 280),
                  child: Card(
                    child: EmptyStateView(
                      icon: Icons.folder_zip_rounded,
                      badgeIcon: Icons.compress_rounded,
                      accentColor: AppColors.imageBlue,
                      title: 'Batch Compress up to 25 Photos',
                      subtitle:
                          'Set a single Max File Size (like 100 KB or 500 KB), compress photos sequentially without memory spikes, and save to Gallery, Downloads, or a single .zip archive.',
                      actionLabel: 'Pick Photos',
                      actionIcon: Icons.photo_library_rounded,
                      onAction: _pickImages,
                    ),
                  ),
                )
              else ...[
                // Queue Strip Card
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Selected Queue (${_selectedFiles.length} / ${BatchZipService.maxImages})',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Chip(
                              visualDensity: VisualDensity.compact,
                              label: Text('${_selectedFiles.length} photos'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          height: 70,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: _selectedFiles.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 8),
                            itemBuilder: (context, index) {
                              final file = _selectedFiles[index];
                              return Stack(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: Image.file(
                                      file,
                                      width: 68,
                                      height: 68,
                                      fit: BoxFit.cover,
                                    ),
                                  ),
                                  Positioned(
                                    top: 2,
                                    right: 2,
                                    child: GestureDetector(
                                      onTap: _isBusy
                                          ? null
                                          : () => setState(() {
                                              _selectedFiles.removeAt(index);
                                              _result = null;
                                            }),
                                      child: Container(
                                        padding: const EdgeInsets.all(2),
                                        decoration: const BoxDecoration(
                                          color: Colors.black87,
                                          shape: BoxShape.circle,
                                        ),
                                        child: const Icon(
                                          Icons.close_rounded,
                                          size: 13,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                // Target KB/MB & Output Settings Card
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Max File Size Per Photo',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              flex: 2,
                              child: TextField(
                                controller: _targetController,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                inputFormatters: [
                                  FilteringTextInputFormatter.allow(
                                    RegExp(r'[0-9.]'),
                                  ),
                                ],
                                decoration: const InputDecoration(
                                  labelText: 'Max Target',
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: SegmentedButton<FileSizeUnit>(
                                segments: const [
                                  ButtonSegment(
                                    value: FileSizeUnit.kb,
                                    label: Text('KB'),
                                  ),
                                  ButtonSegment(
                                    value: FileSizeUnit.mb,
                                    label: Text('MB'),
                                  ),
                                ],
                                selected: {_unit},
                                onSelectionChanged: (sel) =>
                                    setState(() => _unit = sel.first),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final preset in const [
                              ('50 KB', '50', FileSizeUnit.kb),
                              ('100 KB', '100', FileSizeUnit.kb),
                              ('200 KB', '200', FileSizeUnit.kb),
                              ('500 KB', '500', FileSizeUnit.kb),
                              ('1 MB', '1', FileSizeUnit.mb),
                            ])
                              ActionChip(
                                label: Text(preset.$1),
                                onPressed: () => setState(() {
                                  _targetController.text = preset.$2;
                                  _unit = preset.$3;
                                }),
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Output Format & Destination',
                          style: theme.textTheme.labelLarge,
                        ),
                        const SizedBox(height: 8),
                        SegmentedButton<PhotoOutputFormat>(
                          segments: [
                            ButtonSegment(
                              value: PhotoOutputFormat.jpg,
                              label: Text(PhotoOutputFormat.jpg.label),
                            ),
                            ButtonSegment(
                              value: PhotoOutputFormat.png,
                              label: Text(PhotoOutputFormat.png.label),
                            ),
                          ],
                          selected: {_format},
                          onSelectionChanged: (sel) =>
                              setState(() => _format = sel.first),
                        ),
                        const SizedBox(height: 10),
                        SegmentedButton<BatchExportMode>(
                          segments: const [
                            ButtonSegment(
                              value: BatchExportMode.zipArchive,
                              icon: Icon(Icons.folder_zip_rounded, size: 18),
                              label: Text('Single .ZIP'),
                            ),
                            ButtonSegment(
                              value: BatchExportMode.individualFiles,
                              icon: Icon(Icons.photo_library_rounded, size: 18),
                              label: Text('Individual Files'),
                            ),
                          ],
                          selected: {_exportMode},
                          onSelectionChanged: (sel) =>
                              setState(() => _exportMode = sel.first),
                        ),
                        const SizedBox(height: 6),
                        SwitchListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Also Save Photos to Gallery'),
                          value: _alsoSaveToGallery,
                          onChanged: (v) =>
                              setState(() => _alsoSaveToGallery = v),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _batchNameController,
                          decoration: InputDecoration(
                            labelText: _exportMode == BatchExportMode.zipArchive
                                ? 'ZIP Archive Name'
                                : 'Batch Folder Name',
                            isDense: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),

                FilledButton.icon(
                  onPressed: _isBusy ? null : _runBatch,
                  icon: Icon(
                    _exportMode == BatchExportMode.zipArchive
                        ? Icons.archive_rounded
                        : Icons.compress_rounded,
                  ),
                  label: Text(
                    _exportMode == BatchExportMode.zipArchive
                        ? 'Compress ${_selectedFiles.length} Photos & Create .ZIP'
                        : 'Compress & Save ${_selectedFiles.length} Photos',
                  ),
                ),

                if (_result != null) ...[
                  const SizedBox(height: 16),
                  _buildResultCard(theme, scheme, _result!),
                ],
              ],
            ],
          ),
        ),
        if (_isBusy)
          ProgressOverlay(
            message: _progressMessage,
            current: _progressCurrent,
            total: _progressTotal,
          ),
      ],
    );
  }

  Widget _buildResultCard(
    ThemeData theme,
    ColorScheme scheme,
    BatchCompressionResult res,
  ) {
    final savedPct = res.totalBeforeBytes > 0
        ? ((1 - res.totalAfterBytes / res.totalBeforeBytes) * 100)
        : 0.0;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Batch Complete',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text('${savedPct.toStringAsFixed(1)}% saved'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Before: ${AppFormatters.formatBytes(res.totalBeforeBytes)}  →  After: ${AppFormatters.formatBytes(res.totalAfterBytes)}',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: AppColors.success,
              ),
            ),
            const Divider(height: 20),
            for (var i = 0; i < res.items.length; i++) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Icon(
                      res.items[i].reachedTarget
                          ? Icons.check_circle_rounded
                          : Icons.info_outline_rounded,
                      size: 16,
                      color: res.items[i].reachedTarget
                          ? AppColors.success
                          : AppColors.warning,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        res.items[i].fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    Text(
                      '${AppFormatters.formatBytes(res.items[i].beforeBytes)} → ${AppFormatters.formatBytes(res.items[i].afterBytes)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (res.zipBytes == null && i < res.savedRecords.length)
                      IconButton(
                        tooltip: 'Save to Downloads',
                        visualDensity: VisualDensity.compact,
                        onPressed: () =>
                            _exportRecordToDownloads(res.savedRecords[i]),
                        icon: const Icon(Icons.download_rounded, size: 18),
                      ),
                  ],
                ),
              ),
            ],
            if (res.zipBytes != null && res.savedRecords.isNotEmpty) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () =>
                          _exportRecordToDownloads(res.savedRecords.first),
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: const Text('Save ZIP to Downloads'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: () => ref
                          .read(fileSaveServiceProvider)
                          .shareFile(res.savedRecords.first),
                      icon: const Icon(Icons.share_outlined, size: 18),
                      label: const Text('Share ZIP'),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
