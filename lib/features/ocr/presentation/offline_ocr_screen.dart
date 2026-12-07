import 'dart:convert';
import 'dart:io';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import '../../../core/router/app_routes.dart';
import '../../../core/services/file_save_service.dart';
import '../../../core/services/permission_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../converters/services/doc_to_pdf_service.dart';
import '../../home/providers/history_provider.dart';
import '../services/offline_ocr_service.dart';

/// Offline OCR screen using ML Kit on-device text recognition.
class OfflineOcrScreen extends ConsumerStatefulWidget {
  const OfflineOcrScreen({super.key});

  @override
  ConsumerState<OfflineOcrScreen> createState() => _OfflineOcrScreenState();
}

class _OfflineOcrScreenState extends ConsumerState<OfflineOcrScreen> {
  File? _imageFile;
  TextRecognitionScript _script = TextRecognitionScript.latin;
  int _blockCount = 0;
  int _lineCount = 0;
  bool _hasExtracted = false;
  bool _isBusy = false;
  String? _busyMessage;

  final TextEditingController _textController = TextEditingController();
  late final TextEditingController _titleController;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: _defaultTitle());
  }

  @override
  void dispose() {
    _textController.dispose();
    _titleController.dispose();
    super.dispose();
  }

  String _defaultTitle() {
    final now = DateTime.now();
    return 'OCR_${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      bottomNavigationBar: const AdBannerFooter(),
      appBar: AppBar(
        title: const Text('Offline OCR (Image → Text)'),
        actions: [
          if (_textController.text.isNotEmpty)
            IconButton(
              tooltip: 'Copy text',
              onPressed: _copyToClipboard,
              icon: const Icon(Icons.copy_rounded),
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
                  // Acquisition card
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: AppColors.scannerEmerald.withValues(
                                    alpha: 0.14,
                                  ),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: const Icon(
                                  Icons.text_snippet_rounded,
                                  color: AppColors.scannerEmerald,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'On-Device Text Recognition',
                                      style: theme.textTheme.titleSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                    Text(
                                      '100% offline ML Kit OCR • Zero uploads',
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: colorScheme.onSurface
                                                .withValues(alpha: 0.65),
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          DropdownButtonFormField<TextRecognitionScript>(
                            initialValue: _script,
                            decoration: const InputDecoration(
                              labelText: 'Recognition Script',
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: TextRecognitionScript.latin,
                                child: Text('Latin (English & European)'),
                              ),
                              DropdownMenuItem(
                                value: TextRecognitionScript.devanagiri,
                                child: Text('Devanagari (Hindi / Marathi)'),
                              ),
                              DropdownMenuItem(
                                value: TextRecognitionScript.chinese,
                                child: Text('Chinese'),
                              ),
                              DropdownMenuItem(
                                value: TextRecognitionScript.japanese,
                                child: Text('Japanese'),
                              ),
                              DropdownMenuItem(
                                value: TextRecognitionScript.korean,
                                child: Text('Korean'),
                              ),
                            ],
                            onChanged: (val) {
                              if (val == null) return;
                              setState(() => _script = val);
                              if (_imageFile != null) {
                                _runOcr(_imageFile!);
                              }
                            },
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: FilledButton.icon(
                                  onPressed: _isBusy ? null : _scanImage,
                                  icon: const Icon(
                                    Icons.document_scanner_outlined,
                                    size: 18,
                                  ),
                                  label: const Text('Scan'),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: _isBusy ? null : _pickGallery,
                                  icon: const Icon(
                                    Icons.photo_library_outlined,
                                    size: 18,
                                  ),
                                  label: const Text('Gallery'),
                                ),
                              ),
                              const SizedBox(width: 8),
                              OutlinedButton(
                                onPressed: _isBusy ? null : _captureCamera,
                                child: const Icon(
                                  Icons.camera_alt_outlined,
                                  size: 18,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),

                  if (_imageFile != null) ...[
                    const SizedBox(height: 14),
                    Card(
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                            height: 170,
                            child: Image.file(_imageFile!, fit: BoxFit.contain),
                          ),
                          if (_hasExtracted)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              color: colorScheme.surfaceContainerLow,
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    '$_blockCount blocks • $_lineCount lines • ${_textController.text.length} chars',
                                    style: theme.textTheme.bodySmall,
                                  ),
                                  TextButton.icon(
                                    onPressed: () => _runOcr(_imageFile!),
                                    icon: const Icon(
                                      Icons.refresh_rounded,
                                      size: 16,
                                    ),
                                    label: const Text('Re-scan'),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 14),
                  TextField(
                    controller: _textController,
                    maxLines: 11,
                    minLines: 7,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: 'Extracted Text (Editable)',
                      alignLabelWithHint: true,
                      hintText:
                          'Scan or pick an image to extract text offline, or edit here...',
                      suffixIcon: _textController.text.isNotEmpty
                          ? IconButton(
                              tooltip: 'Clear text',
                              onPressed: () {
                                _textController.clear();
                                setState(() {});
                              },
                              icon: const Icon(Icons.close_rounded),
                            )
                          : null,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _titleController,
                    decoration: const InputDecoration(
                      labelText: 'Export File Name',
                      prefixIcon: Icon(Icons.drive_file_rename_outline),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _textController.text.trim().isEmpty
                              ? null
                              : _copyToClipboard,
                          icon: const Icon(Icons.copy_rounded, size: 18),
                          label: const Text('Copy'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed:
                              _isBusy || _textController.text.trim().isEmpty
                              ? null
                              : _exportTxt,
                          icon: const Icon(Icons.description_outlined, size: 18),
                          label: const Text('Save .TXT'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed:
                              _isBusy || _textController.text.trim().isEmpty
                              ? null
                              : _exportPdf,
                          icon: const Icon(
                            Icons.picture_as_pdf_rounded,
                            size: 18,
                          ),
                          label: const Text('Save .PDF'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: _isBusy || _textController.text.trim().isEmpty
                        ? null
                        : () {
                            Navigator.of(context).pushNamed(
                              AppRoutes.ocrTranslator,
                              arguments: _textController.text.trim(),
                            );
                          },
                    icon: const Icon(Icons.translate_rounded, size: 18),
                    label: const Text('Translate Text (Hindi / Regional • Online)'),
                  ),
                ],
              ),
            ),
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
                            _busyMessage ?? 'Recognizing text offline...',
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

  Future<void> _scanImage() async {
    final allowed = await PermissionService.ensureCameraPermission(context);
    if (!allowed || !mounted) return;
    try {
      final file = await ref
          .read(offlineOcrServiceProvider)
          .scanDocumentForOcr();
      if (!mounted || file == null) return;
      await _runOcr(file);
    } on CunningDocumentScannerException catch (e) {
      if (!mounted) return;
      if (await PermissionService.handleCameraError(context, e)) return;
      if (!mounted) return;
      _showSnack(e.message.isNotEmpty ? e.message : 'Scan failed.');
    } catch (e) {
      if (!mounted) return;
      if (await PermissionService.handleCameraError(context, e)) return;
      if (!mounted) return;
      _showSnack('Scanner error: $e');
    }
  }

  Future<void> _pickGallery() async {
    final allowed = await PermissionService.ensurePhotosReadPermission(context);
    if (!allowed || !mounted) return;
    try {
      final file = await ref.read(offlineOcrServiceProvider).pickFromGallery();
      if (!mounted || file == null) return;
      await _runOcr(file);
    } catch (e) {
      if (!mounted) return;
      _showSnack('Failed to pick image: $e');
    }
  }

  Future<void> _captureCamera() async {
    final allowed = await PermissionService.ensureCameraPermission(context);
    if (!allowed || !mounted) return;
    try {
      final file = await ref
          .read(offlineOcrServiceProvider)
          .captureFromCamera();
      if (!mounted || file == null) return;
      await _runOcr(file);
    } catch (e) {
      if (!mounted) return;
      _showSnack('Camera error: $e');
    }
  }

  Future<void> _runOcr(File file) async {
    setState(() {
      _imageFile = file;
      _isBusy = true;
      _busyMessage = 'Extracting text offline via ML Kit...';
    });

    try {
      final result = await ref
          .read(offlineOcrServiceProvider)
          .extractText(file, script: _script);
      if (!mounted) return;
      setState(() {
        _textController.text = result.text;
        _blockCount = result.blockCount;
        _lineCount = result.lineCount;
        _hasExtracted = true;
      });
      if (result.text.trim().isEmpty) {
        _showSnack('No readable text detected in this image.');
      }
    } catch (e) {
      if (!mounted) return;
      _showSnack('OCR failed: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
        });
      }
    }
  }

  Future<void> _copyToClipboard() async {
    final text = _textController.text;
    if (text.trim().isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    _showSnack('Copied ${text.length} characters to clipboard.');
  }

  Future<void> _exportTxt() async {
    final text = _textController.text;
    if (text.trim().isEmpty) return;
    final title = _titleController.text.trim().isEmpty
        ? _defaultTitle()
        : _titleController.text.trim();

    setState(() {
      _isBusy = true;
      _busyMessage = 'Saving .txt file...';
    });

    try {
      final fileService = ref.read(fileSaveServiceProvider);
      final record = await fileService.saveBytes(
        bytes: Uint8List.fromList(utf8.encode(text)),
        title: title,
        extension: 'txt',
        toolName: 'Offline OCR',
        subFolder: 'OCR',
      );
      await ref.read(historyListProvider.notifier).refresh();
      if (!mounted) return;
      await _showSavedDialog(record, fileService);
    } catch (e) {
      if (!mounted) return;
      _showSnack('Export failed: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
        });
      }
    }
  }

  Future<void> _exportPdf() async {
    final text = _textController.text;
    if (text.trim().isEmpty) return;
    final title = _titleController.text.trim().isEmpty
        ? _defaultTitle()
        : _titleController.text.trim();

    setState(() {
      _isBusy = true;
      _busyMessage = 'Generating PDF...';
    });

    try {
      final pdfBytes = await ref
          .read(docToPdfServiceProvider)
          .buildPdf(
            content: text,
            format: DocInputFormat.txt,
            title: title,
          );
      final fileService = ref.read(fileSaveServiceProvider);
      final record = await fileService.saveBytes(
        bytes: pdfBytes,
        title: title,
        extension: 'pdf',
        toolName: 'Offline OCR',
        subFolder: 'OCR',
      );
      await ref.read(historyListProvider.notifier).refresh();
      if (!mounted) return;
      await _showSavedDialog(record, fileService);
    } catch (e) {
      if (!mounted) return;
      _showSnack('PDF export failed: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
        });
      }
    }
  }

  Future<void> _showSavedDialog(
    dynamic record,
    FileSaveService fileService,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(
          Icons.check_circle_rounded,
          color: AppColors.success,
          size: 40,
        ),
        title: const Text('OCR Output Saved'),
        content: Text(
          '${record.title}.${record.fileType} (${AppFormatters.formatBytes(record.sizeBytes as int)}) saved locally.',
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
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}
