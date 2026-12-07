import 'dart:io';
import 'dart:typed_data';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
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
import '../services/whiteboard_filter_service.dart';

/// Offline Whiteboard Anti-Glare Filter turning uneven classroom whiteboard
/// photos into crisp documents with adaptive contrast & illumination cleanup.
class WhiteboardFilterScreen extends ConsumerStatefulWidget {
  const WhiteboardFilterScreen({super.key});

  @override
  ConsumerState<WhiteboardFilterScreen> createState() =>
      _WhiteboardFilterScreenState();
}

class _WhiteboardFilterScreenState
    extends ConsumerState<WhiteboardFilterScreen> {
  final ImagePicker _picker = ImagePicker();
  final TextEditingController _titleController = TextEditingController();

  Uint8List? _sourceBytes;
  WhiteboardFilterResult? _processed;
  HistoryRecord? _savedRecord;

  WhiteboardFilterMode _mode = WhiteboardFilterMode.colorMarkers;
  double _whitenessBoost = 0.72;
  double _contrastStrength = 0.65;
  bool _showOriginal = false;
  bool _isBusy = false;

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
    return 'Whiteboard_${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final previewBytes = _showOriginal
        ? _sourceBytes
        : (_processed?.outputBytes ?? _sourceBytes);

    return Scaffold(
      bottomNavigationBar: const AdBannerFooter(),
      appBar: AppBar(title: const Text('Whiteboard Anti-Glare Filter')),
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
                                Icons.wb_sunny_outlined,
                                color: AppColors.imageBlue,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Pick Classroom Whiteboard Photo',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Removes glossy glare & uneven corner shadows locally using illumination normalization and adaptive contrast stretching.',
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
                                onPressed: _isBusy ? null : _pickGallery,
                                icon: const Icon(Icons.photo_library_outlined),
                                label: const Text('Gallery'),
                              ),
                              OutlinedButton.icon(
                                onPressed: _isBusy ? null : _captureCamera,
                                icon: const Icon(Icons.photo_camera_outlined),
                                label: const Text('Camera'),
                              ),
                              OutlinedButton.icon(
                                onPressed: _isBusy ? null : _scanDoc,
                                icon: const Icon(
                                  Icons.document_scanner_rounded,
                                ),
                                label: const Text('Scanner'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (previewBytes != null) ...[
                    const SizedBox(height: 12),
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
                                    _showOriginal
                                        ? 'Original Photo'
                                        : 'Anti-Glare Enhanced',
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                SegmentedButton<bool>(
                                  segments: const [
                                    ButtonSegment(
                                      value: false,
                                      label: Text('After'),
                                    ),
                                    ButtonSegment(
                                      value: true,
                                      label: Text('Before'),
                                    ),
                                  ],
                                  selected: <bool>{_showOriginal},
                                  onSelectionChanged: (sel) => setState(
                                    () => _showOriginal = sel.first,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxHeight: 320),
                                child: Container(
                                  width: double.infinity,
                                  color: Colors.black12,
                                  child: Image.memory(
                                    previewBytes,
                                    fit: BoxFit.contain,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),
                            Text(
                              'Output Mode',
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 6),
                            SegmentedButton<WhiteboardFilterMode>(
                              segments: WhiteboardFilterMode.values
                                  .map(
                                    (m) => ButtonSegment(
                                      value: m,
                                      label: Text(m.label),
                                    ),
                                  )
                                  .toList(growable: false),
                              selected: <WhiteboardFilterMode>{_mode},
                              onSelectionChanged: (sel) {
                                setState(() => _mode = sel.first);
                                _runFilter();
                              },
                            ),
                            const SizedBox(height: 12),
                            Text(
                              'Anti-Glare & Whiteness Boost (${(_whitenessBoost * 100).round()}%)',
                              style: theme.textTheme.labelMedium,
                            ),
                            Slider(
                              value: _whitenessBoost,
                              min: 0.1,
                              max: 1.0,
                              onChanged: (v) =>
                                  setState(() => _whitenessBoost = v),
                              onChangeEnd: (_) => _runFilter(),
                            ),
                            Text(
                              'Ink Contrast Stretch (${(_contrastStrength * 100).round()}%)',
                              style: theme.textTheme.labelMedium,
                            ),
                            Slider(
                              value: _contrastStrength,
                              min: 0.1,
                              max: 1.0,
                              onChanged: (v) =>
                                  setState(() => _contrastStrength = v),
                              onChangeEnd: (_) => _runFilter(),
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              controller: _titleController,
                              decoration: const InputDecoration(
                                labelText: 'Output File Name',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                FilledButton.icon(
                                  onPressed: _isBusy
                                      ? null
                                      : () => _export(asPdf: false),
                                  icon: const Icon(Icons.save_alt_rounded),
                                  label: const Text('Save JPG'),
                                ),
                                FilledButton.tonalIcon(
                                  onPressed: _isBusy
                                      ? null
                                      : () => _export(asPdf: true),
                                  icon: const Icon(
                                    Icons.picture_as_pdf_rounded,
                                  ),
                                  label: const Text('Save PDF'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  if (_savedRecord != null) ...[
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
                                    'Saved "${_savedRecord!.title}" (${AppFormatters.formatBytes(_savedRecord!.sizeBytes)})',
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ],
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
                                  label: const Text('Open'),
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
              const ProgressOverlay(
                message: 'Applying whiteboard anti-glare filter...',
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickGallery() async {
    final granted = await PermissionService.ensurePhotosReadPermission(context);
    if (!granted || !mounted) return;
    final picked = await _picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 96,
    );
    if (picked == null) return;
    await _loadSourceBytes(await File(picked.path).readAsBytes());
  }

  Future<void> _captureCamera() async {
    final granted = await PermissionService.ensureCameraPermission(context);
    if (!granted || !mounted) return;
    try {
      final picked = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 96,
      );
      if (picked == null) return;
      await _loadSourceBytes(await File(picked.path).readAsBytes());
    } catch (e) {
      if (!mounted) return;
      await PermissionService.handleCameraError(context, e);
    }
  }

  Future<void> _scanDoc() async {
    final granted = await PermissionService.ensureCameraPermission(context);
    if (!granted || !mounted) return;
    try {
      final scanned = await CunningDocumentScanner.scanDocuments(
        noOfPages: 1,
        scannerSource: ScannerSource.cameraAndGallery,
        output: ScanOutput.images,
        androidScannerMode: AndroidScannerMode.full,
      );
      if (scanned == null || scanned.images.isEmpty) return;
      await _loadSourceBytes(await File(scanned.images.first).readAsBytes());
    } catch (e) {
      if (!mounted) return;
      final handled = await PermissionService.handleCameraError(context, e);
      if (!handled && mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Scanner error: $e')));
      }
    }
  }

  Future<void> _loadSourceBytes(Uint8List bytes) async {
    setState(() {
      _sourceBytes = bytes;
      _processed = null;
      _savedRecord = null;
      _showOriginal = false;
    });
    await _runFilter();
  }

  Future<void> _runFilter() async {
    final raw = _sourceBytes;
    if (raw == null) return;
    setState(() => _isBusy = true);
    try {
      final res = await ref.read(whiteboardFilterServiceProvider).applyFilter(
            imageBytes: raw,
            options: WhiteboardFilterOptions(
              mode: _mode,
              whitenessBoost: _whitenessBoost,
              contrastStrength: _contrastStrength,
            ),
          );
      if (!mounted) return;
      setState(() => _processed = res);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Filter failed: $e')));
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _export({required bool asPdf}) async {
    final processed = _processed;
    if (processed == null) return;
    setState(() => _isBusy = true);
    try {
      final title = _titleController.text.trim().isEmpty
          ? _defaultTitle()
          : _titleController.text.trim();
      final bytes = asPdf
          ? await ref
                .read(whiteboardFilterServiceProvider)
                .wrapInPdf(processed.outputBytes)
          : processed.outputBytes;
      final record = await ref
          .read(fileSaveServiceProvider)
          .saveBytes(
            bytes: bytes,
            title: title,
            extension: asPdf ? 'pdf' : processed.extension,
            toolName: 'Whiteboard Anti-Glare Filter',
            subFolder: 'WhiteboardScans',
          );
      ref.invalidate(historyListProvider);
      if (!mounted) return;
      setState(() => _savedRecord = record);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Save failed: $e')));
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _saveToDownloads() async {
    final rec = _savedRecord;
    if (rec == null) return;
    final file = File(rec.filePath);
    if (!await file.exists()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Saved file no longer exists on device.')),
      );
      return;
    }
    final bytes = await file.readAsBytes();
    final res = await ref
        .read(fileSaveServiceProvider)
        .saveToDownloadsOrFiles(
          bytes: bytes,
          fileName:
              '${AppFormatters.sanitizeFileName(rec.title)}.${rec.fileType}',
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
