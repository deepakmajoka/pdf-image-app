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

/// Stamps custom Header, Footer, and "Page X of Y" numbering across a PDF.
class PdfHeaderFooterScreen extends ConsumerStatefulWidget {
  const PdfHeaderFooterScreen({super.key});

  @override
  ConsumerState<PdfHeaderFooterScreen> createState() =>
      _PdfHeaderFooterScreenState();
}

class _PdfHeaderFooterScreenState
    extends ConsumerState<PdfHeaderFooterScreen> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _headerLeftController = TextEditingController();
  final TextEditingController _headerCenterController = TextEditingController();
  final TextEditingController _headerRightController = TextEditingController();
  final TextEditingController _footerLeftController = TextEditingController();
  final TextEditingController _footerRightController = TextEditingController();

  String? _pdfPath;
  int _pageCount = 0;

  PageNumberPosition _pageNumberPos = PageNumberPosition.bottomCenter;
  double _fontSize = 10;
  bool _softBand = true;

  bool _isProcessing = false;
  String _progressMessage = 'Applying header, footer & page numbers...';
  int? _progressCurrent;
  int? _progressTotal;

  Uint8List? _outputPdfBytes;
  HistoryRecord? _savedRecord;

  @override
  void dispose() {
    _nameController.dispose();
    _headerLeftController.dispose();
    _headerCenterController.dispose();
    _headerRightController.dispose();
    _footerLeftController.dispose();
    _footerRightController.dispose();
    super.dispose();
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

      _nameController.text = '${p.basenameWithoutExtension(path)}_numbered';
      setState(() {
        _pdfPath = path;
        _pageCount = count;
        _outputPdfBytes = null;
        _savedRecord = null;
      });
    } catch (error) {
      if (mounted) {
        _showSnack(PdfErrorHelper.friendlyMessage(error), isError: true);
      }
    }
  }

  HeaderFooterConfig _buildConfig() {
    return HeaderFooterConfig(
      headerLeft: _headerLeftController.text,
      headerCenter: _headerCenterController.text,
      headerRight: _headerRightController.text,
      footerLeft: _footerLeftController.text,
      footerRight: _footerRightController.text,
      pageNumberPosition: _pageNumberPos,
      fontSize: _fontSize,
      addSoftBand: _softBand,
    );
  }

  Future<void> _applyAndSave() async {
    final path = _pdfPath;
    if (path == null) return;

    final config = _buildConfig();
    final hasAnyText =
        config.headerLeft.trim().isNotEmpty ||
        config.headerCenter.trim().isNotEmpty ||
        config.headerRight.trim().isNotEmpty ||
        config.footerLeft.trim().isNotEmpty ||
        config.footerRight.trim().isNotEmpty ||
        config.pageNumberPosition != PageNumberPosition.none;

    if (!hasAnyText) {
      _showSnack(
        'Enter header/footer text or enable Page X of Y numbering.',
        isError: true,
      );
      return;
    }

    setState(() {
      _isProcessing = true;
      _progressMessage = 'Stamping pages...';
      _progressCurrent = 0;
      _progressTotal = _pageCount;
      _savedRecord = null;
    });

    try {
      final title = _nameController.text.trim().isEmpty
          ? 'numbered_pdf'
          : _nameController.text.trim();

      final bytes = await ref
          .read(pdfAdvancedServiceProvider)
          .applyHeaderFooterAndPageNumbers(
            pdfPath: path,
            config: config,
            title: title,
            onProgress: (current, total) {
              if (!mounted) return;
              setState(() {
                _progressCurrent = current;
                _progressTotal = total;
                _progressMessage = 'Stamping page $current of $total...';
              });
            },
          );

      final record = await ref
          .read(fileSaveServiceProvider)
          .saveBytes(
            bytes: bytes,
            title: title,
            extension: 'pdf',
            toolName: 'Header, Footer & Page Numbers',
            subFolder: 'NumberedPDFs',
          );

      ref.invalidate(historyListProvider);
      ref.invalidate(totalStorageBytesProvider);

      if (!mounted) return;
      setState(() {
        _outputPdfBytes = bytes;
        _savedRecord = record;
      });
      _showSnack(
        'Saved ${record.title}.pdf (${AppFormatters.formatBytes(bytes.length)})',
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
        ? 'numbered_pdf'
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
        'numbered_${DateTime.now().millisecondsSinceEpoch}.pdf',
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
          appBar: AppBar(title: const Text('Header, Footer & Page Numbers')),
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
                      icon: Icons.format_list_numbered_rounded,
                      badgeIcon: Icons.vertical_align_top_rounded,
                      accentColor: AppColors.indigoPrimary,
                      title: 'Stamp Headers, Footers & Page X of Y',
                      subtitle:
                          'Add custom top/bottom document titles, confidential notices, and clean "Page X of Y" numbering onto every PDF page.',
                      actionLabel: 'Choose PDF',
                      actionIcon: Icons.folder_open_rounded,
                      onAction: _pickPdf,
                    ),
                  ),
                )
              else ...[
                Card(
                  child: ListTile(
                    leading: Icon(
                      Icons.description_rounded,
                      color: scheme.primary,
                    ),
                    title: Text(
                      p.basename(_pdfPath!),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text('$_pageCount pages ready to stamp'),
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
                          'Header Text (Optional)',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _headerLeftController,
                                decoration: const InputDecoration(
                                  labelText: 'Header Left',
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: _headerCenterController,
                                decoration: const InputDecoration(
                                  labelText: 'Header Center',
                                  isDense: true,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _headerRightController,
                          decoration: const InputDecoration(
                            labelText: 'Header Right',
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Footer Text (Optional)',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _footerLeftController,
                                decoration: const InputDecoration(
                                  labelText: 'Footer Left',
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: _footerRightController,
                                decoration: const InputDecoration(
                                  labelText: 'Footer Right',
                                  isDense: true,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Text(
                          '"Page X of Y" Placement',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final pos in PageNumberPosition.values)
                              ChoiceChip(
                                label: Text(pos.label),
                                selected: _pageNumberPos == pos,
                                onSelected: (sel) {
                                  if (sel) setState(() => _pageNumberPos = pos);
                                },
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Font Size (${_fontSize.round()} pt)',
                          style: theme.textTheme.labelLarge,
                        ),
                        Slider(
                          value: _fontSize,
                          min: 8,
                          max: 16,
                          divisions: 8,
                          onChanged: (v) => setState(() => _fontSize = v),
                        ),
                        SwitchListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: const Text('White Top/Bottom Backing Band'),
                          subtitle: const Text(
                            'Ensures crisp readability over scanned borders',
                          ),
                          value: _softBand,
                          onChanged: (v) => setState(() => _softBand = v),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                TextField(
                  controller: _nameController,
                  decoration: const InputDecoration(
                    labelText: 'Output PDF Name',
                    prefixIcon: Icon(Icons.edit_rounded),
                  ),
                ),
                const SizedBox(height: 14),

                FilledButton.icon(
                  onPressed: _isProcessing ? null : _applyAndSave,
                  icon: const Icon(Icons.format_list_numbered_rounded),
                  label: const Text('Stamp & Save PDF'),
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
