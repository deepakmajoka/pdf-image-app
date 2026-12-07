import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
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
import '../services/exif_cleaner_service.dart';

/// EXIF Metadata Viewer & 1-Tap Privacy Cleaner screen (100% offline).
class ExifCleanerScreen extends ConsumerStatefulWidget {
  const ExifCleanerScreen({super.key});

  @override
  ConsumerState<ExifCleanerScreen> createState() => _ExifCleanerScreenState();
}

class _ExifCleanerScreenState extends ConsumerState<ExifCleanerScreen> {
  final TextEditingController _nameController = TextEditingController();

  Uint8List? _currentBytes;
  ExifInspectionResult? _inspection;
  Uint8List? _cleanBytes;
  bool _encodeAsPng = false;
  bool _saveToGalleryAlso = false;

  bool _isProcessing = false;
  String _progressMessage = 'Reading EXIF metadata...';
  HistoryRecord? _savedRecord;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _pickImage(ImageSource source) async {
    final allowed = await (source == ImageSource.camera
        ? PermissionService.ensureCameraPermission(context)
        : PermissionService.ensurePhotosReadPermission(context));
    if (!allowed || !mounted) return;

    try {
      final picker = ImagePicker();
      // Keep original metadata intact when reading! (Do not re-compress via picker)
      final picked = await picker.pickImage(source: source);
      if (picked == null || !mounted) return;

      setState(() {
        _isProcessing = true;
        _progressMessage = 'Inspecting image EXIF tags...';
        _cleanBytes = null;
        _savedRecord = null;
      });

      final bytes = await File(picked.path).readAsBytes();
      final result = await ref
          .read(exifCleanerServiceProvider)
          .inspectBytes(bytes);

      if (!mounted) return;
      _nameController.text =
          '${p.basenameWithoutExtension(picked.path)}_clean';
      setState(() {
        _currentBytes = bytes;
        _inspection = result;
        _encodeAsPng = p.extension(picked.path).toLowerCase() == '.png';
      });
    } catch (error) {
      if (mounted) _showSnack('Failed to read image: $error', isError: true);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _stripAndSaveCleanCopy() async {
    final source = _currentBytes;
    if (source == null) return;

    if (_saveToGalleryAlso) {
      final ok = await PermissionService.ensureGalleryWritePermission(context);
      if (!ok || !mounted) return;
    }

    setState(() {
      _isProcessing = true;
      _progressMessage = 'Stripping GPS, camera & EXIF metadata...';
    });

    try {
      final service = ref.read(exifCleanerServiceProvider);
      final clean = await service.stripMetadata(
        source,
        encodeAsPng: _encodeAsPng,
      );
      final recheck = await service.inspectBytes(clean);

      final ext = _encodeAsPng ? 'png' : 'jpg';
      final title = _nameController.text.trim().isEmpty
          ? 'clean_photo_${DateTime.now().millisecondsSinceEpoch}'
          : _nameController.text.trim();

      final saveService = ref.read(fileSaveServiceProvider);
      final record = await saveService.saveBytes(
        bytes: clean,
        title: title,
        extension: ext,
        toolName: 'EXIF Privacy Cleaner',
        subFolder: 'CleanPhotos',
        allowGlobalGalleryAutoSave: !_saveToGalleryAlso,
      );
      if (_saveToGalleryAlso) {
        await saveService.saveImageToGallery(
          bytes: clean,
          name: '${AppFormatters.sanitizeFileName(record.title)}.$ext',
        );
      }

      ref.invalidate(historyListProvider);
      ref.invalidate(totalStorageBytesProvider);

      if (!mounted) return;
      setState(() {
        _currentBytes = clean;
        _cleanBytes = clean;
        _inspection = recheck;
        _savedRecord = record;
      });
      _showSnack(
        'Clean copy saved! All EXIF & GPS metadata stripped (${recheck.allTags.length} tags remaining).',
      );
    } catch (error) {
      if (mounted) _showSnack('Metadata strip failed: $error', isError: true);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _saveToDownloads() async {
    final bytes = _cleanBytes;
    if (bytes == null) return;
    final ext = _encodeAsPng ? 'png' : 'jpg';
    final title = _nameController.text.trim().isEmpty
        ? 'clean_photo'
        : _nameController.text.trim();
    final res = await ref
        .read(fileSaveServiceProvider)
        .saveToDownloadsOrFiles(
          bytes: bytes,
          fileName: '${AppFormatters.sanitizeFileName(title)}.$ext',
        );
    if (!mounted) return;
    _showSnack(
      res.message ?? (res.success ? 'Exported.' : 'Export cancelled.'),
      isError: !res.success && res.message != null,
    );
  }

  Future<void> _shareClean() async {
    if (_savedRecord != null) {
      await ref.read(fileSaveServiceProvider).shareFile(_savedRecord!);
      return;
    }
    final bytes = _cleanBytes;
    if (bytes == null) return;
    final tempDir = await getTemporaryDirectory();
    final ext = _encodeAsPng ? 'png' : 'jpg';
    final file = File(
      p.join(tempDir.path, 'clean_${DateTime.now().millisecondsSinceEpoch}.$ext'),
    );
    await file.writeAsBytes(bytes, flush: true);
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
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final info = _inspection;

    return Stack(
      children: [
        Scaffold(
          bottomNavigationBar: const AdBannerFooter(),
          appBar: AppBar(title: const Text('EXIF Viewer & Privacy Cleaner')),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
            children: [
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
              const SizedBox(height: 14),

              if (info == null)
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 280),
                  child: Card(
                    child: EmptyStateView(
                      icon: Icons.location_off_rounded,
                      badgeIcon: Icons.privacy_tip_rounded,
                      accentColor: AppColors.securityAmber,
                      title: 'Inspect & Strip Photo Metadata',
                      subtitle:
                          'Check photos for hidden GPS coordinates, camera model, lens info, and timestamps before sharing — then strip all EXIF tags in 1 tap.',
                      actionLabel: 'Select Photo',
                      actionIcon: Icons.add_photo_alternate_rounded,
                      onAction: () => _pickImage(ImageSource.gallery),
                    ),
                  ),
                )
              else ...[
                // Thumbnail + Privacy Risk Banner
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: Image.memory(
                                _currentBytes!,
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
                                  Chip(
                                    visualDensity: VisualDensity.compact,
                                    backgroundColor: info.hasPrivacyMetadata
                                        ? scheme.errorContainer
                                        : Colors.green.withValues(alpha: 0.16),
                                    label: Text(
                                      info.hasPrivacyMetadata
                                          ? '${info.allTags.length} Metadata Tag(s) Found'
                                          : 'Clean — Zero Privacy Tags',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: info.hasPrivacyMetadata
                                            ? scheme.onErrorContainer
                                            : Colors.green.shade800,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${info.width} × ${info.height} px • ${AppFormatters.formatBytes(info.sizeBytes)}',
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                // Key Metadata Card
                Card(
                  child: Column(
                    children: [
                      ListTile(
                        leading: Icon(
                          Icons.location_on_rounded,
                          color: info.hasGps ? scheme.error : scheme.primary,
                        ),
                        title: const Text('GPS Coordinates'),
                        subtitle: Text(info.formattedCoordinates),
                        trailing: info.hasGps
                            ? const Chip(label: Text('EXPOSED'))
                            : null,
                      ),
                      const Divider(height: 1),
                      ListTile(
                        leading: const Icon(Icons.photo_camera_rounded),
                        title: const Text('Camera Make & Model'),
                        subtitle: Text(
                          info.lensModel != null
                              ? '${info.cameraSummary} (${info.lensModel})'
                              : info.cameraSummary,
                        ),
                      ),
                      const Divider(height: 1),
                      ListTile(
                        leading: const Icon(Icons.schedule_rounded),
                        title: const Text('Capture Timestamp'),
                        subtitle: Text(info.timestamp ?? 'Not recorded'),
                      ),
                      if (info.software != null) ...[
                        const Divider(height: 1),
                        ListTile(
                          leading: const Icon(Icons.memory_rounded),
                          title: const Text('Software / Editor'),
                          subtitle: Text(info.software!),
                        ),
                      ],
                    ],
                  ),
                ),

                if (info.allTags.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Card(
                    child: ExpansionTile(
                      title: Text(
                        'All EXIF Tags (${info.allTags.length})',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      children: [
                        for (final tag in info.allTags)
                          ListTile(
                            dense: true,
                            title: Text(
                              tag.name,
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            subtitle: Text(tag.value),
                          ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),

                TextField(
                  controller: _nameController,
                  decoration: const InputDecoration(
                    labelText: 'Clean Output File Name',
                    prefixIcon: Icon(Icons.edit_rounded),
                  ),
                ),
                const SizedBox(height: 6),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Also save clean copy to Photos Gallery'),
                  value: _saveToGalleryAlso,
                  onChanged: (v) => setState(() => _saveToGalleryAlso = v),
                ),
                const SizedBox(height: 10),

                FilledButton.icon(
                  onPressed: _isProcessing ? null : _stripAndSaveCleanCopy,
                  icon: const Icon(Icons.cleaning_services_rounded),
                  label: const Text('Strip Metadata & Save Clean Copy'),
                ),

                if (_cleanBytes != null) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _saveToDownloads,
                          icon: const Icon(Icons.download_rounded),
                          label: const Text('Downloads'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _shareClean,
                          icon: const Icon(Icons.share_rounded),
                          label: const Text('Share'),
                        ),
                      ),
                    ],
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
