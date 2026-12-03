import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';

import '../../../core/database/history_db.dart';
import '../../../core/services/file_save_service.dart';
import '../../../core/services/permission_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/pdf_error_helper.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/progress_overlay.dart';
import '../../home/providers/history_provider.dart';
import '../../pdf_advanced/services/pdf_advanced_service.dart';
import '../services/header_footer_editor_service.dart';

/// Offline Header & Footer Editor supporting multi-page PDFs and multi-image
/// batches with draggable top/bottom margin guides, Remove/Replace/Add modes,
/// background color auto-matching, and flattened PDF/JPG/PNG export.
class HeaderFooterEditorScreen extends ConsumerStatefulWidget {
  const HeaderFooterEditorScreen({super.key});

  @override
  ConsumerState<HeaderFooterEditorScreen> createState() =>
      _HeaderFooterEditorScreenState();
}

class _HeaderFooterEditorScreenState
    extends ConsumerState<HeaderFooterEditorScreen> {
  final ImagePicker _picker = ImagePicker();
  final _headerCtrl = TextEditingController();
  final _footerCtrl = TextEditingController(text: 'Page {page} of {total}');
  final _rangeCtrl = TextEditingController(text: '1');
  final _titleCtrl = TextEditingController(text: 'Edited_Header_Footer');

  bool _isPdfInput = true;
  String? _pdfPath;
  int _totalPages = 0;
  int _currentPreviewPage = 1;
  EditableMarginPage? _activePreviewPage;
  List<EditableMarginPage> _loadedImages = const <EditableMarginPage>[];

  // Editor settings
  HeaderFooterActionMode _mode = HeaderFooterActionMode.replace;
  double _topFraction = 0.08; // 0.0 .. 0.25
  double _bottomFraction = 0.08; // 0.0 .. 0.25
  bool _autoMatchBackground = false;
  int _sampledBgColor = 0xFFFFFFFF;
  HeaderFooterAlignment _alignment = HeaderFooterAlignment.center;
  double _fontSize = 11.0;
  bool _isBold = false;
  int _textColorValue = MarginTextColorPreset.ink.colorValue;
  PageScopeMode _scopeMode = PageScopeMode.allPages;

  // Busy & Export results
  bool _isBusy = false;
  String _busyMessage = 'Preparing preview...';
  int? _progressCurrent;
  int? _progressTotal;
  List<HistoryRecord> _savedOutputs = const <HistoryRecord>[];

  @override
  void dispose() {
    _headerCtrl.dispose();
    _footerCtrl.dispose();
    _rangeCtrl.dispose();
    _titleCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final hasInput = _activePreviewPage != null;
    final showFillControls = _mode != HeaderFooterActionMode.addOnly;
    final showStampControls = _mode != HeaderFooterActionMode.removeOnly;

    return Scaffold(
      appBar: AppBar(title: const Text('Header & Footer Editor')),
      body: SafeArea(
        child: Stack(
          children: [
            SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 1. Dual File Input Card
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Choose PDF or Images (JPG / PNG)',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Remove existing headers/footers permanently, replace them with custom text & dynamic {page}/{total} numbering, or stamp cleanly onto margins.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.72,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: FilledButton.icon(
                                  onPressed: _isBusy ? null : _pickPdf,
                                  icon: const Icon(
                                    Icons.picture_as_pdf_rounded,
                                  ),
                                  label: const Text('Pick PDF'),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: _isBusy ? null : _pickImages,
                                  icon: const Icon(
                                    Icons.photo_library_outlined,
                                  ),
                                  label: const Text('Pick Images'),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  if (!hasInput)
                    const EmptyStateView(
                      icon: Icons.vertical_align_center_rounded,
                      title: 'No PDF or Image Selected',
                      subtitle:
                          'Pick a PDF or one/multiple JPG/PNG images to drag Top Header and Bottom Footer margin zones live.',
                    )
                  else ...[
                    // 2. Interactive Live Preview with Draggable Top & Bottom Guides
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Live Margin Preview (${_isPdfInput ? "PDF" : "Images"} • Page $_currentPreviewPage/$_totalPages)',
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                if (_totalPages > 1) ...[
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    onPressed: _currentPreviewPage > 1 && !_isBusy
                                        ? () => _switchPreviewPage(
                                            _currentPreviewPage - 1,
                                          )
                                        : null,
                                    icon: const Icon(Icons.chevron_left_rounded),
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    onPressed:
                                        _currentPreviewPage < _totalPages &&
                                            !_isBusy
                                        ? () => _switchPreviewPage(
                                            _currentPreviewPage + 1,
                                          )
                                        : null,
                                    icon: const Icon(
                                      Icons.chevron_right_rounded,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 8),
                            Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxHeight: 360),
                                child: AspectRatio(
                                  aspectRatio: _activePreviewPage!.widthPt /
                                      math.max(
                                        1.0,
                                        _activePreviewPage!.heightPt,
                                      ),
                                  child: LayoutBuilder(
                                    builder: (context, constraints) {
                                      final h = constraints.maxHeight;
                                      final topH = h * _topFraction;
                                      final bottomH = h * _bottomFraction;
                                      final fillColor = _autoMatchBackground
                                          ? Color(_sampledBgColor)
                                          : Colors.white;
                                      final headerPreview = showStampControls
                                          ? HeaderFooterEditorService
                                                .formatMarginTokens(
                                                  _headerCtrl.text,
                                                  pageNumber:
                                                      _currentPreviewPage,
                                                  totalPages: _totalPages,
                                                )
                                          : '';
                                      final footerPreview = showStampControls
                                          ? HeaderFooterEditorService
                                                .formatMarginTokens(
                                                  _footerCtrl.text,
                                                  pageNumber:
                                                      _currentPreviewPage,
                                                  totalPages: _totalPages,
                                                )
                                          : '';

                                      return Container(
                                        decoration: BoxDecoration(
                                          color: Colors.white,
                                          borderRadius:
                                              BorderRadius.circular(10),
                                          border: Border.all(
                                            color: colorScheme.outlineVariant,
                                          ),
                                        ),
                                        clipBehavior: Clip.antiAlias,
                                        child: Stack(
                                          fit: StackFit.expand,
                                          children: [
                                            Image.memory(
                                              _activePreviewPage!.imageBytes,
                                              fit: BoxFit.fill,
                                            ),

                                            // Top Header Shaded Highlight / Fill Preview
                                            if (topH > 2)
                                              Positioned(
                                                left: 0,
                                                right: 0,
                                                top: 0,
                                                height: topH,
                                                child: Container(
                                                  color: showFillControls
                                                      ? fillColor.withValues(
                                                          alpha: 0.78,
                                                        )
                                                      : AppColors.indigoPrimary
                                                            .withValues(
                                                              alpha: 0.14,
                                                            ),
                                                  padding: const EdgeInsets
                                                      .symmetric(horizontal: 8),
                                                  alignment: _flutterAlign(
                                                    _alignment,
                                                  ),
                                                  child: headerPreview.isEmpty
                                                      ? null
                                                      : Text(
                                                          headerPreview,
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: TextStyle(
                                                            color: Color(
                                                              _textColorValue,
                                                            ),
                                                            fontSize:
                                                                (_fontSize * 0.72)
                                                                    .clamp(
                                                                      7.0,
                                                                      16.0,
                                                                    ),
                                                            fontWeight: _isBold
                                                                ? FontWeight.bold
                                                                : FontWeight
                                                                      .normal,
                                                          ),
                                                        ),
                                                ),
                                              ),

                                            // Bottom Footer Shaded Highlight / Fill Preview
                                            if (bottomH > 2)
                                              Positioned(
                                                left: 0,
                                                right: 0,
                                                bottom: 0,
                                                height: bottomH,
                                                child: Container(
                                                  color: showFillControls
                                                      ? fillColor.withValues(
                                                          alpha: 0.78,
                                                        )
                                                      : AppColors.indigoPrimary
                                                            .withValues(
                                                              alpha: 0.14,
                                                            ),
                                                  padding: const EdgeInsets
                                                      .symmetric(horizontal: 8),
                                                  alignment: _flutterAlign(
                                                    _alignment,
                                                  ),
                                                  child: footerPreview.isEmpty
                                                      ? null
                                                      : Text(
                                                          footerPreview,
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: TextStyle(
                                                            color: Color(
                                                              _textColorValue,
                                                            ),
                                                            fontSize:
                                                                (_fontSize * 0.72)
                                                                    .clamp(
                                                                      7.0,
                                                                      16.0,
                                                                    ),
                                                            fontWeight: _isBold
                                                                ? FontWeight.bold
                                                                : FontWeight
                                                                      .normal,
                                                          ),
                                                        ),
                                                ),
                                              ),

                                            // Draggable Top Header Guide Bar
                                            Positioned(
                                              left: 0,
                                              right: 0,
                                              top: (topH - 12).clamp(
                                                0.0,
                                                h - 24,
                                              ),
                                              height: 24,
                                              child: GestureDetector(
                                                behavior:
                                                    HitTestBehavior.opaque,
                                                onVerticalDragUpdate: (d) {
                                                  setState(() {
                                                    _topFraction =
                                                        (_topFraction +
                                                                d.delta.dy / h)
                                                            .clamp(0.0, 0.25);
                                                  });
                                                },
                                                child: _GuideBar(
                                                  color: AppColors.pdfRed,
                                                  label:
                                                      'Header ${(_topFraction * 100).round()}%',
                                                ),
                                              ),
                                            ),

                                            // Draggable Bottom Footer Guide Bar
                                            Positioned(
                                              left: 0,
                                              right: 0,
                                              bottom: (bottomH - 12).clamp(
                                                0.0,
                                                h - 24,
                                              ),
                                              height: 24,
                                              child: GestureDetector(
                                                behavior:
                                                    HitTestBehavior.opaque,
                                                onVerticalDragUpdate: (d) {
                                                  setState(() {
                                                    _bottomFraction =
                                                        (_bottomFraction -
                                                                d.delta.dy / h)
                                                            .clamp(0.0, 0.25);
                                                  });
                                                },
                                                child: _GuideBar(
                                                  color:
                                                      AppColors.indigoPrimary,
                                                  label:
                                                      'Footer ${(_bottomFraction * 100).round()}%',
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
                            const SizedBox(height: 12),
                            Text(
                              'Top Header Zone (${(_topFraction * 100).round()}% of page height)',
                              style: theme.textTheme.labelMedium,
                            ),
                            Slider(
                              value: _topFraction,
                              min: 0.0,
                              max: 0.25,
                              divisions: 25,
                              onChanged: (v) =>
                                  setState(() => _topFraction = v),
                            ),
                            Text(
                              'Bottom Footer Zone (${(_bottomFraction * 100).round()}% of page height)',
                              style: theme.textTheme.labelMedium,
                            ),
                            Slider(
                              value: _bottomFraction,
                              min: 0.0,
                              max: 0.25,
                              divisions: 25,
                              onChanged: (v) =>
                                  setState(() => _bottomFraction = v),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // 3. Action Mode & Custom Formatting Controls Card
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Action Mode',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            SegmentedButton<HeaderFooterActionMode>(
                              segments: HeaderFooterActionMode.values
                                  .map(
                                    (m) => ButtonSegment(
                                      value: m,
                                      label: Text(m.label),
                                    ),
                                  )
                                  .toList(growable: false),
                              selected: <HeaderFooterActionMode>{_mode},
                              onSelectionChanged: (sel) =>
                                  setState(() => _mode = sel.first),
                            ),
                            if (showFillControls) ...[
                              const SizedBox(height: 10),
                              SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                dense: true,
                                title: const Text(
                                  'Auto-Match Page Background Color',
                                ),
                                subtitle: Text(
                                  _autoMatchBackground
                                      ? 'Sampling page paper tone instead of pure White'
                                      : 'Using clean Pure White (#FFFFFF) erase fill',
                                ),
                                secondary: CircleAvatar(
                                  radius: 14,
                                  backgroundColor: _autoMatchBackground
                                      ? Color(_sampledBgColor)
                                      : Colors.white,
                                  child: Container(
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: colorScheme.outline,
                                      ),
                                    ),
                                  ),
                                ),
                                value: _autoMatchBackground,
                                onChanged: (val) async {
                                  setState(() => _autoMatchBackground = val);
                                  if (val && _activePreviewPage != null) {
                                    await _refreshSampledColor(
                                      _activePreviewPage!.imageBytes,
                                    );
                                  }
                                },
                              ),
                            ],
                            if (showStampControls) ...[
                              const Divider(height: 16),
                              TextField(
                                controller: _headerCtrl,
                                onChanged: (_) => setState(() {}),
                                decoration: const InputDecoration(
                                  labelText: 'Header Text (Optional)',
                                  hintText: 'e.g. Acme Corp • Confidential',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                              const SizedBox(height: 8),
                              TextField(
                                controller: _footerCtrl,
                                onChanged: (_) => setState(() {}),
                                decoration: const InputDecoration(
                                  labelText: 'Footer Text (Optional)',
                                  hintText: 'e.g. Page {page} of {total}',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 6,
                                children: [
                                  ActionChip(
                                    label: const Text('+ {page}'),
                                    onPressed: () {
                                      _footerCtrl.text =
                                          '${_footerCtrl.text} {page}'.trim();
                                      setState(() {});
                                    },
                                  ),
                                  ActionChip(
                                    label: const Text('+ {total}'),
                                    onPressed: () {
                                      _footerCtrl.text =
                                          '${_footerCtrl.text} {total}'.trim();
                                      setState(() {});
                                    },
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Text(
                                'Alignment',
                                style: theme.textTheme.labelMedium,
                              ),
                              const SizedBox(height: 6),
                              SegmentedButton<HeaderFooterAlignment>(
                                segments: HeaderFooterAlignment.values
                                    .map(
                                      (a) => ButtonSegment(
                                        value: a,
                                        label: Text(a.label),
                                      ),
                                    )
                                    .toList(growable: false),
                                selected: <HeaderFooterAlignment>{_alignment},
                                onSelectionChanged: (sel) =>
                                    setState(() => _alignment = sel.first),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      'Font Size (${_fontSize.round()} pt)',
                                      style: theme.textTheme.labelMedium,
                                    ),
                                  ),
                                  Switch(
                                    value: _isBold,
                                    onChanged: (v) =>
                                        setState(() => _isBold = v),
                                  ),
                                  const Text('Bold'),
                                ],
                              ),
                              Slider(
                                value: _fontSize,
                                min: 8,
                                max: 24,
                                divisions: 16,
                                onChanged: (v) => setState(() => _fontSize = v),
                              ),
                              Wrap(
                                spacing: 8,
                                children: [
                                  for (final c
                                      in MarginTextColorPreset.values)
                                    ChoiceChip(
                                      avatar: CircleAvatar(
                                        backgroundColor: Color(c.colorValue),
                                        radius: 7,
                                      ),
                                      label: Text(c.label),
                                      selected: _textColorValue == c.colorValue,
                                      onSelected: (_) => setState(
                                        () => _textColorValue = c.colorValue,
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // 4. Page Scope & Export Card
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Page Scope & Offline Export',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            SegmentedButton<PageScopeMode>(
                              segments: PageScopeMode.values
                                  .map(
                                    (s) => ButtonSegment(
                                      value: s,
                                      label: Text(s.label),
                                    ),
                                  )
                                  .toList(growable: false),
                              selected: <PageScopeMode>{_scopeMode},
                              onSelectionChanged: (sel) =>
                                  setState(() => _scopeMode = sel.first),
                            ),
                            if (_scopeMode == PageScopeMode.customRange) ...[
                              const SizedBox(height: 10),
                              TextField(
                                controller: _rangeCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Custom Page Range',
                                  hintText: 'e.g. 2-10 to skip cover page',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ],
                            const SizedBox(height: 10),
                            TextField(
                              controller: _titleCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Output Name',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                FilledButton.icon(
                                  onPressed: _isBusy
                                      ? null
                                      : () => _export(
                                          HeaderFooterOutputFormat.pdf,
                                        ),
                                  icon: const Icon(
                                    Icons.picture_as_pdf_rounded,
                                  ),
                                  label: const Text('Export PDF'),
                                ),
                                FilledButton.tonalIcon(
                                  onPressed: _isBusy
                                      ? null
                                      : () => _export(
                                          HeaderFooterOutputFormat.jpg,
                                        ),
                                  icon: const Icon(Icons.image_outlined),
                                  label: const Text('Export JPG'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: _isBusy
                                      ? null
                                      : () => _export(
                                          HeaderFooterOutputFormat.png,
                                        ),
                                  icon: const Icon(Icons.image_rounded),
                                  label: const Text('Export PNG'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],

                  if (_savedOutputs.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Card(
                      color: AppColors.scannerEmerald.withValues(alpha: 0.08),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Saved ${_savedOutputs.length} file(s) to History',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 8),
                            for (final rec in _savedOutputs.take(4))
                              ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text('${rec.title}.${rec.fileType}'),
                                subtitle: Text(
                                  AppFormatters.formatBytes(rec.sizeBytes),
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: 'Open',
                                      icon: const Icon(Icons.open_in_new_rounded),
                                      onPressed: () => ref
                                          .read(fileSaveServiceProvider)
                                          .openFile(rec),
                                    ),
                                    IconButton(
                                      tooltip: 'Share',
                                      icon: const Icon(Icons.share_rounded),
                                      onPressed: () => ref
                                          .read(fileSaveServiceProvider)
                                          .shareFile(rec),
                                    ),
                                  ],
                                ),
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

  Alignment _flutterAlign(HeaderFooterAlignment a) {
    return switch (a) {
      HeaderFooterAlignment.left => Alignment.centerLeft,
      HeaderFooterAlignment.center => Alignment.center,
      HeaderFooterAlignment.right => Alignment.centerRight,
    };
  }

  Future<void> _pickPdf() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf'],
    );
    if (result == null || result.files.single.path == null || !mounted) return;
    final path = result.files.single.path!;

    setState(() {
      _isBusy = true;
      _busyMessage = 'Loading PDF pages...';
    });

    try {
      await PdfErrorHelper.validatePdfFile(path);
      final count = await ref.read(pdfAdvancedServiceProvider).getPageCount(path);
      if (!mounted) return;
      _titleCtrl.text = '${p.basenameWithoutExtension(path)}_edited';
      setState(() {
        _isPdfInput = true;
        _pdfPath = path;
        _loadedImages = const <EditableMarginPage>[];
        _totalPages = count;
        _currentPreviewPage = 1;
        _savedOutputs = const <HistoryRecord>[];
      });
      await _switchPreviewPage(1);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isBusy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(PdfErrorHelper.friendlyMessage(e))),
      );
    }
  }

  Future<void> _pickImages() async {
    final granted = await PermissionService.ensurePhotosReadPermission(context);
    if (!granted || !mounted) return;
    final picked = await _picker.pickMultiImage(imageQuality: 95);
    if (picked.isEmpty || !mounted) return;

    setState(() {
      _isBusy = true;
      _busyMessage = 'Preparing image previews...';
    });

    try {
      final pages = <EditableMarginPage>[];
      for (var i = 0; i < picked.length; i++) {
        final bytes = await File(picked[i].path).readAsBytes();
        final decoded = await decodeImageFromList(bytes);
        final w = decoded.width.toDouble();
        final h = decoded.height.toDouble();
        decoded.dispose();
        final scaleToA4W = PdfPageFormat.a4.width / math.max(1.0, w);
        pages.add(
          EditableMarginPage(
            pageNumber: i + 1,
            imageBytes: bytes,
            widthPt: PdfPageFormat.a4.width,
            heightPt: h * scaleToA4W,
          ),
        );
      }

      if (!mounted) return;
      _titleCtrl.text =
          '${p.basenameWithoutExtension(picked.first.path)}_edited';
      setState(() {
        _isPdfInput = false;
        _pdfPath = null;
        _loadedImages = pages;
        _totalPages = pages.length;
        _currentPreviewPage = 1;
        _activePreviewPage = pages.first;
        _savedOutputs = const <HistoryRecord>[];
      });
      if (_autoMatchBackground) {
        await _refreshSampledColor(pages.first.imageBytes);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not load images: $e')));
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _switchPreviewPage(int pageNumber) async {
    if (_isPdfInput) {
      final path = _pdfPath;
      if (path == null) return;
      setState(() {
        _isBusy = true;
        _busyMessage = 'Rendering page $pageNumber...';
      });
      try {
        final raster = await ref
            .read(pdfAdvancedServiceProvider)
            .renderPageForEditor(path, pageNumber, dpi: 150);
        if (!mounted || raster == null) return;
        final editable = EditableMarginPage(
          pageNumber: pageNumber,
          imageBytes: raster.imageBytes,
          widthPt: raster.widthPt,
          heightPt: raster.heightPt,
        );
        setState(() {
          _currentPreviewPage = pageNumber;
          _activePreviewPage = editable;
        });
        if (_autoMatchBackground) {
          await _refreshSampledColor(editable.imageBytes);
        }
      } finally {
        if (mounted) setState(() => _isBusy = false);
      }
    } else if (pageNumber >= 1 && pageNumber <= _loadedImages.length) {
      final editable = _loadedImages[pageNumber - 1];
      setState(() {
        _currentPreviewPage = pageNumber;
        _activePreviewPage = editable;
      });
      if (_autoMatchBackground) {
        await _refreshSampledColor(editable.imageBytes);
      }
    }
  }

  Future<void> _refreshSampledColor(Uint8List bytes) async {
    final color = await ref
        .read(headerFooterEditorServiceProvider)
        .sampleBackgroundColor(bytes);
    if (!mounted) return;
    setState(() => _sampledBgColor = color);
  }

  Future<void> _export(HeaderFooterOutputFormat format) async {
    if (_activePreviewPage == null) return;
    setState(() {
      _isBusy = true;
      _busyMessage = 'Processing pages...';
      _progressCurrent = 0;
      _progressTotal = _totalPages;
    });

    try {
      final config = HeaderFooterEditorConfig(
        mode: _mode,
        topHeaderFraction: _topFraction,
        bottomFooterFraction: _bottomFraction,
        autoMatchBackground: _autoMatchBackground,
        fillColorValue: _autoMatchBackground ? _sampledBgColor : 0xFFFFFFFF,
        headerText: _headerCtrl.text,
        footerText: _footerCtrl.text,
        alignment: _alignment,
        fontSize: _fontSize,
        isBold: _isBold,
        textColorValue: _textColorValue,
        scopeMode: _scopeMode,
        currentPage: _currentPreviewPage,
        customRangeExpression: _rangeCtrl.text,
      );

      final service = ref.read(headerFooterEditorServiceProvider);
      final result = _isPdfInput
          ? await service.processPdf(
              pdfPath: _pdfPath!,
              config: config,
              format: format,
              onProgress: (c, t, msg) {
                if (!mounted) return;
                setState(() {
                  _progressCurrent = c;
                  _progressTotal = t;
                  _busyMessage = msg;
                });
              },
            )
          : await service.processEditablePages(
              pages: _loadedImages,
              config: config,
              format: format,
              onProgress: (c, t, msg) {
                if (!mounted) return;
                setState(() {
                  _progressCurrent = c;
                  _progressTotal = t;
                  _busyMessage = msg;
                });
              },
            );

      final baseTitle = _titleCtrl.text.trim().isEmpty
          ? 'Edited_Header_Footer'
          : _titleCtrl.text.trim();
      final saver = ref.read(fileSaveServiceProvider);
      final savedList = <HistoryRecord>[];

      if (format == HeaderFooterOutputFormat.pdf && result.pdfBytes != null) {
        savedList.add(
          await saver.saveBytes(
            bytes: result.pdfBytes!,
            title: baseTitle,
            extension: 'pdf',
            toolName: 'Header & Footer Editor',
            subFolder: 'HeaderFooterEditor',
          ),
        );
      } else {
        for (final pageImg in result.imagePages) {
          savedList.add(
            await saver.saveBytes(
              bytes: pageImg.bytes,
              title: result.imagePages.length == 1
                  ? baseTitle
                  : '${baseTitle}_P${pageImg.pageNumber}',
              extension: format.extension,
              toolName: 'Header & Footer Editor',
              subFolder: 'HeaderFooterEditor',
            ),
          );
        }
      }

      ref.invalidate(historyListProvider);
      if (!mounted) return;
      setState(() => _savedOutputs = savedList);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Saved ${savedList.length} ${format.label} output(s) (${result.editedPagesCount} page(s) edited).',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Export failed: $e')));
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
}

class _GuideBar extends StatelessWidget {
  const _GuideBar({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        Container(height: 2, color: color),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(999),
            boxShadow: const [BoxShadow(blurRadius: 3, color: Colors.black26)],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.drag_handle_rounded, size: 12, color: Colors.white),
              const SizedBox(width: 4),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
