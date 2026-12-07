import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/database/history_db.dart';
import '../../../core/router/app_routes.dart';
import '../../../core/services/file_save_service.dart';
import '../../../core/services/permission_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/progress_overlay.dart';
import '../../home/providers/history_provider.dart';
import '../../photo_resizer/services/photo_resizer_service.dart';
import '../services/bg_remover_service.dart';

/// 100% Offline Photo Background Remover screen powered by ONNX Runtime.
class BgRemoverScreen extends ConsumerStatefulWidget {
  const BgRemoverScreen({super.key});

  @override
  ConsumerState<BgRemoverScreen> createState() => _BgRemoverScreenState();
}

class _BgRemoverScreenState extends ConsumerState<BgRemoverScreen> {
  final TextEditingController _nameController = TextEditingController();

  File? _sourceFile;
  Uint8List? _cutoutPngBytes;
  Uint8List? _renderedOutputBytes;
  int _imageWidth = 0;
  int _imageHeight = 0;

  BgFillPreset _selectedPreset = BgFillPreset.transparent;
  Color _customColor = const Color(0xFF0EA5E9);
  bool _isCustomColor = false;
  BgExportFormat _exportFormat = BgExportFormat.png;
  double _threshold = 0.5;
  bool _smoothMask = true;
  bool _enhanceEdges = true;
  bool _saveToGalleryAlso = false;

  bool _isProcessing = false;
  String _progressMessage = 'Initializing offline ONNX model...';
  HistoryRecord? _savedRecord;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Color? get _activeBackgroundColor =>
      _isCustomColor ? _customColor : _selectedPreset.color;

