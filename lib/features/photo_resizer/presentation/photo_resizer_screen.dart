import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/database/history_db.dart';
import '../../../core/services/file_save_service.dart';
import '../../../core/services/permission_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../home/providers/history_provider.dart';
import '../services/photo_resizer_service.dart';

class _SizePreset {
  const _SizePreset(this.label, this.value, this.unit);

  final String label;
  final String value;
  final FileSizeUnit unit;
}

const List<_SizePreset> _quickSizePresets = <_SizePreset>[
  _SizePreset('20 KB', '20', FileSizeUnit.kb),
  _SizePreset('50 KB', '50', FileSizeUnit.kb),
  _SizePreset('100 KB', '100', FileSizeUnit.kb),
  _SizePreset('200 KB', '200', FileSizeUnit.kb),
  _SizePreset('1 MB', '1', FileSizeUnit.mb),
  _SizePreset('2 MB', '2', FileSizeUnit.mb),
];

/// Exact KB/MB Target Photo Cropper & Resizer screen (100% offline).
class PhotoResizerScreen extends ConsumerStatefulWidget {
  const PhotoResizerScreen({super.key});

  @override
  ConsumerState<PhotoResizerScreen> createState() => _PhotoResizerScreenState();
}

class _PhotoResizerScreenState extends ConsumerState<PhotoResizerScreen> {
  File? _sourceFile;
  ImageMetadata? _sourceMeta;
  PhotoCropPreset _selectedPreset = PhotoCropPreset.free;
  PhotoOutputFormat _outputFormat = PhotoOutputFormat.jpg;

  bool _lockAspectRatio = true;
  bool _enableTargetSize = true;
  FileSizeUnit _sizeUnit = FileSizeUnit.kb;

  final TextEditingController _widthController = TextEditingController();
  final TextEditingController _heightController = TextEditingController();
  final TextEditingController _targetSizeController = TextEditingController(
    text: '100',
  );
  late final TextEditingController _nameController;

  bool _updatingDimensionText = false;
  bool _isBusy = false;
  String? _busyMessage;

