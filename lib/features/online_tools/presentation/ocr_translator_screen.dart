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
import '../../../core/utils/formatters.dart';
import '../../../core/utils/network_guard.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../../core/widgets/progress_overlay.dart';
import '../../home/providers/history_provider.dart';
import '../services/ocr_translator_service.dart';

/// Online OCR Text Translator (Hindi, English & Regional languages + PDF Export).
class OcrTranslatorScreen extends ConsumerStatefulWidget {
  const OcrTranslatorScreen({
    super.key,
    this.initialSourceText,
    this.internetChecker,
    this.checkInternetOnOpen = true,
  });

  final String? initialSourceText;
  final Future<bool> Function()? internetChecker;
  final bool checkInternetOnOpen;

  @override
  ConsumerState<OcrTranslatorScreen> createState() =>
      _OcrTranslatorScreenState();
}

class _OcrTranslatorScreenState extends ConsumerState<OcrTranslatorScreen> {
  final TextEditingController _sourceController = TextEditingController();
  final TextEditingController _translatedController = TextEditingController();
  final TextEditingController _fileNameController = TextEditingController(
    text: 'translated_ocr_doc',
  );
  final TextEditingController _endpointController = TextEditingController();
  final TextEditingController _apiKeyController = TextEditingController();

  TranslationLanguage _targetLang = TranslationLanguage.targets.first; // Hindi
  TranslationProviderType _providerType = TranslationProviderType.builtIn;
  bool _includeOriginalInPdf = false;
  bool _showApiSettings = false;

  bool _isBusy = false;
  String _busyMessage = 'Translating text online...';
  int? _progressCurrent;
  int? _progressTotal;

  Uint8List? _pdfBytes;
  HistoryRecord? _savedRecord;

