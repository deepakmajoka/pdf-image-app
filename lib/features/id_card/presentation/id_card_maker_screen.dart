import 'dart:io';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../../../core/database/history_db.dart';
import '../../../core/services/file_save_service.dart';
import '../../../core/services/permission_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../home/providers/history_provider.dart';
import '../../scanner/services/document_scanner_service.dart';
import '../services/id_card_pdf_service.dart';

/// ID Card (Front + Back) Maker with camera scan, gallery+crop, and live A4 PDF preview.
class IdCardMakerScreen extends ConsumerStatefulWidget {
  const IdCardMakerScreen({super.key});

  @override
  ConsumerState<IdCardMakerScreen> createState() => _IdCardMakerScreenState();
}

class _IdCardMakerScreenState extends ConsumerState<IdCardMakerScreen> {
  File? _frontFile;
  File? _backFile;
  IdCardPrintSize _printSize = IdCardPrintSize.large;
  bool _showLabels = true;
  bool _isBusy = false;
  late final TextEditingController _nameController;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: _defaultFileName());
  }

  @override
  void dispose() {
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
    return 'ID_Card_$y$m${d}_$hh$mm';
  }

  bool get _isReadyForPreview => _frontFile != null && _backFile != null;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      bottomNavigationBar: const AdBannerFooter(),
      appBar: AppBar(
        title: const Text('ID Card (Front + Back)'),
        actions: [
          if (_frontFile != null || _backFile != null)
            TextButton.icon(
              onPressed: _isBusy
                  ? null
                  : () => setState(() {
                      _frontFile = null;
                      _backFile = null;
                    }),
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Reset'),
            ),
        ],
      ),
      body: SafeArea(
        child: Stack(
          children: [
            SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _nameController,
                    textInputAction: TextInputAction.done,
                    decoration: const InputDecoration(
                      labelText: 'Output PDF Title',
                      hintText: 'e.g. Passport_ID_Card',
                      prefixIcon: Icon(Icons.badge_outlined),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Front Side Slot
                  _CardSideSlot(
                    sideTitle: 'Front Side',
                    buttonLabel: 'Scan/Pick Front Side',
                    file: _frontFile,
                    onCameraScan: () => _acquireSide(isFront: true, fromCamera: true),
                    onGalleryPickCrop: () =>
                        _acquireSide(isFront: true, fromCamera: false),
                    onRecrop: _frontFile == null
                        ? null
                        : () => _recropSide(isFront: true),
                    onClear: _frontFile == null
                        ? null
                        : () => setState(() => _frontFile = null),
                  ),
                  const SizedBox(height: 14),

                  // Back Side Slot
                  _CardSideSlot(
                    sideTitle: 'Back Side',
                    buttonLabel: 'Scan/Pick Back Side',
                    file: _backFile,
                    onCameraScan: () =>
                        _acquireSide(isFront: false, fromCamera: true),
                    onGalleryPickCrop: () =>
                        _acquireSide(isFront: false, fromCamera: false),
                    onRecrop: _backFile == null
                        ? null
                        : () => _recropSide(isFront: false),
                    onClear: _backFile == null
                        ? null
                        : () => setState(() => _backFile = null),
                  ),
                  const SizedBox(height: 16),

                  // Layout Settings
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'A4 Layout Options',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 10),
                          SegmentedButton<IdCardPrintSize>(
                            segments: [
                              for (final size in IdCardPrintSize.values)
                                ButtonSegment<IdCardPrintSize>(
                                  value: size,
                                  label: Text(
                                    size == IdCardPrintSize.standard
                                        ? 'Standard ID'
                                        : 'Large Print',
                                  ),
                                ),
                            ],
                            selected: <IdCardPrintSize>{_printSize},
                            onSelectionChanged: (selection) {
                              setState(() => _printSize = selection.first);
                            },
                          ),
                          const SizedBox(height: 8),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Show Front / Back labels'),
                            value: _showLabels,
                            onChanged: (val) =>
                                setState(() => _showLabels = val),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  if (_isReadyForPreview) ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Live A4 PDF Preview',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        TextButton.icon(
                          onPressed: _openFullPdfPreview,
                          icon: const Icon(Icons.fullscreen_rounded, size: 18),
                          label: const Text('Full Screen'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Card(
                      clipBehavior: Clip.antiAlias,
                      child: SizedBox(
                        height: 400,
                        child: PdfPreview(
                          key: ValueKey(
                            '${_frontFile!.path}|${_backFile!.path}|${_printSize.name}|$_showLabels',
                          ),
                          build: (_) => _generatePdfBytes(),
                          initialPageFormat: PdfPageFormat.a4,
                          canChangePageFormat: false,
                          canChangeOrientation: false,
                          canDebug: false,
                          allowPrinting: true,
                          allowSharing: true,
                          pdfFileName:
                              '${AppFormatters.sanitizeFileName(_nameController.text)}.pdf',
                          scrollViewDecoration: BoxDecoration(
                            color: colorScheme.surfaceContainerLow,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: _isBusy ? null : _savePdfToHistory,
                      icon: const Icon(Icons.save_alt_rounded),
                      label: const Text('Save A4 PDF to Local History'),
                    ),
                  ] else
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainer,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: colorScheme.outlineVariant),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.info_outline_rounded,
                            color: colorScheme.primary,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'Add both Front and Back sides to generate the live A4 PDF preview.',
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            if (_isBusy)
              Container(
                color: Colors.black.withValues(alpha: 0.35),
                child: const Center(child: CircularProgressIndicator()),
              ),
          ],
        ),
      ),
    );
  }

  Future<Uint8List> _generatePdfBytes() {
    final service = ref.read(idCardPdfServiceProvider);
    return service.buildA4PortraitPdf(
      frontFile: _frontFile!,
      backFile: _backFile!,
      title: _nameController.text,
      printSize: _printSize,
      showSideLabels: _showLabels,
    );
  }

  Future<void> _acquireSide({
    required bool isFront,
    required bool fromCamera,
  }) async {
    final primaryColor = Theme.of(context).colorScheme.primary;
    final bool allowed;
    if (fromCamera) {
      allowed = await PermissionService.ensureCameraPermission(context);
    } else {
      allowed = await PermissionService.ensurePhotosReadPermission(context);
    }
    if (!allowed || !mounted) return;

    final scanner = ref.read(documentScannerServiceProvider);
    final sideLabel = isFront ? 'Front Side' : 'Back Side';

    setState(() => _isBusy = true);
    try {
      File? acquired;
      if (fromCamera) {
        final scanned = await scanner.scanWithNativeScanner(
          source: ScannerSource.camera,
          maxPages: 1,
        );
        if (scanned.isNotEmpty) {
          acquired = scanned.first;
        }
      } else {
        final picked = await scanner.pickFromGallery(allowMultiple: false);
        if (picked.isNotEmpty) {
          acquired = await scanner.cropPage(
            picked.first,
            primaryColor: primaryColor,
            title: 'Crop $sideLabel',
            aspectRatio: const CropAspectRatio(ratioX: 85.6, ratioY: 53.98),
          );
        }
      }

      if (!mounted || acquired == null) return;
      setState(() {
        if (isFront) {
          _frontFile = acquired;
        } else {
          _backFile = acquired;
        }
      });
    } on CunningDocumentScannerException catch (e) {
      if (!mounted) return;
      if (await PermissionService.handleCameraError(context, e)) return;
      if (!mounted) return;
      _showMessage(e.message.isNotEmpty ? e.message : 'Scan failed.');
    } on PlatformException catch (e) {
      if (!mounted) return;
      if (await PermissionService.handleCameraError(context, e)) return;
      if (!mounted) return;
      _showMessage(e.message ?? 'Scanner unavailable on this device.');
    } catch (e) {
      if (!mounted) return;
      if (await PermissionService.handleCameraError(context, e)) return;
      if (!mounted) return;
      _showMessage('Failed to load $sideLabel: $e');
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  Future<void> _recropSide({required bool isFront}) async {
    final source = isFront ? _frontFile : _backFile;
    if (source == null) return;

    final scanner = ref.read(documentScannerServiceProvider);
    final primaryColor = Theme.of(context).colorScheme.primary;
    final sideLabel = isFront ? 'Front Side' : 'Back Side';

    try {
      final cropped = await scanner.cropPage(
        source,
        primaryColor: primaryColor,
        title: 'Adjust $sideLabel',
      );
      if (!mounted || cropped == null) return;
      setState(() {
        if (isFront) {
          _frontFile = cropped;
        } else {
          _backFile = cropped;
        }
      });
    } catch (e) {
      if (!mounted) return;
      _showMessage('Crop error: $e');
    }
  }

  void _openFullPdfPreview() {
    if (!_isReadyForPreview) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('A4 ID Card Preview')),
          body: PdfPreview(
            build: (_) => _generatePdfBytes(),
            initialPageFormat: PdfPageFormat.a4,
            canChangePageFormat: false,
            canChangeOrientation: false,
            canDebug: false,
            pdfFileName:
                '${AppFormatters.sanitizeFileName(_nameController.text)}.pdf',
          ),
        ),
      ),
    );
  }

  Future<void> _savePdfToHistory() async {
    if (!_isReadyForPreview) return;
    final rawTitle = _nameController.text.trim();
    final title = rawTitle.isEmpty ? _defaultFileName() : rawTitle;

    setState(() => _isBusy = true);
    try {
      final pdfBytes = await _generatePdfBytes();
      final fileService = ref.read(fileSaveServiceProvider);
      final HistoryRecord record = await fileService.saveBytes(
        bytes: pdfBytes,
        title: title,
        extension: 'pdf',
        toolName: 'ID Card Maker',
        subFolder: 'IDCards',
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
          title: const Text('ID Card PDF Saved'),
          content: Text(
            '${record.title}.pdf (${AppFormatters.formatBytes(record.sizeBytes)}) saved locally.',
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
      _showMessage('Failed to save PDF: $e');
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}

class _CardSideSlot extends StatelessWidget {
  const _CardSideSlot({
    required this.sideTitle,
    required this.buttonLabel,
    required this.file,
    required this.onCameraScan,
    required this.onGalleryPickCrop,
    required this.onRecrop,
    required this.onClear,
  });

  final String sideTitle;
  final String buttonLabel;
  final File? file;
  final VoidCallback onCameraScan;
  final VoidCallback onGalleryPickCrop;
  final VoidCallback? onRecrop;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  file != null
                      ? Icons.check_circle_rounded
                      : Icons.credit_card_rounded,
                  size: 20,
                  color: file != null ? AppColors.success : colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    buttonLabel,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (onRecrop != null)
                  IconButton(
                    tooltip: 'Crop $sideTitle',
                    onPressed: onRecrop,
                    icon: const Icon(Icons.crop_rounded, size: 20),
                  ),
                if (onClear != null)
                  IconButton(
                    tooltip: 'Remove $sideTitle',
                    onPressed: onClear,
                    icon: Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: colorScheme.error,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            if (file != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: AspectRatio(
                  aspectRatio: 1.586,
                  child: Image.file(
                    file!,
                    fit: BoxFit.contain,
                  ),
                ),
              )
            else
              Container(
                height: 112,
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: colorScheme.outlineVariant,
                    style: BorderStyle.solid,
                  ),
                ),
                child: Center(
                  child: Text(
                    'No $sideTitle selected',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: onCameraScan,
                    icon: const Icon(Icons.document_scanner_outlined, size: 18),
                    label: const Text('Scan'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onGalleryPickCrop,
                    icon: const Icon(Icons.photo_library_outlined, size: 18),
                    label: const Text('Gallery + Crop'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
