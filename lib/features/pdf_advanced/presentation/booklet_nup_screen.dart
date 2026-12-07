import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/database/history_db.dart';
import '../../../core/services/file_save_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/pdf_error_helper.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/progress_overlay.dart';
import '../../home/providers/history_provider.dart';
import '../services/pdf_advanced_service.dart';

/// 2-in-1 & 4-in-1 Booklet Print Layout (N-Up A4 Sheet Generator).
class BookletNupScreen extends ConsumerStatefulWidget {
  const BookletNupScreen({super.key});

  @override
  ConsumerState<BookletNupScreen> createState() => _BookletNupScreenState();
}

class _BookletNupScreenState extends ConsumerState<BookletNupScreen> {
  final TextEditingController _nameController = TextEditingController();

  String? _pdfPath;
  int _sourcePageCount = 0;

  NUpLayoutMode _layout = NUpLayoutMode.twoInOne;
  bool _landscape = true;
  bool _drawBorders = true;

  bool _isProcessing = false;
  String _progressMessage = 'Preparing booklet sheets...';
  int? _progressCurrent;
  int? _progressTotal;

  Uint8List? _outputPdfBytes;
  HistoryRecord? _savedRecord;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  int get _estimatedOutputSheets {
    if (_sourcePageCount == 0) return 0;
    return (_sourcePageCount / _layout.pagesPerSheet).ceil();
  }

