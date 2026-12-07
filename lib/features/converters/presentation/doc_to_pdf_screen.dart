import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:printing/printing.dart';

import '../../../core/services/file_save_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../home/providers/history_provider.dart';
import '../services/doc_to_pdf_service.dart';

/// Converts .txt, .md, or .csv files (or pasted text) into formatted multi-page PDFs.
class DocToPdfScreen extends ConsumerStatefulWidget {
  const DocToPdfScreen({super.key});

  @override
  ConsumerState<DocToPdfScreen> createState() => _DocToPdfScreenState();
}

class _DocToPdfScreenState extends ConsumerState<DocToPdfScreen> {
  DocInputFormat _format = DocInputFormat.txt;
  double _fontSize = 11.0;
  bool _landscapeCsv = false;
  bool _isBusy = false;

  late final TextEditingController _titleController;
  final TextEditingController _contentController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: _defaultTitle());
  }

  @override
  void dispose() {
    _titleController.dispose();
    _contentController.dispose();
    super.dispose();
  }

  String _defaultTitle() {
    final now = DateTime.now();
    return 'Doc_${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      bottomNavigationBar: const AdBannerFooter(),
      appBar: AppBar(
        title: const Text('Text / CSV / MD to PDF'),
        actions: [
          IconButton(
            tooltip: 'Pick .txt, .md, or .csv file',
            onPressed: _isBusy ? null : _pickDocumentFile,
            icon: const Icon(Icons.folder_open_rounded),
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
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: _isBusy ? null : _pickDocumentFile,
                          icon: const Icon(Icons.upload_file_rounded, size: 18),
                          label: const Text('Pick .txt / .md / .csv'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        onPressed: _loadSampleContent,
                        icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                        label: const Text('Sample'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _titleController,
                    decoration: const InputDecoration(
                      labelText: 'Output PDF Title',
                      prefixIcon: Icon(Icons.title_rounded),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Input Format',
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<DocInputFormat>(
                      segments: const [
                        ButtonSegment(
                          value: DocInputFormat.txt,
                          label: Text('Text'),
                        ),
                        ButtonSegment(
                          value: DocInputFormat.markdown,
                          label: Text('Markdown'),
                        ),
                        ButtonSegment(
                          value: DocInputFormat.csv,
                          label: Text('CSV Table'),
                        ),
                      ],
                      selected: <DocInputFormat>{_format},
                      onSelectionChanged: (sel) =>
                          setState(() => _format = sel.first),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Font Size: ${_fontSize.toStringAsFixed(0)} pt',
                                style: theme.textTheme.labelLarge,
                              ),
                              Wrap(
                                spacing: 6,
                                children: [
                                  for (final size in <double>[10, 11, 13])
                                    ChoiceChip(
                                      label: Text('${size.toInt()}pt'),
                                      selected: _fontSize == size,
                                      onSelected: (_) =>
                                          setState(() => _fontSize = size),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                ],
                              ),
                            ],
                          ),
                          if (_format == DocInputFormat.csv)
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Force Landscape A4 for Table'),
                              value: _landscapeCsv,
                              onChanged: (val) =>
                                  setState(() => _landscapeCsv = val),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _contentController,
                    maxLines: 11,
                    minLines: 7,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 13,
                    ),
                    decoration: InputDecoration(
                      labelText: 'Content (${_format.label})',
                      alignLabelWithHint: true,
                      hintText: _hintForFormat(_format),
                      suffixIcon: _contentController.text.isNotEmpty
                          ? IconButton(
                              tooltip: 'Clear text',
                              onPressed: () {
                                _contentController.clear();
                                setState(() {});
                              },
                              icon: const Icon(Icons.close_rounded),
                            )
                          : null,
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _isBusy ? null : _previewPdf,
                          icon: const Icon(Icons.visibility_outlined, size: 18),
                          label: const Text('Preview PDF'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: FilledButton.icon(
                          onPressed: _isBusy ? null : _generateAndSave,
                          icon: const Icon(
                            Icons.picture_as_pdf_rounded,
                            size: 18,
                          ),
                          label: const Text('Convert & Save PDF'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'All parsing and PDF rendering happens 100% locally on-device.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                ],
              ),
            ),
            if (_isBusy)
              Container(
                color: Colors.black.withValues(alpha: 0.4),
                child: const Center(child: CircularProgressIndicator()),
              ),
          ],
        ),
      ),
    );
  }

  String _hintForFormat(DocInputFormat format) {
    return switch (format) {
      DocInputFormat.txt => 'Paste or type plain text paragraphs here...',
      DocInputFormat.markdown =>
        '# Heading\n\n- **Bold** item\n- `code` item\n\n> Quote',
      DocInputFormat.csv =>
        'Name,Role,Department\nAlice,Engineer,Offline Ops\nBob,Designer,Mobile',
    };
  }

  void _loadSampleContent() {
    setState(() {
      _contentController.text = switch (_format) {
        DocInputFormat.txt =>
          'DocForge Offline Report\n\nAll files processed in this workspace remain strictly on your device with zero cloud uploads.\n\nSection 1: Overview\nPlain text documents automatically wrap and paginate into A4 pages.',
        DocInputFormat.markdown =>
          '# Project Summary\n\n**DocForge Offline** converts Markdown notes into clean PDFs.\n\n## Key Highlights\n- 100% on-device processing\n- Supports **bold**, *italic*, and `inline code`\n- Supports headings, lists, quotes, and tables\n\n> Privacy first: zero internet calls.\n\n| Module | Status |\n|---|---|\n| Scanner | Ready |\n| Converters | Ready |',
        DocInputFormat.csv =>
          'Item,Category,Quantity,Unit Price,Notes\nScanner Paper,Office,12,\$4.50,A4 80gsm\nThermal Labels,Shipping,50,\$12.00,"Waterproof, matte"\nBinding Combs,Print,30,\$6.25,12mm black',
      };
    });
  }

  Future<void> _pickDocumentFile() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['txt', 'md', 'markdown', 'csv'],
    );
    if (!mounted || result == null || result.files.isEmpty) return;

    final picked = result.files.single;
    final path = picked.path;
    if (path == null) return;

    try {
      final content = await File(path).readAsString();
      if (!mounted) return;
      final ext = p.extension(path);
      final base = p.basenameWithoutExtension(path);
      setState(() {
        _format = DocInputFormat.fromExtension(ext);
        _contentController.text = content;
        if (base.isNotEmpty) {
          _titleController.text = base;
        }
      });
    } catch (e) {
      if (!mounted) return;
      _showSnack('Failed to read file as UTF-8 text: $e');
    }
  }

  Future<Uint8List> _buildPdfBytes() {
    return ref
        .read(docToPdfServiceProvider)
        .buildPdf(
          content: _contentController.text,
          format: _format,
          title: _titleController.text,
          fontSize: _fontSize,
          landscapeCsv: _landscapeCsv,
        );
  }

  Future<void> _previewPdf() async {
    if (_contentController.text.trim().isEmpty) {
      _showSnack('Please pick a file or enter content first.');
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('PDF Preview')),
          body: PdfPreview(
            build: (_) => _buildPdfBytes(),
            canChangePageFormat: false,
            canChangeOrientation: false,
            canDebug: false,
          ),
        ),
      ),
    );
  }

  Future<void> _generateAndSave() async {
    if (_contentController.text.trim().isEmpty) {
      _showSnack('Please pick a file or enter content first.');
      return;
    }

    final rawTitle = _titleController.text.trim();
    final title = rawTitle.isEmpty ? _defaultTitle() : rawTitle;

    setState(() => _isBusy = true);
    try {
      final bytes = await _buildPdfBytes();
      final fileService = ref.read(fileSaveServiceProvider);
      final record = await fileService.saveBytes(
        bytes: bytes,
        title: title,
        extension: 'pdf',
        toolName: 'Doc to PDF',
        subFolder: 'DocToPDF',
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
          title: const Text('PDF Saved'),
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
      _showSnack('Conversion failed: $e');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}
