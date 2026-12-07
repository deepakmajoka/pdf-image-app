import 'dart:io';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/database/history_db.dart';
import '../../../core/services/file_save_service.dart';
import '../../../core/services/permission_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../../core/widgets/progress_overlay.dart';
import '../../home/providers/history_provider.dart';
import '../services/searchable_pdf_service.dart';

/// Builds a multi-page Searchable PDF by drawing each scanned page over an
/// invisible ML Kit OCR text layer (`PdfColor(0, 0, 0, 0)`).
class SearchablePdfScreen extends ConsumerStatefulWidget {
  const SearchablePdfScreen({super.key});

  @override
  ConsumerState<SearchablePdfScreen> createState() =>
      _SearchablePdfScreenState();
}

class _SearchablePdfScreenState extends ConsumerState<SearchablePdfScreen> {
  final ImagePicker _picker = ImagePicker();
  final List<File> _pages = <File>[];
  final TextEditingController _titleController = TextEditingController();

  TextRecognitionScript _script = TextRecognitionScript.latin;
  SearchablePageLayout _layout = SearchablePageLayout.fitToImage;

  bool _isBusy = false;
  String _busyMessage = 'Preparing...';
  int? _progressCurrent;
  int? _progressTotal;

  SearchablePdfResult? _lastResult;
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
    return 'SearchablePDF_${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      bottomNavigationBar: const AdBannerFooter(),
      appBar: AppBar(title: const Text('Searchable PDF Maker')),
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
                                Icons.manage_search_rounded,
                                color: AppColors.indigoPrimary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Add Scans or Document Photos',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Runs 100% offline ML Kit OCR and places transparent selectable text under each scan so Ctrl+F & Copy work in any PDF reader.',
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
                                onPressed: _isBusy ? null : _scanWithScanner,
                                icon: const Icon(
                                  Icons.document_scanner_rounded,
                                ),
                                label: const Text('Scan Pages'),
                              ),
                              OutlinedButton.icon(
                                onPressed: _isBusy ? null : _pickFromGallery,
                                icon: const Icon(Icons.photo_library_outlined),
                                label: const Text('Gallery'),
                              ),
                              OutlinedButton.icon(
                                onPressed: _isBusy ? null : _captureCamera,
                                icon: const Icon(Icons.photo_camera_outlined),
                                label: const Text('Camera'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'OCR & Page Settings',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _titleController,
                            decoration: const InputDecoration(
                              labelText: 'Output PDF Name',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Recognition Script',
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            children: [
                              ChoiceChip(
                                label: const Text('Latin / English'),
                                selected: _script == TextRecognitionScript.latin,
                                onSelected: (_) => setState(
                                  () => _script = TextRecognitionScript.latin,
                                ),
                              ),
                              ChoiceChip(
                                label: const Text('Devanagari / Hindi'),
                                selected:
                                    _script == TextRecognitionScript.devanagiri,
                                onSelected: (_) => setState(
                                  () => _script =
                                      TextRecognitionScript.devanagiri,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'PDF Page Sizing',
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          SegmentedButton<SearchablePageLayout>(
                            segments: SearchablePageLayout.values
                                .map(
                                  (m) => ButtonSegment(
                                    value: m,
                                    label: Text(m.label),
                                  ),
                                )
                                .toList(growable: false),
                            selected: <SearchablePageLayout>{_layout},
                            onSelectionChanged: (sel) =>
                                setState(() => _layout = sel.first),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_pages.isNotEmpty) ...[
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
                                    'Queued Pages (${_pages.length})',
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                TextButton(
                                  onPressed: _isBusy
                                      ? null
                                      : () => setState(() {
                                          _pages.clear();
                                          _lastResult = null;
                                          _savedRecord = null;
                                        }),
                                  child: const Text('Clear'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            ReorderableListView.builder(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              itemCount: _pages.length,
                              onReorder: (oldIndex, newIndex) {
                                setState(() {
                                  if (newIndex > oldIndex) newIndex--;
                                  final item = _pages.removeAt(oldIndex);
                                  _pages.insert(newIndex, item);
                                });
                              },
                              itemBuilder: (context, index) {
                                final file = _pages[index];
                                return ListTile(
                                  key: ValueKey('${file.path}_$index'),
                                  contentPadding: EdgeInsets.zero,
                                  leading: ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: Image.file(
                                      file,
                                      width: 44,
                                      height: 54,
                                      fit: BoxFit.cover,
                                    ),
                                  ),
                                  title: Text('Page ${index + 1}'),
                                  subtitle: const Text('Drag to reorder'),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        icon: const Icon(
                                          Icons.delete_outline_rounded,
                                        ),
                                        onPressed: _isBusy
                                            ? null
                                            : () => setState(
                                                () => _pages.removeAt(index),
                                              ),
                                      ),
                                      const Icon(Icons.drag_handle_rounded),
                                    ],
                                  ),
                                );
                              },
                            ),
                            const SizedBox(height: 12),
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton.icon(
                                onPressed: _isBusy ? null : _buildAndSavePdf,
                                icon: const Icon(
                                  Icons.picture_as_pdf_rounded,
                                ),
                                label: const Text(
                                  'Run OCR & Build Searchable PDF',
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
                                    'Searchable PDF Saved (${AppFormatters.formatBytes(_savedRecord!.sizeBytes)})',
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Embedded ${_lastResult!.totalLinesEmbedded} searchable OCR lines across ${_lastResult!.pageCount} page(s).',
                              style: theme.textTheme.bodySmall,
                            ),
                            if (_lastResult!.extractedPreviewText.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: colorScheme.surface,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: colorScheme.outlineVariant,
                                  ),
                                ),
                                child: Text(
                                  _lastResult!.extractedPreviewText,
                                  maxLines: 5,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                            ],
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
                                if (_lastResult!.extractedPreviewText.isNotEmpty)
                                  TextButton.icon(
                                    onPressed: () {
                                      Clipboard.setData(
                                        ClipboardData(
                                          text:
                                              _lastResult!.extractedPreviewText,
                                        ),
                                      );
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                            'Extracted text copied to clipboard.',
                                          ),
                                        ),
                                      );
                                    },
                                    icon: const Icon(Icons.copy_rounded),
                                    label: const Text('Copy Text'),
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

  Future<void> _scanWithScanner() async {
    final granted = await PermissionService.ensureCameraPermission(context);
    if (!granted || !mounted) return;
    try {
      final scanned = await CunningDocumentScanner.scanDocuments(
        noOfPages: 25,
        scannerSource: ScannerSource.cameraAndGallery,
        output: ScanOutput.images,
        androidScannerMode: AndroidScannerMode.full,
      );
      if (scanned == null || scanned.images.isEmpty) return;
      setState(() {
        _pages.addAll(scanned.images.map(File.new));
        _lastResult = null;
        _savedRecord = null;
      });
    } catch (e) {
      if (!mounted) return;
      final handled = await PermissionService.handleCameraError(context, e);
      if (!handled && mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Scan failed: $e')));
      }
    }
  }

  Future<void> _pickFromGallery() async {
    final granted = await PermissionService.ensurePhotosReadPermission(context);
    if (!granted || !mounted) return;
    final picked = await _picker.pickMultiImage(imageQuality: 95);
    if (picked.isEmpty) return;
    setState(() {
      _pages.addAll(picked.map((x) => File(x.path)));
      _lastResult = null;
      _savedRecord = null;
    });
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
        _pages.add(File(picked.path));
        _lastResult = null;
        _savedRecord = null;
      });
    } catch (e) {
      if (!mounted) return;
      await PermissionService.handleCameraError(context, e);
    }
  }

  Future<void> _buildAndSavePdf() async {
    setState(() {
      _isBusy = true;
      _busyMessage = 'Preparing OCR pipeline...';
      _progressCurrent = 0;
      _progressTotal = _pages.length;
    });

    try {
      final result = await ref
          .read(searchablePdfServiceProvider)
          .createSearchablePdf(
            imageFiles: List<File>.from(_pages),
            script: _script,
            layout: _layout,
            onProgress: (current, total, message) {
              if (!mounted) return;
              setState(() {
                _progressCurrent = current;
                _progressTotal = total;
                _busyMessage = message;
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
            toolName: 'Searchable PDF Maker',
            subFolder: 'SearchablePDFs',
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
      ).showSnackBar(SnackBar(content: Text('Could not create PDF: $e')));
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
