import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;

import '../../../core/services/file_save_service.dart';
import '../../../core/services/permission_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../../core/widgets/progress_overlay.dart';
import '../../home/providers/history_provider.dart';
import '../services/batch_photo_compressor_service.dart';
import '../services/photo_resizer_service.dart';

/// Batch Photo Compressor: compresses multiple photos below a single KB/MB target into a folder or ZIP.
class BatchPhotoCompressorScreen extends ConsumerStatefulWidget {
  const BatchPhotoCompressorScreen({super.key});

  @override
  ConsumerState<BatchPhotoCompressorScreen> createState() =>
      _BatchPhotoCompressorScreenState();
}

class _BatchPhotoCompressorScreenState
    extends ConsumerState<BatchPhotoCompressorScreen> {
  final List<File> _selectedFiles = <File>[];
  PhotoOutputFormat _format = PhotoOutputFormat.jpg;
  FileSizeUnit _unit = FileSizeUnit.kb;
  BatchExportMode _exportMode = BatchExportMode.zipArchive;
  bool _alsoSaveToGallery = false;

  final TextEditingController _targetController = TextEditingController(
    text: '100',
  );
  late final TextEditingController _batchNameController;

  bool _isBusy = false;
  int? _progressCurrent;
  int? _progressTotal;
  String? _progressMessage;

  BatchCompressionResult? _result;

  @override
  void initState() {
    super.initState();
    _batchNameController = TextEditingController(text: _defaultBatchName());
  }

  @override
  void dispose() {
    _targetController.dispose();
    _batchNameController.dispose();
    super.dispose();
  }

  String _defaultBatchName() {
    final now = DateTime.now();
    return 'Batch_Photos_${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      bottomNavigationBar: const AdBannerFooter(),
      appBar: AppBar(
        title: const Text('Batch Photo Compressor'),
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
      body: SafeArea(
        child: Stack(
          children: [
            if (_selectedFiles.isEmpty)
              _buildEmptyState(theme, colorScheme)
            else
              _buildWorkspace(theme, colorScheme),
            if (_isBusy)
              ProgressOverlay(
                message: _progressMessage ?? 'Compressing batch offline...',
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
                      color: AppColors.imageBlue.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Icon(
                      Icons.photo_library_rounded,
                      size: 38,
                      color: AppColors.imageBlue,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Batch Photo Compressor',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Pick multiple photos at once and compress every image below a single target KB or MB limit into a ZIP archive or folder.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.72),
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _isBusy ? null : _pickMultiplePhotos,
                      icon: const Icon(Icons.add_photo_alternate_outlined),
                      label: const Text('Select Multiple Photos'),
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
    return SingleChildScrollView(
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
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '${_selectedFiles.length} ${_selectedFiles.length == 1 ? 'Photo' : 'Photos'} Selected',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _isBusy ? null : _pickMultiplePhotos,
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text('Add More'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 82,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _selectedFiles.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (context, index) {
                        final f = _selectedFiles[index];
                        return Stack(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: Image.file(
                                f,
                                width: 78,
                                height: 78,
                                fit: BoxFit.cover,
                              ),
                            ),
                            Positioned(
                              right: 2,
                              top: 2,
                              child: InkWell(
                                onTap: () => setState(() {
                                  _selectedFiles.removeAt(index);
                                  _result = null;
                                }),
                                child: Container(
                                  decoration: const BoxDecoration(
                                    color: Colors.black54,
                                    shape: BoxShape.circle,
                                  ),
                                  padding: const EdgeInsets.all(3),
                                  child: const Icon(
                                    Icons.close_rounded,
                                    size: 14,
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
          const SizedBox(height: 14),

          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Target Max Size Per Photo',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _targetController,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          inputFormatters: [
                            FilteringTextInputFormatter.allow(
                              RegExp(r'[0-9.]'),
                            ),
                          ],
                          decoration: const InputDecoration(
                            labelText: 'Max Size',
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      SegmentedButton<FileSizeUnit>(
                        segments: [
                          for (final u in FileSizeUnit.values)
                            ButtonSegment(value: u, label: Text(u.label)),
                        ],
                        selected: <FileSizeUnit>{_unit},
                        onSelectionChanged: (sel) =>
                            setState(() => _unit = sel.first),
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
                  const SizedBox(height: 14),
                  Text(
                    'Output Format',
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<PhotoOutputFormat>(
                      segments: [
                        for (final fmt in PhotoOutputFormat.values)
                          ButtonSegment(value: fmt, label: Text(fmt.label)),
                      ],
                      selected: <PhotoOutputFormat>{_format},
                      onSelectionChanged: (sel) =>
                          setState(() => _format = sel.first),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Export Output As',
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<BatchExportMode>(
                      segments: [
                        for (final mode in BatchExportMode.values)
                          ButtonSegment(value: mode, label: Text(mode.label)),
                      ],
                      selected: <BatchExportMode>{_exportMode},
                      onSelectionChanged: (sel) =>
                          setState(() => _exportMode = sel.first),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Also Save Photos to Gallery'),
                    value: _alsoSaveToGallery,
                    onChanged: (v) => setState(() => _alsoSaveToGallery = v),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _batchNameController,
                    decoration: InputDecoration(
                      labelText: _exportMode == BatchExportMode.zipArchive
                          ? 'ZIP Archive Name'
                          : 'Batch Folder Name',
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          FilledButton.icon(
            onPressed: _isBusy ? null : _runBatchCompression,
            icon: const Icon(Icons.compress_rounded),
            label: Text(
              'Compress ${_selectedFiles.length} ${_selectedFiles.length == 1 ? 'Photo' : 'Photos'} Offline',
            ),
          ),

          if (_result != null) ...[
            const SizedBox(height: 18),
            _buildResultCard(theme, colorScheme, _result!),
          ],
        ],
      ),
    );
  }

  Widget _buildResultCard(
    ThemeData theme,
    ColorScheme colorScheme,
    BatchCompressionResult res,
  ) {
    final savedPct = res.totalBeforeBytes > 0
        ? ((1 - res.totalAfterBytes / res.totalBeforeBytes) * 100)
        : 0.0;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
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
                  label: Text('${savedPct.toStringAsFixed(1)}% saved'),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Before: ${AppFormatters.formatBytes(res.totalBeforeBytes)}  →  After: ${AppFormatters.formatBytes(res.totalAfterBytes)}',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: AppColors.success,
              ),
            ),
            const SizedBox(height: 12),
            for (final item in res.items)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Icon(
                      item.reachedTarget
                          ? Icons.check_circle_rounded
                          : Icons.info_outline_rounded,
                      size: 16,
                      color: item.reachedTarget
                          ? AppColors.success
                          : AppColors.warning,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        item.fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    Text(
                      '${AppFormatters.formatBytes(item.beforeBytes)} → ${AppFormatters.formatBytes(item.afterBytes)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            if (res.zipBytes != null && res.savedRecords.isNotEmpty) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => ref
                          .read(fileSaveServiceProvider)
                          .saveToDownloadsOrFiles(
                            bytes: res.zipBytes!,
                            fileName:
                                '${AppFormatters.sanitizeFileName(res.savedRecords.first.title)}.zip',
                          ),
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: const Text('Save ZIP'),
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

  Future<void> _pickMultiplePhotos() async {
    final allowed = await PermissionService.ensurePhotosReadPermission(context);
    if (!allowed || !mounted) return;

    try {
      final picked = await ImagePicker().pickMultiImage(imageQuality: 100);
      if (!mounted || picked.isEmpty) return;
      setState(() {
        _selectedFiles.addAll(picked.map((x) => File(x.path)));
        _result = null;
      });
    } catch (e) {
      if (!mounted) return;
      _showSnack('Failed to pick photos: $e');
    }
  }

  Future<void> _runBatchCompression() async {
    if (_selectedFiles.isEmpty) return;

    final rawNum = double.tryParse(_targetController.text.trim());
    if (rawNum == null || rawNum <= 0) {
      _showSnack('Enter a valid target size greater than 0.');
      return;
    }

    if (_alsoSaveToGallery) {
      final allowed = await PermissionService.ensureGalleryWritePermission(
        context,
      );
      if (!allowed || !mounted) return;
    }

    final targetBytes = (rawNum * _unit.multiplierBytes).round();
    final batchTitle = _batchNameController.text.trim().isEmpty
        ? _defaultBatchName()
        : _batchNameController.text.trim();

    setState(() {
      _isBusy = true;
      _progressCurrent = 0;
      _progressTotal = _selectedFiles.length;
      _progressMessage = 'Preparing ${_selectedFiles.length} photos...';
    });

    try {
      final service = ref.read(batchPhotoCompressorServiceProvider);
      final result = await service.compressFilesAndSave(
        files: _selectedFiles,
        format: _format,
        targetBytes: targetBytes,
        exportMode: _exportMode,
        batchTitle: batchTitle,
        alsoSaveToGallery: _alsoSaveToGallery,
        onProgress: (current, total, name) {
          if (!mounted) return;
          setState(() {
            _progressCurrent = current;
            _progressTotal = total;
            _progressMessage =
                'Compressing $current of $total (${p.basename(name)})...';
          });
        },
      );

      await ref.read(historyListProvider.notifier).refresh();
      if (!mounted) return;
      setState(() => _result = result);
      _showSnack(
        'Compressed ${result.items.length} photos and logged to history.',
      );
    } catch (e) {
      if (!mounted) return;
      _showSnack('Batch compression failed: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _progressCurrent = null;
          _progressTotal = null;
          _progressMessage = null;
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
