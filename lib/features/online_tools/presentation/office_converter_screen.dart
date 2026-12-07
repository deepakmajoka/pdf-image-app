import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/database/history_db.dart';
import '../../../core/services/file_save_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/network_guard.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/progress_overlay.dart';
import '../../home/providers/history_provider.dart';
import '../services/office_converter_service.dart';

/// Online Universal Document Converter (DOCX / XLSX / PPTX <-> PDF) using a
/// configurable Gotenberg / CloudConvert / custom REST endpoint.
class OfficeConverterScreen extends ConsumerStatefulWidget {
  const OfficeConverterScreen({
    super.key,
    this.internetChecker,
    this.checkInternetOnOpen = true,
  });

  final Future<bool> Function()? internetChecker;
  final bool checkInternetOnOpen;

  @override
  ConsumerState<OfficeConverterScreen> createState() =>
      _OfficeConverterScreenState();
}

class _OfficeConverterScreenState extends ConsumerState<OfficeConverterScreen> {
  final TextEditingController _endpointController = TextEditingController();
  final TextEditingController _apiKeyController = TextEditingController();
  final TextEditingController _outputNameController = TextEditingController();

  OfficeConvertDirection _direction = OfficeConvertDirection.officeToPdf;
  OfficeConvertBackend _backend = OfficeConvertBackend.gotenberg;
  bool _showApiConfig = true;

  File? _selectedFile;
  int _selectedSizeBytes = 0;

  bool _isBusy = false;
  String _busyMessage = 'Uploading and converting Office document...';

  Uint8List? _convertedBytes;
  HistoryRecord? _savedRecord;