  @override
  void initState() {
    super.initState();
    if (widget.initialSourceText != null &&
        widget.initialSourceText!.trim().isNotEmpty) {
      _sourceController.text = widget.initialSourceText!.trim();
    }
    _loadCustomEndpoint();
    if (widget.checkInternetOnOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        requireInternet(
          context,
          featureName: 'OCR Text Translator',
          checkInternet: widget.internetChecker,
        );
      });
    }
  }

  Future<void> _loadCustomEndpoint() async {
    try {
      final cfg = await ref
          .read(ocrTranslatorServiceProvider)
          .loadCustomConfig();
      if (!mounted) return;
      _endpointController.text = cfg.endpoint;
      _apiKeyController.text = cfg.apiKey;
    } catch (_) {
      // Safe fallback in unit widget tests without DB init.
    }
  }

  @override
  void dispose() {
    _sourceController.dispose();
    _translatedController.dispose();
    _fileNameController.dispose();
    _endpointController.dispose();
    _apiKeyController.dispose();
    super.dispose();
  }

  Future<void> _translate() async {
    if (_sourceController.text.trim().isEmpty) {
      _showSnack('Paste or send OCR text first before translating.', isError: true);
      return;
    }

    final online = await requireInternet(
      context,
      featureName: 'OCR Text Translator',
      checkInternet: widget.internetChecker,
    );
    if (!online || !mounted) return;

    setState(() {
      _isBusy = true;
      _busyMessage = 'Translating to ${_targetLang.name}...';
      _progressCurrent = 0;
      _progressTotal = 1;
      _pdfBytes = null;
      _savedRecord = null;
    });

    try {
      final service = ref.read(ocrTranslatorServiceProvider);
      if (_providerType == TranslationProviderType.customRest) {
        await service.saveCustomConfig(
          endpoint: _endpointController.text,
          apiKey: _apiKeyController.text,
        );
      }

      final translated = await service.translate(
        sourceText: _sourceController.text,
        targetLangCode: _targetLang.code,
        provider: _providerType,
        customEndpointUrl: _endpointController.text,
        apiKey: _apiKeyController.text,
        onProgress: (current, total) {
          if (!mounted) return;
          setState(() {
            _progressCurrent = current;
            _progressTotal = total;
            _busyMessage = 'Translating block $current of $total...';
          });
        },
      );

      if (!mounted) return;
      _translatedController.text = translated;
      _fileNameController.text = AppFormatters.sanitizeFileName(
        'translated_${_targetLang.code}_${DateTime.now().millisecondsSinceEpoch}',
      );
      setState(() {});
    } catch (error) {
      if (mounted) _showSnack('Translation failed: $error', isError: true);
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

  Future<void> _exportPdf() async {
    final translated = _translatedController.text.trim();
    if (translated.isEmpty) return;

    setState(() {
      _isBusy = true;
      _busyMessage = 'Generating clean translated PDF...';
    });

    try {
      final title = _fileNameController.text.trim().isEmpty
          ? 'translated_${_targetLang.code}'
          : _fileNameController.text.trim();

      final bytes = await ref
          .read(ocrTranslatorServiceProvider)
          .exportTranslationPdf(
            title: title,
            translatedText: translated,
            targetLanguageName: _targetLang.name,
            originalText: _includeOriginalInPdf ? _sourceController.text : null,
          );

      final record = await ref
          .read(fileSaveServiceProvider)
          .saveBytes(
            bytes: bytes,
            title: title,
            extension: 'pdf',
            toolName: 'OCR Translator (${_targetLang.code.toUpperCase()})',
            subFolder: 'TranslatedPDFs',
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
      if (mounted) _showSnack('Export failed: $error', isError: true);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _saveToDownloads() async {
    final bytes = _pdfBytes;
    if (bytes == null) return;
    final title = _fileNameController.text.trim().isEmpty
        ? 'translated_doc'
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
        'translated_${DateTime.now().millisecondsSinceEpoch}.pdf',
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
            title: const Text('OCR Text Translator'),
            actions: [
              IconButton(
                tooltip: 'Translation Engine Settings',
                onPressed: () =>
                    setState(() => _showApiSettings = !_showApiSettings),
                icon: const Icon(Icons.tune_rounded),
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
            children: [
              if (_showApiSettings) ...[
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Translation Backend',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SegmentedButton<TranslationProviderType>(
                          segments: [
                            for (final pType in TranslationProviderType.values)
                              ButtonSegment(
                                value: pType,
                                label: Text(
                                  pType == TranslationProviderType.builtIn
                                      ? 'Built-in'
                                      : 'Custom REST API',
                                ),
                              ),
                          ],
                          selected: {_providerType},
                          onSelectionChanged: (sel) =>
                              setState(() => _providerType = sel.first),
                        ),
                        if (_providerType ==
                            TranslationProviderType.customRest) ...[
                          const SizedBox(height: 10),
                          TextField(
                            controller: _endpointController,
                            decoration: const InputDecoration(
                              labelText: 'REST Endpoint URL (POST)',
                              hintText: 'https://libretranslate.com/translate',
                              isDense: true,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _apiKeyController,
                            obscureText: true,
                            decoration: const InputDecoration(
                              labelText: 'API Key (Optional)',
                              isDense: true,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],

              TextField(
                controller: _sourceController,
                maxLines: 7,
                minLines: 4,
                decoration: InputDecoration(
                  labelText: 'Source / OCR Extracted Text',
                  hintText:
                      'Paste text or send directly from Offline OCR screen...',
                  alignLabelWithHint: true,
                  suffixIcon: IconButton(
                    tooltip: 'Paste from clipboard',
                    onPressed: () async {
                      final data = await Clipboard.getData(
                        Clipboard.kTextPlain,
                      );
                      if (data?.text != null) {
                        setState(() => _sourceController.text = data!.text!);
                      }
                    },
                    icon: const Icon(Icons.content_paste_rounded),
                  ),
                ),
              ),
              const SizedBox(height: 12),

              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<TranslationLanguage>(
                      initialValue: _targetLang,
                      decoration: const InputDecoration(
                        labelText: 'Translate To',
                        isDense: true,
                      ),
                      items: [
                        for (final lang in TranslationLanguage.targets)
                          DropdownMenuItem(value: lang, child: Text(lang.name)),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _targetLang = v);
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    onPressed: _isBusy ? null : _translate,
                    icon: const Icon(Icons.translate_rounded),
                    label: const Text('Translate'),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              TextField(
                controller: _translatedController,
                maxLines: 8,
                minLines: 4,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: 'Translated Output (${_targetLang.name})',
                  alignLabelWithHint: true,
                  suffixIcon: _translatedController.text.isNotEmpty
                      ? IconButton(
                          tooltip: 'Copy translation',
                          onPressed: () async {
                            await Clipboard.setData(
                              ClipboardData(text: _translatedController.text),
                            );
                            if (!mounted) return;
                            _showSnack('Copied translated text.');
                          },
                          icon: const Icon(Icons.copy_rounded),
                        )
                      : null,
                ),
              ),
              const SizedBox(height: 10),

              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('Include Original Text in PDF'),
                value: _includeOriginalInPdf,
                onChanged: (v) => setState(() => _includeOriginalInPdf = v),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _fileNameController,
                decoration: const InputDecoration(
                  labelText: 'PDF Export Name',
                  prefixIcon: Icon(Icons.edit_rounded),
                ),
              ),
              const SizedBox(height: 12),

              FilledButton.icon(
                onPressed:
                    _isBusy || _translatedController.text.trim().isEmpty
                    ? null
                    : _exportPdf,
                icon: const Icon(Icons.picture_as_pdf_rounded),
                label: const Text('Export Translated Text as PDF'),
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
          ),
        ),
        if (_isBusy)
          ProgressOverlay(
            message: _busyMessage,
            current: _progressCurrent,
            total: _progressTotal,
          ),
      ],
    );
  }
}
