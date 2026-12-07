import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:signature/signature.dart';

import '../../../core/services/file_save_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/pdf_error_helper.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../../core/widgets/progress_overlay.dart';
import '../../home/providers/history_provider.dart';
import '../services/pdf_toolkit_service.dart';
import '../services/signature_storage_service.dart';

enum PdfOverlayTab { eSign, watermark }

/// Offline PDF E-Sign & Diagonal Watermark editor with reusable transparent PNG signatures.
class PdfSignWatermarkScreen extends ConsumerStatefulWidget {
  const PdfSignWatermarkScreen({
    super.key,
    this.initialTab = PdfOverlayTab.eSign,
  });

  final PdfOverlayTab initialTab;

  @override
  ConsumerState<PdfSignWatermarkScreen> createState() =>
      _PdfSignWatermarkScreenState();
}

class _PdfSignWatermarkScreenState
    extends ConsumerState<PdfSignWatermarkScreen> {
  late PdfOverlayTab _activeTab;

  String? _pdfPath;
  String? _pdfName;
  int _pageCount = 0;
  int _currentPage = 1;
  PdfPageRaster? _currentPageRaster;

  // Saved & active signature state
  List<SavedSignature> _savedSignatures = const <SavedSignature>[];
  SavedSignature? _selectedSignature;
  Uint8List? _selectedSignatureBytes;
  double _selectedSignatureAspect = 2.6;
  double _sigX = 0.58;
  double _sigY = 0.78;
  double _sigWidthFraction = 0.30;
  int? _signedPageNumber;

  // Watermark state
  bool _enableWatermark = false;
  final TextEditingController _watermarkController = TextEditingController(
    text: 'CONFIDENTIAL',
  );
  double _watermarkOpacity = 0.28;
  double _watermarkFontSize = 42;
  int _watermarkColor = 0xFF475569;
  bool _watermarkTiled = false;
  bool _watermarkAllPages = true;

  late final TextEditingController _nameController;
  bool _isBusy = false;
  String? _busyMessage;
  int? _progressCurrent;
  int? _progressTotal;

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab;
    _enableWatermark = widget.initialTab == PdfOverlayTab.watermark;
    _nameController = TextEditingController(
      text: widget.initialTab == PdfOverlayTab.eSign
          ? 'Signed_Document'
          : 'Watermarked_Document',
    );
    _loadSavedSignatures();
  }

  @override
  void dispose() {
    _watermarkController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedSignatures() async {
    try {
      final list = await ref
          .read(signatureStorageServiceProvider)
          .listSignatures();
      if (!mounted) return;
      setState(() => _savedSignatures = list);
    } catch (_) {
      // Ignore storage lookup errors during headless widget tests.
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      bottomNavigationBar: const AdBannerFooter(),
      appBar: AppBar(
        title: Text(
          _activeTab == PdfOverlayTab.eSign ? 'E-Sign PDF' : 'Watermark PDF',
        ),
        actions: [
          if (_pdfPath != null)
            TextButton.icon(
              onPressed: _isBusy ? null : _pickPdf,
              icon: const Icon(Icons.folder_open_rounded, size: 18),
              label: const Text('Change PDF'),
            ),
        ],
      ),
      body: SafeArea(
        child: Stack(
          children: [
            SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SegmentedButton<PdfOverlayTab>(
                    segments: const [
                      ButtonSegment(
                        value: PdfOverlayTab.eSign,
                        icon: Icon(Icons.draw_rounded, size: 18),
                        label: Text('E-Signature'),
                      ),
                      ButtonSegment(
                        value: PdfOverlayTab.watermark,
                        icon: Icon(Icons.branding_watermark_rounded, size: 18),
                        label: Text('Watermark'),
                      ),
                    ],
                    selected: <PdfOverlayTab>{_activeTab},
                    onSelectionChanged: (sel) {
                      setState(() {
                        _activeTab = sel.first;
                        if (_activeTab == PdfOverlayTab.watermark &&
                            _watermarkController.text.trim().isEmpty) {
                          _watermarkController.text = 'CONFIDENTIAL';
                          _enableWatermark = true;
                        }
                      });
                    },
                  ),
                  const SizedBox(height: 14),

                  if (_pdfPath == null)
                    _buildPickPdfCard(theme, colorScheme)
                  else
                    _buildPdfCanvasSection(theme, colorScheme),

                  const SizedBox(height: 14),

                  if (_activeTab == PdfOverlayTab.eSign)
                    _buildSignatureControls(theme, colorScheme)
                  else
                    _buildWatermarkControls(theme, colorScheme),

                  if (_pdfPath != null) ...[
                    const SizedBox(height: 16),
                    TextField(
                      controller: _nameController,
                      decoration: const InputDecoration(
                        labelText: 'Output PDF Name',
                        prefixIcon: Icon(Icons.picture_as_pdf_outlined),
                      ),
                    ),
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      onPressed: _isBusy ? null : _exportPdf,
                      icon: const Icon(Icons.save_alt_rounded),
                      label: const Text('Export Signed / Watermarked PDF'),
                    ),
                  ],
                ],
              ),
            ),
            if (_isBusy)
              ProgressOverlay(
                message: _busyMessage ?? 'Processing PDF...',
                current: _progressCurrent,
                total: _progressTotal,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildPickPdfCard(ThemeData theme, ColorScheme colorScheme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: AppColors.tealAccent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(18),
              ),
              child: const Icon(
                Icons.draw_rounded,
                size: 32,
                color: AppColors.tealAccent,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Select a PDF to Sign or Watermark',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              'Draw reusable transparent signatures, place them on any page, or stamp a diagonal watermark 100% offline.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.7),
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _isBusy ? null : _pickPdf,
                icon: const Icon(Icons.picture_as_pdf_outlined),
                label: const Text('Select Local PDF'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPdfCanvasSection(ThemeData theme, ColorScheme colorScheme) {
    final raster = _currentPageRaster;
    final pageAspect = raster != null && raster.heightPt > 0
        ? raster.widthPt / raster.heightPt
        : 595.0 / 842.0;

    final showSigOnThisPage =
        _selectedSignatureBytes != null && _signedPageNumber == _currentPage;
    final showWatermarkOnThisPage =
        _enableWatermark &&
        _watermarkController.text.trim().isNotEmpty &&
        (_watermarkAllPages || _signedPageNumber == _currentPage);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _pdfName ?? 'PDF Document',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Previous page',
                  onPressed: _currentPage > 1
                      ? () => _loadPage(_currentPage - 1)
                      : null,
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                Text(
                  'Page $_currentPage / $_pageCount',
                  style: theme.textTheme.labelLarge,
                ),
                IconButton(
                  tooltip: 'Next page',
                  onPressed: _currentPage < _pageCount
                      ? () => _loadPage(_currentPage + 1)
                      : null,
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 380),
                child: AspectRatio(
                  aspectRatio: pageAspect,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final boxW = constraints.maxWidth;
                      final boxH = constraints.maxHeight;
                      final sigW = _sigWidthFraction * boxW;
                      final sigH =
                          sigW / math.max(_selectedSignatureAspect, 0.25);

                      return Container(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          border: Border.all(color: colorScheme.outlineVariant),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.08),
                              blurRadius: 8,
                            ),
                          ],
                        ),
                        child: Stack(
                          clipBehavior: Clip.hardEdge,
                          children: [
                            if (raster != null)
                              Positioned.fill(
                                child: Image.memory(
                                  raster.imageBytes,
                                  fit: BoxFit.fill,
                                ),
                              ),

                            if (showWatermarkOnThisPage)
                              Positioned.fill(
                                child: IgnorePointer(
                                  child: _WatermarkPreviewOverlay(
                                    text: _watermarkController.text.trim(),
                                    opacity: _watermarkOpacity,
                                    color: Color(_watermarkColor),
                                    tiled: _watermarkTiled,
                                  ),
                                ),
                              ),

                            if (showSigOnThisPage)
                              Positioned(
                                left: (_sigX * boxW).clamp(
                                  0.0,
                                  math.max(0.0, boxW - sigW),
                                ),
                                top: (_sigY * boxH).clamp(
                                  0.0,
                                  math.max(0.0, boxH - sigH),
                                ),
                                child: GestureDetector(
                                  onPanUpdate: (details) {
                                    setState(() {
                                      _sigX =
                                          ((_sigX * boxW + details.delta.dx) /
                                                  boxW)
                                              .clamp(
                                                0.0,
                                                math.max(
                                                  0.0,
                                                  1.0 - _sigWidthFraction,
                                                ),
                                              );
                                      final hFrac = sigH / boxH;
                                      _sigY =
                                          ((_sigY * boxH + details.delta.dy) /
                                                  boxH)
                                              .clamp(
                                                0.0,
                                                math.max(0.0, 1.0 - hFrac),
                                              );
                                    });
                                  },
                                  child: Container(
                                    width: sigW,
                                    height: sigH,
                                    decoration: BoxDecoration(
                                      border: Border.all(
                                        color: colorScheme.primary,
                                        width: 1.5,
                                      ),
                                      color: colorScheme.primary.withValues(
                                        alpha: 0.06,
                                      ),
                                    ),
                                    child: Image.memory(
                                      _selectedSignatureBytes!,
                                      fit: BoxFit.contain,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
            if (showSigOnThisPage) ...[
              const SizedBox(height: 8),
              Text(
                'Drag your signature directly onto the desired position',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.primary,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSignatureControls(ThemeData theme, ColorScheme colorScheme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Saved Signatures',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: _openSignaturePadModal,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Draw New'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (_savedSignatures.isEmpty)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text(
                  'No saved signatures yet. Tap "Draw New" to create a reusable transparent PNG signature.',
                  textAlign: TextAlign.center,
                ),
              )
            else
              SizedBox(
                height: 76,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _savedSignatures.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (context, index) {
                    final sig = _savedSignatures[index];
                    final isSelected =
                        _selectedSignature?.file.path == sig.file.path;
                    return InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => _selectSignature(sig),
                      child: Container(
                        width: 120,
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isSelected
                                ? colorScheme.primary
                                : colorScheme.outlineVariant,
                            width: isSelected ? 2 : 1,
                          ),
                        ),
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: Image.file(sig.file, fit: BoxFit.contain),
                            ),
                            Positioned(
                              right: -6,
                              top: -6,
                              child: IconButton(
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.close_rounded, size: 15),
                                onPressed: () => _deleteSignature(sig),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            if (_selectedSignatureBytes != null && _pdfPath != null) ...[
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Signature Size (${(_sigWidthFraction * 100).round()}% width)',
                    style: theme.textTheme.labelLarge,
                  ),
                  if (_signedPageNumber != _currentPage)
                    TextButton(
                      onPressed: () =>
                          setState(() => _signedPageNumber = _currentPage),
                      child: Text('Place on Page $_currentPage'),
                    )
                  else
                    TextButton(
                      onPressed: () => setState(() => _signedPageNumber = null),
                      child: const Text('Remove from Page'),
                    ),
                ],
              ),
              Slider(
                min: 0.14,
                max: 0.60,
                value: _sigWidthFraction,
                onChanged: (v) => setState(() => _sigWidthFraction = v),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildWatermarkControls(ThemeData theme, ColorScheme colorScheme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                'Enable Diagonal Text Watermark',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              value: _enableWatermark,
              onChanged: (v) => setState(() => _enableWatermark = v),
            ),
            if (_enableWatermark) ...[
              TextField(
                controller: _watermarkController,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Watermark Text',
                  hintText: 'e.g. CONFIDENTIAL',
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                children: [
                  for (final preset in const [
                    'CONFIDENTIAL',
                    'DRAFT',
                    'APPROVED',
                    'DO NOT COPY',
                  ])
                    ActionChip(
                      label: Text(preset),
                      onPressed: () => setState(
                        () => _watermarkController.text = preset,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'Opacity (${(_watermarkOpacity * 100).round()}%)',
                style: theme.textTheme.labelLarge,
              ),
              Slider(
                min: 0.1,
                max: 0.7,
                value: _watermarkOpacity,
                onChanged: (v) => setState(() => _watermarkOpacity = v),
              ),
              Text(
                'Text Size (${_watermarkFontSize.round()} pt)',
                style: theme.textTheme.labelLarge,
              ),
              Slider(
                min: 22,
                max: 68,
                value: _watermarkFontSize,
                onChanged: (v) => setState(() => _watermarkFontSize = v),
              ),
              Row(
                children: [
                  const Text('Color: '),
                  const SizedBox(width: 8),
                  for (final c in const [0xFF475569, 0xFFDC2626, 0xFF4F46E5])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: const SizedBox(width: 14, height: 14),
                        backgroundColor: Color(c),
                        selectedColor: Color(c),
                        selected: _watermarkColor == c,
                        onSelected: (_) =>
                            setState(() => _watermarkColor = c),
                      ),
                    ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Tiled Watermark Grid'),
                value: _watermarkTiled,
                onChanged: (v) => setState(() => _watermarkTiled = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Apply to All Pages'),
                subtitle: Text(
                  _watermarkAllPages
                      ? 'Watermark will appear on every page'
                      : 'Applies only to Page $_currentPage',
                ),
                value: _watermarkAllPages,
                onChanged: (v) => setState(() => _watermarkAllPages = v),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _openSignaturePadModal() async {
    var penColor = const Color(0xFF0F172A);
    const strokeWidth = 3.2;

    var controller = SignatureController(
      penStrokeWidth: strokeWidth,
      penColor: penColor,
      exportBackgroundColor: null, // Ensures transparent PNG
    );

    final savedBytes = await showModalBottomSheet<Uint8List>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Draw Signature',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Row(
                        children: [
                          IconButton(
                            tooltip: 'Undo',
                            onPressed: () => controller.undo(),
                            icon: const Icon(Icons.undo_rounded),
                          ),
                          IconButton(
                            tooltip: 'Clear',
                            onPressed: () => controller.clear(),
                            icon: const Icon(Icons.clear_rounded),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    height: 220,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: Theme.of(context).colorScheme.outlineVariant,
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Signature(
                        controller: controller,
                        backgroundColor: Colors.transparent,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      const Text('Ink: '),
                      for (final color in const [
                        Color(0xFF0F172A),
                        Color(0xFF1E3A8A),
                        Color(0xFFDC2626),
                      ])
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: InkWell(
                            onTap: () {
                              final existingPoints = List<Point>.from(
                                controller.points,
                              );
                              final old = controller;
                              setModalState(() {
                                penColor = color;
                                controller = SignatureController(
                                  points: existingPoints,
                                  penStrokeWidth: strokeWidth,
                                  penColor: penColor,
                                  exportBackgroundColor: null,
                                );
                              });
                              old.dispose();
                            },
                            child: CircleAvatar(
                              radius: 13,
                              backgroundColor: color,
                              child: penColor == color
                                  ? const Icon(
                                      Icons.check,
                                      size: 14,
                                      color: Colors.white,
                                    )
                                  : null,
                            ),
                          ),
                        ),
                      const Spacer(),
                      FilledButton.icon(
                        onPressed: () async {
                          if (controller.isEmpty) return;
                          final png = await controller.toPngBytes();
                          if (sheetContext.mounted && png != null) {
                            Navigator.of(sheetContext).pop(png);
                          }
                        },
                        icon: const Icon(Icons.check_rounded),
                        label: const Text('Save PNG'),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );

    controller.dispose();

    if (savedBytes == null || !mounted) return;
    final sig = await ref
        .read(signatureStorageServiceProvider)
        .saveSignature(savedBytes);
    await _loadSavedSignatures();
    await _selectSignature(sig);
  }

  Future<void> _selectSignature(SavedSignature sig) async {
    final bytes = await sig.file.readAsBytes();
    final decoded = img.decodeImage(bytes);
    final aspect = (decoded != null && decoded.height > 0)
        ? decoded.width / decoded.height
        : 2.6;
    if (!mounted) return;
    setState(() {
      _selectedSignature = sig;
      _selectedSignatureBytes = bytes;
      _selectedSignatureAspect = aspect;
      _signedPageNumber ??= _currentPage;
    });
  }

  Future<void> _deleteSignature(SavedSignature sig) async {
    await ref.read(signatureStorageServiceProvider).deleteSignature(sig);
    if (!mounted) return;
    if (_selectedSignature?.file.path == sig.file.path) {
      setState(() {
        _selectedSignature = null;
        _selectedSignatureBytes = null;
        _signedPageNumber = null;
      });
    }
    await _loadSavedSignatures();
  }

  Future<void> _pickPdf() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf'],
    );
    if (!mounted || result == null || result.files.isEmpty) return;
    final path = result.files.single.path;
    if (path == null) return;

    setState(() {
      _isBusy = true;
      _busyMessage = 'Loading PDF...';
    });

    try {
      final info = await ref
          .read(pdfToolkitServiceProvider)
          .inspectPdf(path, maxThumbnails: 0);
      if (!mounted) return;
      final base = p.basenameWithoutExtension(path);
      setState(() {
        _pdfPath = path;
        _pdfName = p.basename(path);
        _pageCount = info.pageCount;
        _currentPage = 1;
        if (_selectedSignatureBytes != null) {
          _signedPageNumber = 1;
        }
        _nameController.text =
            '${base.isNotEmpty ? base : 'Doc'}_${_activeTab == PdfOverlayTab.eSign ? 'signed' : 'watermarked'}';
      });
      await _loadPage(1);
    } catch (e) {
      if (!mounted) return;
      _showSnack(PdfErrorHelper.friendlyMessage(e));
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
          _progressCurrent = null;
          _progressTotal = null;
        });
      }
    }
  }

  Future<void> _loadPage(int pageNumber) async {
    if (_pdfPath == null) return;
    final raster = await ref
        .read(pdfToolkitServiceProvider)
        .renderSinglePagePreview(_pdfPath!, pageNumber);
    if (!mounted || raster == null) return;
    setState(() {
      _currentPage = pageNumber;
      _currentPageRaster = raster;
    });
  }

  Future<void> _exportPdf() async {
    if (_pdfPath == null) return;

    final watermark =
        _enableWatermark && _watermarkController.text.trim().isNotEmpty
        ? WatermarkConfig(
            text: _watermarkController.text.trim(),
            opacity: _watermarkOpacity,
            fontSize: _watermarkFontSize,
            colorValue: _watermarkColor,
            tiled: _watermarkTiled,
            targetPageNumber: _watermarkAllPages ? null : _currentPage,
          )
        : null;

    final signature =
        _selectedSignatureBytes != null && _signedPageNumber != null
        ? SignaturePlacement(
            pngBytes: _selectedSignatureBytes!,
            targetPageNumber: _signedPageNumber!,
            xFraction: _sigX,
            yFraction: _sigY,
            widthFraction: _sigWidthFraction,
            aspectRatio: _selectedSignatureAspect,
          )
        : null;

    if (watermark == null && signature == null) {
      _showSnack('Place a signature on a page or enable a watermark first.');
      return;
    }

    final title = _nameController.text.trim().isEmpty
        ? 'Signed_Document'
        : _nameController.text.trim();

    setState(() {
      _isBusy = true;
      _progressCurrent = 0;
      _progressTotal = _pageCount;
      _busyMessage = 'Applying overlays 0/$_pageCount...';
    });

    try {
      final bytes = await ref
          .read(pdfToolkitServiceProvider)
          .applyWatermarkAndSignature(
            pdfPath: _pdfPath!,
            watermark: watermark,
            signature: signature,
            title: title,
            onProgress: (current, total) {
              if (!mounted) return;
              setState(() {
                _progressCurrent = current;
                _progressTotal = total;
                _busyMessage = 'Processing page $current of $total...';
              });
            },
          );

      final fileService = ref.read(fileSaveServiceProvider);
      final record = await fileService.saveBytes(
        bytes: bytes,
        title: title,
        extension: 'pdf',
        toolName: _activeTab == PdfOverlayTab.eSign
            ? 'E-Sign PDF'
            : 'Watermark PDF',
        subFolder: 'PDFToolkit',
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
          title: const Text('PDF Exported'),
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

  void _showSnack(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}

class _WatermarkPreviewOverlay extends StatelessWidget {
  const _WatermarkPreviewOverlay({
    required this.text,
    required this.opacity,
    required this.color,
    required this.tiled,
  });

  final String text;
  final double opacity;
  final Color color;
  final bool tiled;

  @override
  Widget build(BuildContext context) {
    if (!tiled) {
      return Center(
        child: Opacity(
          opacity: opacity,
          child: Transform.rotate(
            angle: -math.pi / 4,
            child: Text(
              text,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: color,
                letterSpacing: 1.5,
              ),
            ),
          ),
        ),
      );
    }

    return GridView.count(
      crossAxisCount: 2,
      physics: const NeverScrollableScrollPhysics(),
      children: List<Widget>.generate(
        8,
        (_) => Center(
          child: Opacity(
            opacity: opacity,
            child: Transform.rotate(
              angle: -math.pi / 4,
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