  @override
  void initState() {
    super.initState();
    _loadSavedConfig();
    if (widget.checkInternetOnOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        requireInternet(
          context,
          featureName: 'Office Document Converter (DOCX/XLSX/PPTX)',
          checkInternet: widget.internetChecker,
        );
      });
    }
  }

  Future<void> _loadSavedConfig() async {
    try {
      final cfg = await ref.read(officeConverterServiceProvider).loadConfig();
      if (!mounted) return;
      setState(() {
        _backend = cfg.backend;
        _endpointController.text = cfg.baseUrl;
        _apiKeyController.text = cfg.apiKey;
        if (cfg.baseUrl.isNotEmpty) {
          _showApiConfig = false;
        }
      });
    } catch (_) {
      // Safe fallback in headless tests without SQLite setup.
    }
  }

  @override
  void dispose() {
    _endpointController.dispose();
    _apiKeyController.dispose();
    _outputNameController.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    try {
      final res = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: _direction.allowedExtensions,
      );
      final path = res?.files.single.path;
      if (path == null || !mounted) return;

      final file = File(path);
      final len = await file.length();
      if (!mounted) return;
      _outputNameController.text =
          '${p.basenameWithoutExtension(path)}_converted';
      setState(() {
        _selectedFile = file;
        _selectedSizeBytes = len;
        _convertedBytes = null;
        _savedRecord = null;
      });
    } catch (error) {
      if (mounted) _showSnack('Could not pick document: $error', isError: true);
    }
  }

  Future<void> _convert() async {
    final file = _selectedFile;
    if (file == null) return;

    final online = await requireInternet(
      context,
      featureName: 'Office Document Converter (DOCX/XLSX/PPTX)',
      checkInternet: widget.internetChecker,
    );
    if (!online || !mounted) return;

    final cfg = OfficeConverterConfig(
      backend: _backend,
      baseUrl: _endpointController.text,
      apiKey: _apiKeyController.text,
    );

    setState(() {
      _isBusy = true;
      _busyMessage =
          'Converting ${p.basename(file.path)} via ${_backend.name}...';
      _convertedBytes = null;
      _savedRecord = null;
    });

    try {
      final service = ref.read(officeConverterServiceProvider);
      await service.saveConfig(cfg);

      final bytes = await file.readAsBytes();
      final resultBytes = await service.convertDocument(
        fileBytes: bytes,
        fileName: p.basename(file.path),
        direction: _direction,
        config: cfg,
      );

      final title = _outputNameController.text.trim().isEmpty
          ? 'converted_${DateTime.now().millisecondsSinceEpoch}'
          : _outputNameController.text.trim();

      final record = await ref
          .read(fileSaveServiceProvider)
          .saveBytes(
            bytes: resultBytes,
            title: title,
            extension: _direction.outputExtension,
            toolName: 'Office Converter (Online)',
            subFolder: 'OfficeConverted',
          );

      ref.invalidate(historyListProvider);
      ref.invalidate(totalStorageBytesProvider);

      if (!mounted) return;
      setState(() {
        _convertedBytes = resultBytes;
        _savedRecord = record;
      });
      _showSnack(
        'Converted & saved ${record.title}.${record.fileType} (${AppFormatters.formatBytes(resultBytes.length)})',
      );
    } catch (error) {
      if (mounted) _showSnack('Conversion failed: $error', isError: true);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _saveToDownloads() async {
    final bytes = _convertedBytes;
    if (bytes == null) return;
    final title = _outputNameController.text.trim().isEmpty
        ? 'office_converted'
        : _outputNameController.text.trim();
    final res = await ref
        .read(fileSaveServiceProvider)
        .saveToDownloadsOrFiles(
          bytes: bytes,
          fileName:
              '${AppFormatters.sanitizeFileName(title)}.${_direction.outputExtension}',
        );
    if (!mounted) return;
    _showSnack(
      res.message ?? (res.success ? 'Exported.' : 'Cancelled.'),
      isError: !res.success && res.message != null,
    );
  }

  Future<void> _shareOutput() async {
    if (_savedRecord != null) {
      await ref.read(fileSaveServiceProvider).shareFile(_savedRecord!);
      return;
    }
    final bytes = _convertedBytes;
    if (bytes == null) return;
    final tempDir = await getTemporaryDirectory();
    final file = File(
      p.join(
        tempDir.path,
        'office_${DateTime.now().millisecondsSinceEpoch}.${_direction.outputExtension}',
      ),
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

    return Stack(
      children: [
        Scaffold(
          bottomNavigationBar: const AdBannerFooter(),
          appBar: AppBar(
            title: const Text('Office ↔ PDF Converter'),
            actions: [
              IconButton(
                tooltip: 'API Endpoint Config',
                onPressed: () =>
                    setState(() => _showApiConfig = !_showApiConfig),
                icon: const Icon(Icons.api_rounded),
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
            children: [
              // Transparent explanation banner
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.primaryContainer.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.cloud_done_rounded, color: scheme.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Internet is required for complex Office formatting (tables, charts, Excel grids & PowerPoint slides). Connects cleanly to your Gotenberg, CloudConvert, or custom conversion backend.',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              if (_showApiConfig) ...[
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Conversion Backend Configuration',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 10),
                        DropdownButtonFormField<OfficeConvertBackend>(
                          initialValue: _backend,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Backend Service',
                            isDense: true,
                          ),
                          selectedItemBuilder: (context) => [
                            for (final b in OfficeConvertBackend.values)
                              Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  b.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          items: [
                            for (final b in OfficeConvertBackend.values)
                              DropdownMenuItem(
                                value: b,
                                child: Text(
                                  b.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (v) {
                            if (v == null) return;
                            setState(() => _backend = v);
                          },
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _endpointController,
                          keyboardType: TextInputType.url,
                          decoration: InputDecoration(
                            labelText: 'API Endpoint / Base URL',
                            hintText: _backend.defaultUrl,
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _apiKeyController,
                          obscureText: true,
                          decoration: const InputDecoration(
                            labelText: 'API Key / Bearer Token (Optional)',
                            isDense: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],

              SegmentedButton<OfficeConvertDirection>(
                segments: [
                  for (final d in OfficeConvertDirection.values)
                    ButtonSegment(value: d, label: Text(d.label)),
                ],
                selected: {_direction},
                onSelectionChanged: (sel) {
                  setState(() {
                    _direction = sel.first;
                    _selectedFile = null;
                    _convertedBytes = null;
                    _savedRecord = null;
                  });
                },
              ),
              const SizedBox(height: 12),

              FilledButton.tonalIcon(
                onPressed: _isBusy ? null : _pickFile,
                icon: const Icon(Icons.upload_file_rounded),
                label: Text(
                  _direction == OfficeConvertDirection.officeToPdf
                      ? 'Pick DOCX / XLSX / PPTX File'
                      : 'Pick PDF File',
                ),
              ),
              const SizedBox(height: 14),

              if (_selectedFile == null)
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 230),
                  child: Card(
                    child: EmptyStateView(
                      icon: Icons.swap_horiz_rounded,
                      badgeIcon: Icons.cloud_upload_rounded,
                      accentColor: AppColors.indigoPrimary,
                      title: 'Universal Office ↔ PDF',
                      subtitle:
                          'Configure your Gotenberg, CloudConvert, or REST conversion URL above, then pick a Word, Excel, PowerPoint, or PDF file.',
                      actionLabel: 'Pick File',
                      actionIcon: Icons.folder_open_rounded,
                      onAction: _pickFile,
                    ),
                  ),
                )
              else ...[
                Card(
                  child: ListTile(
                    leading: Icon(
                      Icons.insert_drive_file_rounded,
                      color: scheme.primary,
                    ),
                    title: Text(
                      p.basename(_selectedFile!.path),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '${AppFormatters.formatBytes(_selectedSizeBytes)} → .${_direction.outputExtension.toUpperCase()}',
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _outputNameController,
                  decoration: InputDecoration(
                    labelText: 'Output File Name',
                    suffixText: '.${_direction.outputExtension}',
                    prefixIcon: const Icon(Icons.edit_rounded),
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: _isBusy ? null : _convert,
                  icon: const Icon(Icons.bolt_rounded),
                  label: Text(
                    'Convert to .${_direction.outputExtension.toUpperCase()}',
                  ),
                ),
                if (_convertedBytes != null) ...[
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
                          onPressed: _shareOutput,
                          icon: const Icon(Icons.share_rounded),
                          label: const Text('Share'),
                        ),
                      ),
                    ],
                  ),
                ],
                if (_savedRecord != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: scheme.secondaryContainer.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      'Saved to History: ${_savedRecord!.title}.${_savedRecord!.fileType}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
        if (_isBusy) ProgressOverlay(message: _busyMessage),
      ],
    );
  }
}
