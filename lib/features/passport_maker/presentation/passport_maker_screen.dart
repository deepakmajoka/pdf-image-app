import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/database/history_db.dart';
import '../../../core/services/file_save_service.dart';
import '../../../core/services/permission_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/progress_overlay.dart';
import '../../home/providers/history_provider.dart';
import '../../photo_resizer/services/photo_resizer_service.dart';
import '../domain/govt_exam_preset.dart';
import '../services/passport_maker_service.dart';

/// Passport Photo A4 Sheet & Indian Govt Exam Presets screen (100% offline).
class PassportMakerScreen extends ConsumerStatefulWidget {
  const PassportMakerScreen({super.key, this.initialImagePath});

  final String? initialImagePath;

  @override
  ConsumerState<PassportMakerScreen> createState() =>
      _PassportMakerScreenState();
}

class _PassportMakerScreenState extends ConsumerState<PassportMakerScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final TextEditingController _sheetNameController = TextEditingController(
    text: 'passport_a4_sheet',
  );
  final TextEditingController _examNameController = TextEditingController(
    text: 'exam_photo',
  );

  // Shared / Sheet tab state
  File? _sheetPhotoFile;
  PassportCopyCount _copyCount = PassportCopyCount.twelve;
  bool _drawCuttingGuides = true;
  PassportSheetOutput? _sheetOutput;
  bool _saveJpgToGallery = false;
  HistoryRecord? _savedSheetRecord;

  // Exam Preset tab state
  GovtExamPreset _selectedPreset = GovtExamPreset.sscUpscPhoto;
  int _examTargetKb = GovtExamPreset.sscUpscPhoto.defaultTargetKb;
  File? _examSourceFile;
  PhotoResizeResult? _examResult;
  bool _saveExamToGallery = false;
  HistoryRecord? _savedExamRecord;

  bool _isProcessing = false;
  String _progressMessage = 'Preparing passport layout...';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    final seedPath = widget.initialImagePath;
    if (seedPath != null && seedPath.isNotEmpty && File(seedPath).existsSync()) {
      _sheetPhotoFile = File(seedPath);
      _examSourceFile = File(seedPath);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _generateSheet();
      });
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _sheetNameController.dispose();
    _examNameController.dispose();
    super.dispose();
  }

  Future<File?> _pickRawImage(ImageSource source) async {
    final allowed = await (source == ImageSource.camera
        ? PermissionService.ensureCameraPermission(context)
        : PermissionService.ensurePhotosReadPermission(context));
    if (!allowed || !mounted) return null;

    final picker = ImagePicker();
    final picked = await picker.pickImage(source: source, imageQuality: 100);
    if (picked == null) return null;
    return File(picked.path);
  }

  Future<void> _pickSheetPhoto(ImageSource source, {bool crop = true}) async {
    try {
      final raw = await _pickRawImage(source);
      if (raw == null || !mounted) return;
      File selected = raw;
      if (crop) {
        final primary = Theme.of(context).colorScheme.primary;
        final cropped = await ref
            .read(passportMakerServiceProvider)
            .cropForRatio(
              raw,
              ratioX: PassportMakerService.passportWidthCm,
              ratioY: PassportMakerService.passportHeightCm,
              title: 'Crop Passport Photo (3.5×4.5 cm)',
              primaryColor: primary,
            );
        if (cropped != null) {
          selected = cropped;
        }
      }
      if (!mounted) return;
      _sheetPhotoFile = selected;
      await _generateSheet();
    } catch (error) {
      if (mounted) _showSnack('Failed to pick photo: $error', isError: true);
    }
  }

  Future<void> _recropSheetPhoto() async {
    final file = _sheetPhotoFile;
    if (file == null) return;
    final primary = Theme.of(context).colorScheme.primary;
    final cropped = await ref
        .read(passportMakerServiceProvider)
        .cropForRatio(
          file,
          ratioX: PassportMakerService.passportWidthCm,
          ratioY: PassportMakerService.passportHeightCm,
          title: 'Crop Passport Photo (3.5×4.5 cm)',
          primaryColor: primary,
        );
    if (cropped == null || !mounted) return;
    _sheetPhotoFile = cropped;
    await _generateSheet();
  }

  Future<void> _generateSheet() async {
    final file = _sheetPhotoFile;
    if (file == null) return;

    setState(() {
      _isProcessing = true;
      _progressMessage =
          'Building A4 ${_copyCount.count}-copy printable sheet...';
      _savedSheetRecord = null;
    });

    try {
      final bytes = await file.readAsBytes();
      final output = await ref
          .read(passportMakerServiceProvider)
          .generateSheet(
            photoBytes: bytes,
            copyCount: _copyCount,
            drawCuttingGuides: _drawCuttingGuides,
          );
      if (!mounted) return;
      setState(() {
        _sheetOutput = output;
      });
    } catch (error) {
      if (mounted) {
        _showSnack('Could not build A4 sheet: $error', isError: true);
      }
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _saveSheetPdf() async {
    final output = _sheetOutput;
    if (output == null) return;

    setState(() {
      _isProcessing = true;
      _progressMessage = 'Saving A4 PDF sheet...';
    });
    try {
      final base = _sheetNameController.text.trim().isEmpty
          ? 'passport_sheet_${output.copyCount.count}'
          : _sheetNameController.text.trim();
      final record = await ref
          .read(fileSaveServiceProvider)
          .saveBytes(
            bytes: output.pdfBytes,
            title: '${base}_${output.copyCount.count}copies',
            extension: 'pdf',
            toolName: 'Passport Sheet Maker',
            subFolder: 'PassportSheets',
          );
      ref.invalidate(historyListProvider);
      ref.invalidate(totalStorageBytesProvider);
      if (!mounted) return;
      setState(() => _savedSheetRecord = record);
      _showSnack('Saved A4 PDF: ${record.title}.pdf');
    } catch (error) {
      if (mounted) _showSnack('Save failed: $error', isError: true);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _saveSheetJpg() async {
    final output = _sheetOutput;
    if (output == null) return;

    if (_saveJpgToGallery) {
      final ok = await PermissionService.ensureGalleryWritePermission(context);
      if (!ok || !mounted) return;
    }

    setState(() {
      _isProcessing = true;
      _progressMessage = 'Saving 300 DPI A4 JPG sheet...';
    });
    try {
      final base = _sheetNameController.text.trim().isEmpty
          ? 'passport_sheet_${output.copyCount.count}'
          : _sheetNameController.text.trim();
      final saveService = ref.read(fileSaveServiceProvider);
      final record = await saveService.saveBytes(
        bytes: output.jpgBytes,
        title: '${base}_${output.copyCount.count}copies',
        extension: 'jpg',
        toolName: 'Passport Sheet Maker',
        subFolder: 'PassportSheets',
      );
      if (_saveJpgToGallery) {
        await saveService.saveImageToGallery(
          bytes: output.jpgBytes,
          name: '${AppFormatters.sanitizeFileName(record.title)}.jpg',
        );
      }
      ref.invalidate(historyListProvider);
      ref.invalidate(totalStorageBytesProvider);
      if (!mounted) return;
      setState(() => _savedSheetRecord = record);
      _showSnack('Saved A4 JPG: ${record.title}.jpg');
    } catch (error) {
      if (mounted) _showSnack('Save failed: $error', isError: true);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _printSheetPdf() async {
    final output = _sheetOutput;
    if (output == null) return;
    await Printing.layoutPdf(
      name: 'Passport_Sheet_${output.copyCount.count}_Copies.pdf',
      onLayout: (_) async => output.pdfBytes,
    );
  }

  Future<void> _shareSheet({required bool pdf}) async {
    final output = _sheetOutput;
    if (output == null) return;
    final tempDir = await getTemporaryDirectory();
    final ext = pdf ? 'pdf' : 'jpg';
    final file = File(
      p.join(
        tempDir.path,
        'passport_${output.copyCount.count}_copies_${DateTime.now().millisecondsSinceEpoch}.$ext',
      ),
    );
    await file.writeAsBytes(pdf ? output.pdfBytes : output.jpgBytes, flush: true);
    await SharePlus.instance.share(ShareParams(files: [XFile(file.path)]));
  }

  // ---- Govt Exam Presets tab methods ----

  void _selectExamPreset(GovtExamPreset preset) {
    setState(() {
      _selectedPreset = preset;
      _examTargetKb = preset.defaultTargetKb;
      _examNameController.text = AppFormatters.sanitizeFileName(
        preset.shortLabel.toLowerCase(),
      );
      _examResult = null;
      _savedExamRecord = null;
    });
    if (_examSourceFile != null) {
      _optimizeExamPhoto();
    }
  }

  Future<void> _pickExamPhoto(ImageSource source) async {
    try {
      final raw = await _pickRawImage(source);
      if (raw == null || !mounted) return;
      final primary = Theme.of(context).colorScheme.primary;
      final cropped = await ref
          .read(passportMakerServiceProvider)
          .cropForRatio(
            raw,
            ratioX: _selectedPreset.ratioX,
            ratioY: _selectedPreset.ratioY,
            title: 'Crop for ${_selectedPreset.shortLabel}',
            primaryColor: primary,
          );
      if (!mounted) return;
      _examSourceFile = cropped ?? raw;
      await _optimizeExamPhoto();
    } catch (error) {
      if (mounted) _showSnack('Failed to pick photo: $error', isError: true);
    }
  }

  Future<void> _optimizeExamPhoto() async {
    final file = _examSourceFile;
    if (file == null) return;

    setState(() {
      _isProcessing = true;
      _progressMessage =
          'Optimizing for ${_selectedPreset.shortLabel} ($_examTargetKb KB)...';
      _savedExamRecord = null;
    });

    try {
      final bytes = await file.readAsBytes();
      final result = await ref
          .read(passportMakerServiceProvider)
          .optimizeForPreset(
            sourceBytes: bytes,
            preset: _selectedPreset,
            targetKbOverride: _examTargetKb,
          );
      if (!mounted) return;
      setState(() {
        _examResult = result;
      });
    } catch (error) {
      if (mounted) _showSnack('Optimization failed: $error', isError: true);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _saveExamOutput() async {
    final result = _examResult;
    if (result == null) return;

    if (_saveExamToGallery) {
      final ok = await PermissionService.ensureGalleryWritePermission(context);
      if (!ok || !mounted) return;
    }

    setState(() {
      _isProcessing = true;
      _progressMessage = 'Saving exam-ready JPG...';
    });

    try {
      final title = _examNameController.text.trim().isEmpty
          ? _selectedPreset.id
          : _examNameController.text.trim();
      final saveService = ref.read(fileSaveServiceProvider);
      final record = await saveService.saveBytes(
        bytes: result.outputBytes,
        title: title,
        extension: 'jpg',
        toolName: 'Govt Exam Preset (${_selectedPreset.shortLabel})',
        subFolder: 'GovtExamPhotos',
      );
      if (_saveExamToGallery) {
        await saveService.saveImageToGallery(
          bytes: result.outputBytes,
          name: '${AppFormatters.sanitizeFileName(record.title)}.jpg',
        );
      }
      ref.invalidate(historyListProvider);
      ref.invalidate(totalStorageBytesProvider);
      if (!mounted) return;
      setState(() => _savedExamRecord = record);
      _showSnack(
        'Saved ${record.title}.jpg (${AppFormatters.formatBytes(result.outputSizeBytes)})',
      );
    } catch (error) {
      if (mounted) _showSnack('Save failed: $error', isError: true);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _saveExamToDownloads() async {
    final result = _examResult;
    if (result == null) return;
    final baseName = _examNameController.text.trim().isEmpty
        ? _selectedPreset.id
        : _examNameController.text.trim();
    final res = await ref
        .read(fileSaveServiceProvider)
        .saveToDownloadsOrFiles(
          bytes: result.outputBytes,
          fileName: '${AppFormatters.sanitizeFileName(baseName)}.jpg',
        );
    if (!mounted) return;
    _showSnack(
      res.message ?? (res.success ? 'Exported.' : 'Export cancelled.'),
      isError: !res.success && res.message != null,
    );
  }

  Future<void> _shareExamOutput() async {
    final result = _examResult;
    if (result == null) return;
    if (_savedExamRecord != null) {
      await ref.read(fileSaveServiceProvider).shareFile(_savedExamRecord!);
      return;
    }
    final tempDir = await getTemporaryDirectory();
    final file = File(
      p.join(
        tempDir.path,
        '${_selectedPreset.id}_${DateTime.now().millisecondsSinceEpoch}.jpg',
      ),
    );
    await file.writeAsBytes(result.outputBytes, flush: true);
    await SharePlus.instance.share(ShareParams(files: [XFile(file.path)]));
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
    return Stack(
      children: [
        Scaffold(
          bottomNavigationBar: const AdBannerFooter(),
          appBar: AppBar(
            title: const Text('Passport & Govt Exam'),
            bottom: TabBar(
              controller: _tabController,
              tabs: const [
                Tab(
                  icon: Icon(Icons.grid_view_rounded),
                  text: 'A4 Photo Sheet',
                ),
                Tab(
                  icon: Icon(Icons.badge_rounded),
                  text: 'Govt Exam Presets',
                ),
              ],
            ),
          ),
          body: TabBarView(
            controller: _tabController,
            children: [
              _buildA4SheetTab(context),
              _buildExamPresetsTab(context),
            ],
          ),
        ),
        if (_isProcessing) ProgressOverlay(message: _progressMessage),
      ],
    );
  }

  Widget _buildA4SheetTab(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
      children: [
        Row(
          children: [
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed: _isProcessing
                    ? null
                    : () => _pickSheetPhoto(ImageSource.gallery),
                icon: const Icon(Icons.photo_library_rounded),
                label: const Text('Pick & Crop Photo'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _isProcessing
                    ? null
                    : () => _pickSheetPhoto(ImageSource.camera),
                icon: const Icon(Icons.camera_alt_rounded),
                label: const Text('Camera'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),

        // Copy count & border options
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Copies on A4 Sheet (3.5 × 4.5 cm each)',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final option in PassportCopyCount.values)
                      ChoiceChip(
                        label: Text(option.label),
                        selected: _copyCount == option,
                        onSelected: (selected) async {
                          if (!selected) return;
                          setState(() => _copyCount = option);
                          if (_sheetPhotoFile != null) {
                            await _generateSheet();
                          }
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Thin Cutting Guide Borders'),
                  subtitle: const Text(
                    'Draws crisp trim outlines around each photo',
                  ),
                  value: _drawCuttingGuides,
                  onChanged: (v) async {
                    setState(() => _drawCuttingGuides = v);
                    if (_sheetPhotoFile != null) {
                      await _generateSheet();
                    }
                  },
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),

        if (_sheetOutput == null)
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 280),
            child: Card(
              child: EmptyStateView(
                icon: Icons.grid_on_rounded,
                badgeIcon: Icons.print_rounded,
                accentColor: AppColors.indigoPrimary,
                title: 'Printable A4 Passport Sheet',
                subtitle:
                    'Pick any passport portrait photo (or bring one straight from Offline BG Remover). Generates true-scale 6, 8, 12, or 20 copies on A4.',
                actionLabel: 'Choose Photo',
                actionIcon: Icons.add_a_photo_rounded,
                onAction: () => _pickSheetPhoto(ImageSource.gallery),
              ),
            ),
          )
        else ...[
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 8, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'A4 Preview (${_sheetOutput!.copyCount.count} copies • ${AppFormatters.formatBytes(_sheetOutput!.pdfBytes.length)} PDF)',
                          style: theme.textTheme.labelLarge,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _isProcessing ? null : _recropSheetPhoto,
                        icon: const Icon(Icons.crop_rounded, size: 18),
                        label: const Text('Re-crop'),
                      ),
                    ],
                  ),
                ),
                Container(
                  color: scheme.surfaceContainerHighest,
                  height: 360,
                  padding: const EdgeInsets.all(12),
                  child: Center(
                    child: Container(
                      decoration: BoxDecoration(
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.14),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Image.memory(
                        _sheetOutput!.jpgBytes,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _sheetNameController,
            decoration: const InputDecoration(
              labelText: 'Sheet File Name',
              prefixIcon: Icon(Icons.description_rounded),
            ),
          ),
          const SizedBox(height: 6),
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('Also save A4 JPG to Photos Gallery'),
            value: _saveJpgToGallery,
            onChanged: (v) => setState(() => _saveJpgToGallery = v),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _isProcessing ? null : _saveSheetPdf,
                  icon: const Icon(Icons.picture_as_pdf_rounded),
                  label: const Text('Save A4 PDF'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: _isProcessing ? null : _saveSheetJpg,
                  icon: const Icon(Icons.image_rounded),
                  label: const Text('Save A4 JPG'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isProcessing ? null : _printSheetPdf,
                  icon: const Icon(Icons.print_rounded),
                  label: const Text('Print PDF'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isProcessing
                      ? null
                      : () => _shareSheet(pdf: true),
                  icon: const Icon(Icons.share_rounded),
                  label: const Text('Share PDF'),
                ),
              ),
            ],
          ),
          if (_savedSheetRecord != null) ...[
            const SizedBox(height: 10),
            _SavedConfirmationBanner(record: _savedSheetRecord!),
          ],
        ],
      ],
    );
  }

  Widget _buildExamPresetsTab(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
      children: [
        Text(
          'Select Govt Exam / Document Preset',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final preset in GovtExamPreset.all)
              ChoiceChip(
                label: Text(preset.shortLabel),
                selected: _selectedPreset.id == preset.id,
                onSelected: (selected) {
                  if (selected) _selectExamPreset(preset);
                },
              ),
          ],
        ),
        const SizedBox(height: 12),

        // Selected preset specification card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.verified_rounded, color: scheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _selectedPreset.title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text(_selectedPreset.sizeRangeLabel),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Physical Size: ${_selectedPreset.physicalSizeLabel}  •  Pixels: ${_selectedPreset.dimensionsLabel}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _selectedPreset.notes,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurface.withValues(alpha: 0.72),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Target Max Size: $_examTargetKb KB',
                      style: theme.textTheme.labelLarge,
                    ),
                    Text(
                      'Range: ${_selectedPreset.sizeRangeLabel}',
                      style: theme.textTheme.labelSmall,
                    ),
                  ],
                ),
                Slider(
                  value: _examTargetKb.toDouble(),
                  min: _selectedPreset.minKb.toDouble(),
                  max: _selectedPreset.maxKb.toDouble(),
                  divisions:
                      (_selectedPreset.maxKb - _selectedPreset.minKb).clamp(
                        1,
                        50,
                      ),
                  onChanged: (v) => setState(() => _examTargetKb = v.round()),
                  onChangeEnd: (_) {
                    if (_examSourceFile != null) _optimizeExamPhoto();
                  },
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),

        Row(
          children: [
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed: _isProcessing
                    ? null
                    : () => _pickExamPhoto(ImageSource.gallery),
                icon: const Icon(Icons.photo_library_rounded),
                label: const Text('Pick & Auto-Crop'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _isProcessing
                    ? null
                    : () => _pickExamPhoto(ImageSource.camera),
                icon: const Icon(Icons.camera_alt_rounded),
                label: const Text('Camera'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),

        if (_examResult == null)
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 240),
            child: Card(
              child: EmptyStateView(
                icon: Icons.badge_rounded,
                badgeIcon: Icons.compress_rounded,
                accentColor: AppColors.imageBlue,
                title: 'Exact Govt Portal Sizing',
                subtitle:
                    'Automatically crops to ${_selectedPreset.physicalSizeLabel}, resizes to ${_selectedPreset.dimensionsLabel}, and hits ${_selectedPreset.sizeRangeLabel} in JPG offline.',
                actionLabel: 'Pick Image',
                actionIcon: Icons.add_photo_alternate_rounded,
                onAction: () => _pickExamPhoto(ImageSource.gallery),
              ),
            ),
          )
        else ...[
          Card(
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      constraints: const BoxConstraints(maxHeight: 220),
                      decoration: BoxDecoration(
                        border: Border.all(color: scheme.outlineVariant),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Image.memory(
                        _examResult!.outputBytes,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: _StatTile(
                          label: 'Before',
                          value: AppFormatters.formatBytes(
                            _examResult!.originalBytes,
                          ),
                          sub:
                              '${_examResult!.originalWidth}×${_examResult!.originalHeight}',
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _StatTile(
                          label: 'After (JPG Q${_examResult!.appliedQuality})',
                          value: AppFormatters.formatBytes(
                            _examResult!.outputSizeBytes,
                          ),
                          sub:
                              '${_examResult!.outputWidth}×${_examResult!.outputHeight}',
                          highlight: true,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _examNameController,
            decoration: const InputDecoration(
              labelText: 'Output File Name',
              prefixIcon: Icon(Icons.edit_rounded),
            ),
          ),
          const SizedBox(height: 6),
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('Also save to Photos Gallery'),
            value: _saveExamToGallery,
            onChanged: (v) => setState(() => _saveExamToGallery = v),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _isProcessing ? null : _saveExamOutput,
            icon: const Icon(Icons.save_alt_rounded),
            label: const Text('Save Exam JPG Locally'),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isProcessing ? null : _saveExamToDownloads,
                  icon: const Icon(Icons.download_rounded),
                  label: const Text('Downloads'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isProcessing ? null : _shareExamOutput,
                  icon: const Icon(Icons.share_rounded),
                  label: const Text('Share'),
                ),
              ),
            ],
          ),
          if (_savedExamRecord != null) ...[
            const SizedBox(height: 10),
            _SavedConfirmationBanner(record: _savedExamRecord!),
          ],
        ],
      ],
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.label,
    required this.value,
    required this.sub,
    this.highlight = false,
  });

  final String label;
  final String value;
  final String sub;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        color: highlight
            ? scheme.primaryContainer.withValues(alpha: 0.45)
            : scheme.surfaceContainerLow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.labelSmall),
          const SizedBox(height: 2),
          Text(
            value,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: highlight ? scheme.primary : null,
            ),
          ),
          Text(sub, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}

class _SavedConfirmationBanner extends StatelessWidget {
  const _SavedConfirmationBanner({required this.record});

  final HistoryRecord record;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.check_circle_rounded, color: scheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Logged to History: ${record.title}.${record.fileType}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}