  Future<void> _pickPdf() async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
      );
      final path = result?.files.single.path;
      if (path == null || !mounted) return;

      final count = await ref.read(pdfAdvancedServiceProvider).getPageCount(path);
      if (!mounted) return;

      _nameController.text =
          '${p.basenameWithoutExtension(path)}_${_layout.pagesPerSheet}up';
      setState(() {
        _pdfPath = path;
        _sourcePageCount = count;
        _outputPdfBytes = null;
        _savedRecord = null;
      });
    } catch (error) {
      if (mounted) {
        _showSnack(PdfErrorHelper.friendlyMessage(error), isError: true);
      }
    }
  }

  Future<void> _generateNUp() async {
    final path = _pdfPath;
    if (path == null) return;

    setState(() {
      _isProcessing = true;
      _progressMessage = 'Rendering pages for ${_layout.label}...';
      _progressCurrent = 0;
      _progressTotal = _sourcePageCount;
      _savedRecord = null;
    });

    try {
      final title = _nameController.text.trim().isEmpty
          ? 'booklet_${_layout.pagesPerSheet}up'
          : _nameController.text.trim();

      final bytes = await ref
          .read(pdfAdvancedServiceProvider)
          .buildBookletNUpPdf(
            pdfPath: path,
            layout: _layout,
            drawBorders: _drawBorders,
            landscape: _landscape,
            title: title,
            onProgress: (current, total) {
              if (!mounted) return;
              setState(() {
                _progressCurrent = current;
                _progressTotal = total;
                _progressMessage = 'Laying out page $current of $total...';
              });
            },
          );

      final record = await ref
          .read(fileSaveServiceProvider)
          .saveBytes(
            bytes: bytes,
            title: title,
            extension: 'pdf',
            toolName: 'Booklet Print (${_layout.pagesPerSheet}-in-1)',
            subFolder: 'BookletPDFs',
          );

      ref.invalidate(historyListProvider);
      ref.invalidate(totalStorageBytesProvider);

      if (!mounted) return;
      setState(() {
        _outputPdfBytes = bytes;
        _savedRecord = record;
      });
      _showSnack(
        'Saved ${record.title}.pdf ($_estimatedOutputSheets A4 sheets • ${AppFormatters.formatBytes(bytes.length)})',
      );
    } catch (error) {
      if (mounted) {
        _showSnack(PdfErrorHelper.friendlyMessage(error), isError: true);
      }
    } finally {
      if (mounted) {
        setState(() {
          _isProcessing = false;
          _progressCurrent = null;
          _progressTotal = null;
        });
      }
    }
  }

  Future<void> _saveToDownloads() async {
    final bytes = _outputPdfBytes;
    if (bytes == null) return;
    final title = _nameController.text.trim().isEmpty
        ? 'booklet_pdf'
        : _nameController.text.trim();
    final res = await ref
        .read(fileSaveServiceProvider)
        .saveToDownloadsOrFiles(
          bytes: bytes,
          fileName: '${AppFormatters.sanitizeFileName(title)}.pdf',
        );
    if (!mounted) return;
    _showSnack(
      res.message ?? (res.success ? 'Exported.' : 'Export cancelled.'),
      isError: !res.success && res.message != null,
    );
  }

  Future<void> _sharePdf() async {
    if (_savedRecord != null) {
      await ref.read(fileSaveServiceProvider).shareFile(_savedRecord!);
      return;
    }
    final bytes = _outputPdfBytes;
    if (bytes == null) return;
    final tempDir = await getTemporaryDirectory();
    final file = File(
      p.join(
        tempDir.path,
        'booklet_${DateTime.now().millisecondsSinceEpoch}.pdf',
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
          appBar: AppBar(title: const Text('Booklet Print (2-in-1 / 4-in-1)')),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
            children: [
              FilledButton.icon(
                onPressed: _isProcessing ? null : _pickPdf,
                icon: const Icon(Icons.picture_as_pdf_rounded),
                label: Text(_pdfPath == null ? 'Pick Local PDF' : 'Change PDF'),
              ),
              const SizedBox(height: 14),

              if (_pdfPath == null)
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 280),
                  child: Card(
                    child: EmptyStateView(
                      icon: Icons.auto_stories_rounded,
                      badgeIcon: Icons.eco_rounded,
                      accentColor: AppColors.pdfRed,
                      title: 'Save Paper with N-Up Print Layout',
                      subtitle:
                          'Combine 2 or 4 PDF pages side-by-side onto every A4 sheet with crisp optional borders.',
                      actionLabel: 'Choose PDF',
                      actionIcon: Icons.folder_open_rounded,
                      onAction: _pickPdf,
                    ),
                  ),
                )
              else ...[
                // File info & paper saving estimate
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      children: [
                        Icon(Icons.description_rounded, color: scheme.primary),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                p.basename(_pdfPath!),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                '$_sourcePageCount source pages → $_estimatedOutputSheets A4 sheets (${_layout.label})',
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                // Layout selector
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Pages Per A4 Sheet',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 10),
                        SegmentedButton<NUpLayoutMode>(
                          segments: [
                            for (final mode in NUpLayoutMode.values)
                              ButtonSegment(
                                value: mode,
                                label: Text(mode.label),
                              ),
                          ],
                          selected: {_layout},
                          onSelectionChanged: (sel) {
                            setState(() {
                              _layout = sel.first;
                              _landscape = _layout == NUpLayoutMode.twoInOne;
                              _outputPdfBytes = null;
                              _savedRecord = null;
                            });
                          },
                        ),
                        const SizedBox(height: 10),
                        SwitchListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: const Text('A4 Landscape Orientation'),
                          subtitle: Text(
                            _landscape
                                ? 'Best for side-by-side 2-in-1 notes & slides'
                                : 'Portrait A4 stacked / 2×2 sheet layout',
                          ),
                          value: _landscape,
                          onChanged: (v) => setState(() {
                            _landscape = v;
                            _outputPdfBytes = null;
                          }),
                        ),
                        SwitchListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Draw Thin Page Borders'),
                          subtitle: const Text(
                            'Separates each page cleanly with a light hairline box',
                          ),
                          value: _drawBorders,
                          onChanged: (v) => setState(() {
                            _drawBorders = v;
                            _outputPdfBytes = null;
                          }),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                TextField(
                  controller: _nameController,
                  decoration: const InputDecoration(
                    labelText: 'Output Booklet PDF Name',
                    prefixIcon: Icon(Icons.edit_rounded),
                  ),
                ),
                const SizedBox(height: 14),

                FilledButton.icon(
                  onPressed: _isProcessing ? null : _generateNUp,
                  icon: const Icon(Icons.grid_view_rounded),
                  label: Text(
                    'Generate ${_layout.pagesPerSheet}-in-1 Booklet PDF',
                  ),
                ),

                if (_outputPdfBytes != null) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => Printing.layoutPdf(
                            onLayout: (_) async => _outputPdfBytes!,
                          ),
                          icon: const Icon(Icons.print_rounded),
                          label: const Text('Print'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _saveToDownloads,
                          icon: const Icon(Icons.download_rounded),
                          label: const Text('Downloads'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _sharePdf,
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
                    child: Row(
                      children: [
                        Icon(Icons.check_circle_rounded, color: scheme.primary),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Saved to History: ${_savedRecord!.title}.pdf',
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
        if (_isProcessing)
          ProgressOverlay(
            message: _progressMessage,
            current: _progressCurrent,
            total: _progressTotal,
          ),
      ],
    );
  }
}
