import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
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
import '../services/webpage_to_pdf_service.dart';

/// Online tool converting any article/webpage URL into clean reader-mode PDF.
class WebpagePdfScreen extends ConsumerStatefulWidget {
  const WebpagePdfScreen({
    super.key,
    this.internetChecker,
    this.checkInternetOnOpen = true,
  });

  final Future<bool> Function()? internetChecker;
  final bool checkInternetOnOpen;

  @override
  ConsumerState<WebpagePdfScreen> createState() => _WebpagePdfScreenState();
}

class _WebpagePdfScreenState extends ConsumerState<WebpagePdfScreen> {
  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _readerEditorController = TextEditingController();
  final TextEditingController _fileNameController = TextEditingController();

  WebpageArticle? _article;
  Uint8List? _pdfBytes;
  HistoryRecord? _savedRecord;
  bool _isBusy = false;
  String _busyMessage = 'Checking internet connection...';

  @override
  void initState() {
    super.initState();
    if (widget.checkInternetOnOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        requireInternet(
          context,
          featureName: 'Webpage URL to Clean PDF',
          checkInternet: widget.internetChecker,
        );
      });
    }
  }

  @override
  void dispose() {
    _urlController.dispose();
    _readerEditorController.dispose();
    _fileNameController.dispose();
    super.dispose();
  }

  Future<void> _pasteUrl() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text != null && text.isNotEmpty) {
      setState(() => _urlController.text = text);
    }
  }

  Future<void> _fetchPage() async {
    final online = await requireInternet(
      context,
      featureName: 'Webpage URL to Clean PDF',
      checkInternet: widget.internetChecker,
    );
    if (!online || !mounted) return;

    setState(() {
      _isBusy = true;
      _busyMessage = 'Fetching webpage & stripping ads/navbars...';
      _pdfBytes = null;
      _savedRecord = null;
    });

    try {
      final article = await ref
          .read(webpageToPdfServiceProvider)
          .fetchAndClean(_urlController.text);
      if (!mounted) return;
      _readerEditorController.text = article.markdownContent;
      _fileNameController.text = AppFormatters.sanitizeFileName(article.title);
      setState(() => _article = article);
    } catch (error) {
      if (mounted) {
        _showSnack('Could not extract webpage: $error', isError: true);
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _generateAndSavePdf() async {
    final content = _readerEditorController.text.trim();
    if (content.isEmpty) return;

    setState(() {
      _isBusy = true;
      _busyMessage = 'Building multi-page reader PDF...';
    });

    try {
      final title = _fileNameController.text.trim().isEmpty
          ? (_article?.title ?? 'web_article')
          : _fileNameController.text.trim();

      final bytes = await ref
          .read(webpageToPdfServiceProvider)
          .buildArticlePdf(title: title, markdownContent: content);

      final record = await ref
          .read(fileSaveServiceProvider)
          .saveBytes(
            bytes: bytes,
            title: title,
            extension: 'pdf',
            toolName: 'Webpage URL to PDF',
            subFolder: 'WebpagePDFs',
          );

      ref.invalidate(historyListProvider);
      ref.invalidate(totalStorageBytesProvider);

      if (!mounted) return;
      setState(() {
        _pdfBytes = bytes;
        _savedRecord = record;
      });
      _showSnack(
        'Saved ${record.title}.pdf (${AppFormatters.formatBytes(bytes.length)})',
      );
    } catch (error) {
      if (mounted) _showSnack('PDF export failed: $error', isError: true);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _saveToDownloads() async {
    final bytes = _pdfBytes;
    if (bytes == null) return;
    final title = _fileNameController.text.trim().isEmpty
        ? 'web_article'
        : _fileNameController.text.trim();
    final res = await ref
        .read(fileSaveServiceProvider)
        .saveToDownloadsOrFiles(
          bytes: bytes,
          fileName: '${AppFormatters.sanitizeFileName(title)}.pdf',
        );
    if (!mounted) return;
    _showSnack(
      res.message ?? (res.success ? 'Exported.' : 'Cancelled.'),
      isError: !res.success && res.message != null,
    );
  }

  Future<void> _sharePdf() async {
    if (_savedRecord != null) {
      await ref.read(fileSaveServiceProvider).shareFile(_savedRecord!);
      return;
    }
    final bytes = _pdfBytes;
    if (bytes == null) return;
    final tempDir = await getTemporaryDirectory();
    final file = File(
      p.join(
        tempDir.path,
        'webpage_${DateTime.now().millisecondsSinceEpoch}.pdf',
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
            title: const Text('Webpage URL to Clean PDF'),
            actions: [
              const Padding(
                padding: EdgeInsets.only(right: 12),
                child: Chip(
                  visualDensity: VisualDensity.compact,
                  avatar: Icon(Icons.public_rounded, size: 16),
                  label: Text('Online'),
                ),
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: _urlController,
                        keyboardType: TextInputType.url,
                        decoration: InputDecoration(
                          labelText: 'Article or Webpage URL',
                          hintText: 'https://example.com/article',
                          prefixIcon: const Icon(Icons.link_rounded),
                          suffixIcon: IconButton(
                            tooltip: 'Paste URL',
                            onPressed: _pasteUrl,
                            icon: const Icon(Icons.content_paste_rounded),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _isBusy ? null : _fetchPage,
                        icon: const Icon(Icons.download_for_offline_rounded),
                        label: const Text('Fetch & Clean Webpage'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),

              if (_article == null)
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 260),
                  child: Card(
                    child: EmptyStateView(
                      icon: Icons.article_rounded,
                      badgeIcon: Icons.public_rounded,
                      accentColor: AppColors.imageBlue,
                      title: 'Clean Reader-Mode Web PDF',
                      subtitle:
                          'Paste any webpage or blog URL. PDF Scanner fetches the HTML online, removes navbars, scripts, and ad clutter, and formats a crisp multi-page PDF.',
                    ),
                  ),
                )
              else ...[
                Card(
                  child: ListTile(
                    leading: Icon(
                      Icons.cleaning_services_rounded,
                      color: scheme.primary,
                    ),
                    title: Text(
                      _article!.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text(
                      '${_article!.wordCount} words extracted cleanly • Editable below',
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _readerEditorController,
                  maxLines: 12,
                  minLines: 7,
                  decoration: const InputDecoration(
                    labelText: 'Cleaned Reader Markdown (Editable)',
                    alignLabelWithHint: true,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _fileNameController,
                  decoration: const InputDecoration(
                    labelText: 'Output PDF File Name',
                    prefixIcon: Icon(Icons.edit_rounded),
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: _isBusy ? null : _generateAndSavePdf,
                  icon: const Icon(Icons.picture_as_pdf_rounded),
                  label: const Text('Generate & Save Clean PDF'),
                ),
                if (_pdfBytes != null) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => Printing.layoutPdf(
                            onLayout: (_) async => _pdfBytes!,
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
                    child: Text(
                      'Saved to History: ${_savedRecord!.title}.pdf',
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