  Future<void> _pickImage(ImageSource source) async {
    final allowed = await (source == ImageSource.camera
        ? PermissionService.ensureCameraPermission(context)
        : PermissionService.ensurePhotosReadPermission(context));
    if (!allowed || !mounted) return;

    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(source: source, imageQuality: 96);
      if (picked == null || !mounted) return;

      final file = File(picked.path);
      _sourceFile = file;
      _nameController.text =
          'bg_removed_${p.basenameWithoutExtension(file.path)}';
      await _runRemoval(file);
    } catch (error) {
      _showSnack('Could not open image: $error', isError: true);
    }
  }

  Future<void> _cropSourceFirst() async {
    final current = _sourceFile;
    if (current == null) return;
    final scheme = Theme.of(context).colorScheme;
    final cropped = await ref
        .read(photoResizerServiceProvider)
        .cropImage(
          current,
          preset: PhotoCropPreset.free,
          primaryColor: scheme.primary,
        );
    if (cropped == null || !mounted) return;
    _sourceFile = cropped;
    await _runRemoval(cropped);
  }

  Future<void> _runRemoval(File file) async {
    setState(() {
      _isProcessing = true;
      _progressMessage = 'Removing background offline via ONNX...';
      _savedRecord = null;
    });

    try {
      final inputBytes = await file.readAsBytes();
      final result = await ref
          .read(bgRemoverServiceProvider)
          .removeBackground(
            inputBytes,
            threshold: _threshold,
            smoothMask: _smoothMask,
            enhanceEdges: _enhanceEdges,
          );

      if (!mounted) return;
      _cutoutPngBytes = result.foregroundPngBytes;
      _imageWidth = result.width;
      _imageHeight = result.height;
      await _updateCompositePreview();
    } catch (error) {
      if (mounted) {
        _showSnack('Background removal failed: $error', isError: true);
      }
    } finally {
      if (mounted) {
        setState(() {
          _isProcessing = false;
        });
      }
    }
  }

  Future<void> _updateCompositePreview() async {
    final cutout = _cutoutPngBytes;
    if (cutout == null) return;

    final bgColor = _activeBackgroundColor;
    // Keep PNG when transparent background is selected.
    final effectiveFormat = bgColor == null
        ? BgExportFormat.png
        : _exportFormat;

    final composited = await ref
        .read(bgRemoverServiceProvider)
        .compositeBackground(
          foregroundPngBytes: cutout,
          backgroundColor: bgColor,
          format: effectiveFormat,
        );
    if (!mounted) return;
    setState(() {
      _exportFormat = effectiveFormat;
      _renderedOutputBytes = composited;
      _savedRecord = null;
    });
  }

  Future<void> _selectPreset(BgFillPreset preset) async {
    setState(() {
      _isCustomColor = false;
      _selectedPreset = preset;
      if (preset.color == null) {
        _exportFormat = BgExportFormat.png;
      }
    });
    await _updateCompositePreview();
  }

  Future<void> _openCustomColorDialog() async {
    Color draft = _customColor;
    const palette = <Color>[
      Color(0xFFFFFFFF),
      Color(0xFFF1F5F9),
      Color(0xFFCBE4F9),
      Color(0xFF93C5FD),
      Color(0xFF3B82F6),
      Color(0xFF1D4ED8),
      Color(0xFFFEE2E2),
      Color(0xFFEF4444),
      Color(0xFFB91C1C),
      Color(0xFFD1FAE5),
      Color(0xFF10B981),
      Color(0xFFFEF3C7),
      Color(0xFFF59E0B),
      Color(0xFF0F172A),
    ];

    final chosen = await showDialog<Color>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final r = (draft.r * 255).round();
            final g = (draft.g * 255).round();
            final b = (draft.b * 255).round();
            return AlertDialog(
              title: const Text('Custom Background Color'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: double.infinity,
                      height: 54,
                      decoration: BoxDecoration(
                        color: draft,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: Theme.of(context).colorScheme.outlineVariant,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final swatch in palette)
                          GestureDetector(
                            onTap: () => setDialogState(() => draft = swatch),
                            child: Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                color: swatch,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: draft.toARGB32() == swatch.toARGB32()
                                      ? Theme.of(context).colorScheme.primary
                                      : Colors.black26,
                                  width: draft.toARGB32() == swatch.toARGB32()
                                      ? 2.5
                                      : 1,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _ColorSliderRow(
                      label: 'R',
                      value: r.toDouble(),
                      activeColor: Colors.red,
                      onChanged: (v) => setDialogState(
                        () => draft = Color.fromARGB(255, v.round(), g, b),
                      ),
                    ),
                    _ColorSliderRow(
                      label: 'G',
                      value: g.toDouble(),
                      activeColor: Colors.green,
                      onChanged: (v) => setDialogState(
                        () => draft = Color.fromARGB(255, r, v.round(), b),
                      ),
                    ),
                    _ColorSliderRow(
                      label: 'B',
                      value: b.toDouble(),
                      activeColor: Colors.blue,
                      onChanged: (v) => setDialogState(
                        () => draft = Color.fromARGB(255, r, g, v.round()),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop(draft),
                  child: const Text('Apply Color'),
                ),
              ],
            );
          },
        );
      },
    );

    if (chosen == null || !mounted) return;
    setState(() {
      _customColor = chosen;
      _isCustomColor = true;
    });
    await _updateCompositePreview();
  }

  Future<void> _saveOutput() async {
    final bytes = _renderedOutputBytes;
    if (bytes == null) return;

    if (_saveToGalleryAlso) {
      final galleryOk = await PermissionService.ensureGalleryWritePermission(
        context,
      );
      if (!galleryOk || !mounted) return;
    }

    setState(() {
      _isProcessing = true;
      _progressMessage = 'Saving processed image locally...';
    });

    try {
      final title = _nameController.text.trim().isEmpty
          ? 'bg_removed_${DateTime.now().millisecondsSinceEpoch}'
          : _nameController.text.trim();
      final saveService = ref.read(fileSaveServiceProvider);
      final record = await saveService.saveBytes(
        bytes: bytes,
        title: title,
        extension: _exportFormat.extension,
        toolName: 'Background Remover',
        subFolder: 'BackgroundRemover',
        allowGlobalGalleryAutoSave: !_saveToGalleryAlso,
      );
      if (_saveToGalleryAlso) {
        await saveService.saveImageToGallery(
          bytes: bytes,
          name: '${AppFormatters.sanitizeFileName(title)}.${_exportFormat.extension}',
        );
      }

      ref.invalidate(historyListProvider);
      ref.invalidate(totalStorageBytesProvider);

      if (!mounted) return;
      setState(() => _savedRecord = record);
      _showSnack('Saved to ${record.title}.${record.fileType}');
    } catch (error) {
      if (mounted) _showSnack('Save failed: $error', isError: true);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _saveToDownloads() async {
    final bytes = _renderedOutputBytes;
    if (bytes == null) return;
    final title = _nameController.text.trim().isEmpty
        ? 'bg_removed_photo'
        : _nameController.text.trim();
    final res = await ref
        .read(fileSaveServiceProvider)
        .saveToDownloadsOrFiles(
          bytes: bytes,
          fileName: '${AppFormatters.sanitizeFileName(title)}.${_exportFormat.extension}',
        );
    if (!mounted) return;
    _showSnack(
      res.message ?? (res.success ? 'Exported.' : 'Export cancelled.'),
      isError: !res.success && res.message != null,
    );
  }

  Future<void> _shareOutput() async {
    final bytes = _renderedOutputBytes;
    if (bytes == null) return;
    if (_savedRecord != null) {
      await ref.read(fileSaveServiceProvider).shareFile(_savedRecord!);
      return;
    }
    final tempDir = await getTemporaryDirectory();
    final tempFile = File(
      p.join(
        tempDir.path,
        'bg_share_${DateTime.now().millisecondsSinceEpoch}.${_exportFormat.extension}',
      ),
    );
    await tempFile.writeAsBytes(bytes, flush: true);
    await SharePlus.instance.share(
      ShareParams(files: [XFile(tempFile.path)]),
    );
  }

  Future<void> _openInPassportMaker() async {
    final bytes = _renderedOutputBytes;
    if (bytes == null) return;
    final tempDir = await getTemporaryDirectory();
    final tempFile = File(
      p.join(
        tempDir.path,
        'bg_passport_seed_${DateTime.now().millisecondsSinceEpoch}.${_exportFormat.extension}',
      ),
    );
    await tempFile.writeAsBytes(bytes, flush: true);
    if (!mounted) return;
    Navigator.of(context).pushNamed(
      AppRoutes.passportMaker,
      arguments: tempFile.path,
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
            title: const Text('Offline BG Remover'),
            actions: [
              if (_sourceFile != null)
                IconButton(
                  tooltip: 'Crop Source',
                  onPressed: _isProcessing ? null : _cropSourceFirst,
                  icon: const Icon(Icons.crop_rounded),
                ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
            children: [
              // Source pick bar
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: _isProcessing
                          ? null
                          : () => _pickImage(ImageSource.gallery),
                      icon: const Icon(Icons.photo_library_rounded),
                      label: const Text('Pick Photo'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _isProcessing
                          ? null
                          : () => _pickImage(ImageSource.camera),
                      icon: const Icon(Icons.camera_alt_rounded),
                      label: const Text('Camera'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              if (_renderedOutputBytes == null)
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 280),
                  child: Card(
                    child: EmptyStateView(
                      icon: Icons.auto_fix_high_rounded,
                      badgeIcon: Icons.offline_bolt_rounded,
                      accentColor: AppColors.scannerEmerald,
                      title: '100% Offline Background Remover',
                      subtitle:
                          'Runs locally on your phone via ONNX Runtime. Remove backgrounds cleanly, swap to Passport Sky Blue or White, or export a transparent PNG.',
                      actionLabel: 'Select Photo',
                      actionIcon: Icons.add_photo_alternate_rounded,
                      onAction: () => _pickImage(ImageSource.gallery),
                    ),
                  ),
                )
              else ...[
                // Preview card with checkerboard when transparent
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: 290,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (_activeBackgroundColor == null)
                              const CustomPaint(
                                painter: _CheckerboardPainter(),
                              )
                            else
                              ColoredBox(color: _activeBackgroundColor!),
                            InteractiveViewer(
                              minScale: 0.8,
                              maxScale: 4.0,
                              child: Center(
                                child: Image.memory(
                                  _renderedOutputBytes!,
                                  fit: BoxFit.contain,
                                ),
                              ),
                            ),
                            Positioned(
                              top: 10,
                              left: 10,
                              child: Chip(
                                visualDensity: VisualDensity.compact,
                                label: Text(
                                  '$_imageWidth × $_imageHeight px • ${AppFormatters.formatBytes(_renderedOutputBytes!.length)}',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // Background color swatches
                Text(
                  'Background Fill',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final preset in BgFillPreset.defaults) ...[
                        _BackgroundSwatchChip(
                          label: preset.label,
                          color: preset.color,
                          selected:
                              !_isCustomColor &&
                              _selectedPreset.id == preset.id,
                          onTap: () => _selectPreset(preset),
                        ),
                        const SizedBox(width: 8),
                      ],
                      _BackgroundSwatchChip(
                        label: 'Custom',
                        color: _customColor,
                        isCustomIcon: true,
                        selected: _isCustomColor,
                        onTap: _openCustomColorDialog,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // Edge refinement controls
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
                              'Cutout Edge Threshold (${_threshold.toStringAsFixed(2)})',
                              style: theme.textTheme.labelLarge,
                            ),
                            TextButton.icon(
                              onPressed: _sourceFile == null || _isProcessing
                                  ? null
                                  : () => _runRemoval(_sourceFile!),
                              icon: const Icon(Icons.refresh_rounded, size: 18),
                              label: const Text('Re-cut'),
                            ),
                          ],
                        ),
                        Slider(
                          value: _threshold,
                          min: 0.2,
                          max: 0.8,
                          divisions: 12,
                          onChanged: (v) => setState(() => _threshold = v),
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: SwitchListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: const Text('Smooth'),
                                value: _smoothMask,
                                onChanged: (v) =>
                                    setState(() => _smoothMask = v),
                              ),
                            ),
                            Expanded(
                              child: SwitchListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: const Text('Sharp Edges'),
                                value: _enhanceEdges,
                                onChanged: (v) =>
                                    setState(() => _enhanceEdges = v),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                // Output format & file name
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          controller: _nameController,
                          decoration: const InputDecoration(
                            labelText: 'Output File Name',
                            prefixIcon: Icon(Icons.edit_rounded),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Export Format',
                          style: theme.textTheme.labelLarge,
                        ),
                        const SizedBox(height: 8),
                        SegmentedButton<BgExportFormat>(
                          segments: [
                            ButtonSegment(
                              value: BgExportFormat.png,
                              label: Text(BgExportFormat.png.label),
                            ),
                            ButtonSegment(
                              value: BgExportFormat.jpg,
                              enabled: _activeBackgroundColor != null,
                              label: Text(BgExportFormat.jpg.label),
                            ),
                          ],
                          selected: {_exportFormat},
                          onSelectionChanged: (selection) async {
                            setState(() => _exportFormat = selection.first);
                            await _updateCompositePreview();
                          },
                        ),
                        const SizedBox(height: 6),
                        SwitchListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Also save to Photos Gallery'),
                          value: _saveToGalleryAlso,
                          onChanged: (v) =>
                              setState(() => _saveToGalleryAlso = v),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                FilledButton.icon(
                  onPressed: _isProcessing ? null : _saveOutput,
                  icon: const Icon(Icons.save_alt_rounded),
                  label: Text(
                    _savedRecord == null
                        ? 'Save ${_exportFormat.extension.toUpperCase()} Locally'
                        : 'Save Another Copy',
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _isProcessing ? null : _saveToDownloads,
                        icon: const Icon(Icons.download_rounded),
                        label: const Text('Downloads'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _isProcessing ? null : _shareOutput,
                        icon: const Icon(Icons.share_rounded),
                        label: const Text('Share'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                FilledButton.tonalIcon(
                  onPressed: _isProcessing ? null : _openInPassportMaker,
                  icon: const Icon(Icons.portrait_rounded),
                  label: const Text('Use in Passport Sheet Maker'),
                ),
                if (_savedRecord != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: scheme.secondaryContainer.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.check_circle_rounded,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Logged to History: ${_savedRecord!.title}.${_savedRecord!.fileType}',
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
        if (_isProcessing) ProgressOverlay(message: _progressMessage),
      ],
    );
  }
}

class _BackgroundSwatchChip extends StatelessWidget {
  const _BackgroundSwatchChip({
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
    this.isCustomIcon = false,
  });

  final String label;
  final Color? color;
  final bool selected;
  final VoidCallback onTap;
  final bool isCustomIcon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: selected
              ? scheme.primaryContainer
              : scheme.surfaceContainerLow,
          border: Border.all(
            color: selected ? scheme.primary : scheme.outlineVariant,
            width: selected ? 1.8 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color,
                border: Border.all(color: scheme.outlineVariant),
              ),
              clipBehavior: Clip.antiAlias,
              child: color == null
                  ? const CustomPaint(painter: _CheckerboardPainter(cell: 5.5))
                  : (isCustomIcon
                        ? Icon(
                            Icons.colorize_rounded,
                            size: 13,
                            color: color!.computeLuminance() > 0.5
                                ? Colors.black87
                                : Colors.white,
                          )
                        : null),
            ),
            const SizedBox(width: 8),
            Text(
              label,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ColorSliderRow extends StatelessWidget {
  const _ColorSliderRow({
    required this.label,
    required this.value,
    required this.activeColor,
    required this.onChanged,
  });

  final String label;
  final double value;
  final Color activeColor;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 18,
          child: Text(label, style: Theme.of(context).textTheme.labelMedium),
        ),
        Expanded(
          child: Slider(
            value: value,
            max: 255,
            activeColor: activeColor,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 32,
          child: Text(
            '${value.round()}',
            textAlign: TextAlign.end,
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ),
      ],
    );
  }
}

class _CheckerboardPainter extends CustomPainter {
  const _CheckerboardPainter({this.cell = 14});

  final double cell;

  @override
  void paint(Canvas canvas, Size size) {
    final light = Paint()..color = const Color(0xFFF3F4F6);
    final dark = Paint()..color = const Color(0xFFD1D5DB);
    final rows = (size.height / cell).ceil();
    final cols = (size.width / cell).ceil();
    for (int r = 0; r < rows; r++) {
      for (int c = 0; c < cols; c++) {
        final rect = Rect.fromLTWH(c * cell, r * cell, cell, cell);
        canvas.drawRect(rect, (r + c).isEven ? light : dark);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CheckerboardPainter oldDelegate) =>
      oldDelegate.cell != cell;
}