  PhotoResizeResult? _result;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: _defaultFileName());
  }

  @override
  void dispose() {
    _widthController.dispose();
    _heightController.dispose();
    _targetSizeController.dispose();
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
    return 'Photo_$y$m${d}_$hh$mm';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      bottomNavigationBar: const AdBannerFooter(),
      appBar: AppBar(
        title: const Text('KB / MB Photo Resizer'),
        actions: [
          if (_sourceFile != null)
            TextButton.icon(
              onPressed: _isBusy ? null : _resetAll,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Reset'),
            ),
        ],
      ),
      body: SafeArea(
        child: Stack(
          children: [
            if (_sourceFile == null)
              _buildPickerState(theme, colorScheme)
            else
              _buildEditorState(theme, colorScheme),
            if (_isBusy)
              Container(
                color: Colors.black.withValues(alpha: 0.4),
                child: Center(
                  child: Card(
                    margin: const EdgeInsets.symmetric(horizontal: 32),
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CircularProgressIndicator(),
                          const SizedBox(height: 16),
                          Text(
                            _busyMessage ?? 'Processing offline...',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.titleSmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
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
                      Icons.photo_size_select_large_rounded,
                      size: 38,
                      color: AppColors.imageBlue,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Exact KB / MB Photo Resizer',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Crop with passport/ID/signature presets, adjust dimensions, and compress to an exact KB or MB target offline.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.72),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _isBusy
                              ? null
                              : () => _pickImage(ImageSource.gallery),
                          icon: const Icon(Icons.photo_library_outlined),
                          label: const Text('Gallery'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _isBusy
                              ? null
                              : () => _pickImage(ImageSource.camera),
                          icon: const Icon(Icons.camera_alt_outlined),
                          label: const Text('Camera'),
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

  Widget _buildEditorState(ThemeData theme, ColorScheme colorScheme) {
    final meta = _sourceMeta;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Source Preview & Crop Presets
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.file(
                          _sourceFile!,
                          width: 72,
                          height: 72,
                          fit: BoxFit.cover,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Original Image',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            if (meta != null) ...[
                              Text(
                                '${meta.width} × ${meta.height} px',
                                style: theme.textTheme.bodyMedium,
                              ),
                              Text(
                                AppFormatters.formatBytes(meta.sizeBytes),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.primary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      PopupMenuButton<ImageSource>(
                        tooltip: 'Change image',
                        onSelected: _pickImage,
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: ImageSource.gallery,
                            child: Text('Pick from Gallery'),
                          ),
                          PopupMenuItem(
                            value: ImageSource.camera,
                            child: Text('Take Photo'),
                          ),
                        ],
                        child: Chip(
                          avatar: const Icon(Icons.swap_horiz_rounded, size: 16),
                          label: const Text('Change'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Crop Presets',
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final preset in PhotoCropPreset.values)
                        ChoiceChip(
                          label: Text(preset.label),
                          selected: _selectedPreset == preset,
                          onSelected: (_) =>
                              setState(() => _selectedPreset = preset),
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonalIcon(
                      onPressed: _isBusy ? null : _cropCurrentImage,
                      icon: const Icon(Icons.crop_rounded, size: 18),
                      label: Text('Crop (${_selectedPreset.label})'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Output Format & Optional Dimensions
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Output Format',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<PhotoOutputFormat>(
                      segments: [
                        for (final fmt in PhotoOutputFormat.values)
                          ButtonSegment<PhotoOutputFormat>(
                            value: fmt,
                            label: Text(fmt.label),
                            icon: Icon(
                              fmt == PhotoOutputFormat.jpg
                                  ? Icons.photo_outlined
                                  : Icons.high_quality_outlined,
                            ),
                          ),
                      ],
                      selected: <PhotoOutputFormat>{_outputFormat},
                      onSelectionChanged: (sel) {
                        setState(() {
                          _outputFormat = sel.first;
                          _result = null;
                        });
                      },
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Dimensions (px, optional)',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Row(
                        children: [
                          IconButton(
                            tooltip: _lockAspectRatio
                                ? 'Aspect ratio locked'
                                : 'Aspect ratio unlocked',
                            onPressed: () => setState(
                              () => _lockAspectRatio = !_lockAspectRatio,
                            ),
                            icon: Icon(
                              _lockAspectRatio
                                  ? Icons.lock_rounded
                                  : Icons.lock_open_rounded,
                              size: 20,
                              color: _lockAspectRatio
                                  ? colorScheme.primary
                                  : colorScheme.onSurface.withValues(
                                      alpha: 0.55,
                                    ),
                            ),
                          ),
                          if (meta != null)
                            TextButton(
                              onPressed: _resetDimensionsToOriginal,
                              child: const Text('Original'),
                            ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _widthController,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          onChanged: _onWidthChanged,
                          decoration: const InputDecoration(
                            labelText: 'Width (px)',
                          ),
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 10),
                        child: Text('×', style: TextStyle(fontSize: 18)),
                      ),
                      Expanded(
                        child: TextField(
                          controller: _heightController,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          onChanged: _onHeightChanged,
                          decoration: const InputDecoration(
                            labelText: 'Height (px)',
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Target Max File Size
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      'Target Max File Size',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text(
                      _enableTargetSize
                          ? 'Compress offline until output ≤ target size'
                          : 'Resize dimensions only (high quality)',
                      style: theme.textTheme.bodySmall,
                    ),
                    value: _enableTargetSize,
                    onChanged: (val) => setState(() {
                      _enableTargetSize = val;
                      _result = null;
                    }),
                  ),
                  if (_enableTargetSize) ...[
                    const SizedBox(height: 10),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: _targetSizeController,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(
                                RegExp(r'[0-9.]'),
                              ),
                            ],
                            onChanged: (_) => setState(() => _result = null),
                            decoration: const InputDecoration(
                              labelText: 'Max Size',
                              hintText: 'e.g. 50',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: SegmentedButton<FileSizeUnit>(
                            segments: [
                              for (final unit in FileSizeUnit.values)
                                ButtonSegment<FileSizeUnit>(
                                  value: unit,
                                  label: Text(unit.label),
                                ),
                            ],
                            selected: <FileSizeUnit>{_sizeUnit},
                            onSelectionChanged: (sel) {
                              setState(() {
                                _sizeUnit = sel.first;
                                _result = null;
                              });
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final preset in _quickSizePresets)
                          ActionChip(
                            label: Text(preset.label),
                            onPressed: () {
                              setState(() {
                                _targetSizeController.text = preset.value;
                                _sizeUnit = preset.unit;
                                _result = null;
                              });
                            },
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          FilledButton.icon(
            onPressed: _isBusy ? null : _runCompression,
            icon: const Icon(Icons.compress_rounded),
            label: const Text('Resize & Compress Offline'),
          ),

          if (_result != null) ...[
            const SizedBox(height: 20),
            _buildResultCard(theme, colorScheme, _result!),
          ],
        ],
      ),
    );
  }

  Widget _buildResultCard(
    ThemeData theme,
    ColorScheme colorScheme,
    PhotoResizeResult res,
  ) {
    final savedPercent = res.originalBytes > 0
        ? ((1 - (res.outputSizeBytes / res.originalBytes)) * 100)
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
                  'Before vs After',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color:
                        (res.reachedTarget
                                ? AppColors.success
                                : AppColors.warning)
                            .withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    res.targetBytes == null
                        ? '${res.format.label} Ready'
                        : (res.reachedTarget
                              ? 'Target Met'
                              : 'Minimum Possible'),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: res.reachedTarget
                          ? AppColors.success
                          : AppColors.warning,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _ComparisonBox(
                    label: 'BEFORE',
                    sizeText: AppFormatters.formatBytes(res.originalBytes),
                    dimText: '${res.originalWidth} × ${res.originalHeight} px',
                    highlightColor: colorScheme.onSurface.withValues(
                      alpha: 0.7,
                    ),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8),
                  child: Icon(Icons.arrow_forward_rounded, size: 20),
                ),
                Expanded(
                  child: _ComparisonBox(
                    label: 'AFTER (${res.format.label})',
                    sizeText: AppFormatters.formatBytes(res.outputSizeBytes),
                    dimText: '${res.outputWidth} × ${res.outputHeight} px',
                    highlightColor: AppColors.success,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              '${savedPercent >= 0 ? 'Reduced by ${savedPercent.toStringAsFixed(1)}%' : 'Size changed by ${(-savedPercent).toStringAsFixed(1)}%'}'
              '${res.format == PhotoOutputFormat.jpg ? ' • Quality ${res.appliedQuality}' : ''}'
              ' • ${res.iterations} pass${res.iterations == 1 ? '' : 'es'}',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.7),
              ),
            ),
            const SizedBox(height: 14),
            GestureDetector(
              onTap: () => _openPreviewBytes(res.outputBytes),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  height: 200,
                  color: colorScheme.surfaceContainerLow,
                  child: Image.memory(res.outputBytes, fit: BoxFit.contain),
                ),
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _nameController,
              decoration: InputDecoration(
                labelText: 'Output File Name',
                suffixText: '.${res.format.extension}',
              ),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: _isBusy ? null : _saveToHistory,
              icon: const Icon(Icons.save_alt_rounded),
              label: const Text('Save to App History'),
            ),
            const SizedBox(height: 10),
            FilledButton.tonalIcon(
              onPressed: _isBusy ? null : _saveToPhotosGallery,
              icon: const Icon(Icons.photo_library_outlined, size: 18),
              label: const Text('Save Directly to Photos Gallery'),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _isBusy ? null : _exportToDeviceFolder,
                    icon: const Icon(Icons.download_rounded, size: 18),
                    label: const Text('Downloads / Files'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _isBusy ? null : _shareResult,
                    icon: const Icon(Icons.share_outlined, size: 18),
                    label: const Text('Share'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickImage(ImageSource source) async {
    final bool allowed;
    if (source == ImageSource.camera) {
      allowed = await PermissionService.ensureCameraPermission(context);
    } else {
      allowed = await PermissionService.ensurePhotosReadPermission(context);
    }
    if (!allowed || !mounted) return;

    setState(() {
      _isBusy = true;
      _busyMessage = 'Loading image...';
    });

    try {
      final service = ref.read(photoResizerServiceProvider);
      final picked = await service.pickImage(source);
      if (!mounted || picked == null) return;
      await _setSourceFile(picked);
    } on PlatformException catch (e) {
      if (!mounted) return;
      _showMessage(e.message ?? 'Could not access image source.');
    } catch (e) {
      if (!mounted) return;
      _showMessage('Image selection failed: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
        });
      }
    }
  }

  Future<void> _cropCurrentImage() async {
    if (_sourceFile == null) return;
    final primaryColor = Theme.of(context).colorScheme.primary;
    final service = ref.read(photoResizerServiceProvider);

    try {
      final cropped = await service.cropImage(
        _sourceFile!,
        preset: _selectedPreset,
        primaryColor: primaryColor,
      );
      if (!mounted || cropped == null) return;
      await _setSourceFile(cropped);
    } catch (e) {
      if (!mounted) return;
      _showMessage('Crop failed: $e');
    }
  }

  Future<void> _setSourceFile(File file) async {
    final service = ref.read(photoResizerServiceProvider);
    final meta = await service.inspectImage(file);
    if (!mounted) return;
    setState(() {
      _sourceFile = file;
      _sourceMeta = meta;
      _result = null;
    });
    _resetDimensionsToOriginal();
  }

  void _resetDimensionsToOriginal() {
    final meta = _sourceMeta;
    if (meta == null) return;
    _updatingDimensionText = true;
    _widthController.text = meta.width > 0 ? '${meta.width}' : '';
    _heightController.text = meta.height > 0 ? '${meta.height}' : '';
    _updatingDimensionText = false;
  }

  void _onWidthChanged(String value) {
    setState(() => _result = null);
    if (_updatingDimensionText || !_lockAspectRatio) return;
    final meta = _sourceMeta;
    if (meta == null || meta.width <= 0 || meta.height <= 0) return;

    final w = int.tryParse(value);
    if (w == null || w <= 0) return;

    _updatingDimensionText = true;
    final computedHeight = (w * meta.height / meta.width).round().clamp(
      1,
      20000,
    );
    _heightController.text = '$computedHeight';
    _updatingDimensionText = false;
  }

  void _onHeightChanged(String value) {
    setState(() => _result = null);
    if (_updatingDimensionText || !_lockAspectRatio) return;
    final meta = _sourceMeta;
    if (meta == null || meta.width <= 0 || meta.height <= 0) return;

    final h = int.tryParse(value);
    if (h == null || h <= 0) return;

    _updatingDimensionText = true;
    final computedWidth = (h * meta.width / meta.height).round().clamp(
      1,
      20000,
    );
    _widthController.text = '$computedWidth';
    _updatingDimensionText = false;
  }

  Future<void> _runCompression() async {
    if (_sourceFile == null) return;

    int? targetBytes;
    if (_enableTargetSize) {
      final rawNumber = double.tryParse(_targetSizeController.text.trim());
      if (rawNumber == null || rawNumber <= 0) {
        _showMessage('Please enter a valid target file size greater than 0.');
        return;
      }
      targetBytes = (rawNumber * _sizeUnit.multiplierBytes).round();
    }

    final targetWidth = int.tryParse(_widthController.text.trim());
    final targetHeight = int.tryParse(_heightController.text.trim());

    setState(() {
      _isBusy = true;
      _busyMessage = 'Optimizing image offline...';
    });

    try {
      final sourceBytes = await _sourceFile!.readAsBytes();
      final service = ref.read(photoResizerServiceProvider);
      final result = await service.compressToTarget(
        sourceBytes: sourceBytes,
        format: _outputFormat,
        targetWidth: targetWidth,
        targetHeight: targetHeight,
        targetBytes: targetBytes,
      );

      if (!mounted) return;
      setState(() => _result = result);
    } catch (e) {
      if (!mounted) return;
      _showMessage('Compression failed: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
        });
      }
    }
  }

  Future<void> _saveToHistory() async {
    final res = _result;
    if (res == null) return;
    final rawTitle = _nameController.text.trim();
    final title = rawTitle.isEmpty ? _defaultFileName() : rawTitle;

    setState(() {
      _isBusy = true;
      _busyMessage = 'Saving to local history...';
    });

    try {
      final fileService = ref.read(fileSaveServiceProvider);
      final HistoryRecord record = await fileService.saveBytes(
        bytes: res.outputBytes,
        title: title,
        extension: res.format.extension,
        toolName: 'KB/MB Photo Resizer',
        subFolder: 'ResizedPhotos',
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
          title: const Text('Image Saved'),
          content: Text(
            '${record.title}.${record.fileType} (${AppFormatters.formatBytes(record.sizeBytes)}) saved locally.',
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
      _showMessage('Save failed: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
        });
      }
    }
  }

  Future<void> _saveToPhotosGallery() async {
    final res = _result;
    if (res == null) return;
    final allowed = await PermissionService.ensureGalleryWritePermission(
      context,
    );
    if (!allowed || !mounted) return;

    final title = _nameController.text.trim().isEmpty
        ? _defaultFileName()
        : _nameController.text.trim();

    setState(() {
      _isBusy = true;
      _busyMessage = 'Saving to Photos Gallery...';
    });

    try {
      final fileService = ref.read(fileSaveServiceProvider);
      final action = await fileService.saveImageToGallery(
        bytes: res.outputBytes,
        name: title,
      );
      if (action.success) {
        await fileService.saveBytes(
          bytes: res.outputBytes,
          title: title,
          extension: res.format.extension,
          toolName: 'KB/MB Photo Resizer',
          subFolder: 'ResizedPhotos',
        );
        await ref.read(historyListProvider.notifier).refresh();
      }
      if (!mounted) return;
      _showMessage(action.message ?? 'Saved to Photos Gallery.');
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
        });
      }
    }
  }

  Future<void> _exportToDeviceFolder() async {
    final res = _result;
    if (res == null) return;
    final title = AppFormatters.sanitizeFileName(
      _nameController.text.trim().isEmpty
          ? _defaultFileName()
          : _nameController.text.trim(),
    );

    final action = await ref
        .read(fileSaveServiceProvider)
        .saveToDownloadsOrFiles(
          bytes: res.outputBytes,
          fileName: '$title.${res.format.extension}',
        );
    if (!mounted) return;
    if (action.message != null) {
      _showMessage(action.message!);
    }
  }

  Future<void> _shareResult() async {
    final res = _result;
    if (res == null) return;
    final title = AppFormatters.sanitizeFileName(
      _nameController.text.trim().isEmpty
          ? _defaultFileName()
          : _nameController.text.trim(),
    );
    await SharePlus.instance.share(
      ShareParams(
        files: [
          XFile.fromData(
            res.outputBytes,
            name: '$title.${res.format.extension}',
            mimeType: res.format == PhotoOutputFormat.jpg
                ? 'image/jpeg'
                : 'image/png',
          ),
        ],
        text: title,
      ),
    );
  }

  void _openPreviewBytes(Uint8List bytes) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Output Preview')),
          backgroundColor: Colors.black,
          body: Center(
            child: InteractiveViewer(
              minScale: 0.5,
              maxScale: 4.0,
              child: Image.memory(bytes, fit: BoxFit.contain),
            ),
          ),
        ),
      ),
    );
  }

  void _resetAll() {
    setState(() {
      _sourceFile = null;
      _sourceMeta = null;
      _result = null;
      _widthController.clear();
      _heightController.clear();
    });
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}

class _ComparisonBox extends StatelessWidget {
  const _ComparisonBox({
    required this.label,
    required this.sizeText,
    required this.dimText,
    required this.highlightColor,
  });

  final String label;
  final String sizeText;
  final String dimText;
  final Color highlightColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: colorScheme.onSurface.withValues(alpha: 0.6),
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            sizeText,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
              color: highlightColor,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            dimText,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurface.withValues(alpha: 0.65),
            ),
          ),
        ],
      ),
    );
  }
}
