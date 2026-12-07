import 'dart:async';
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
import '../../../core/widgets/ad_banner_footer.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/progress_overlay.dart';
import '../../home/providers/history_provider.dart';
import '../../pdf_advanced/services/pdf_advanced_service.dart';
import '../../pdf_to_word/presentation/pdf_to_word_screen.dart';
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
  List<({int pageNumber, String path, double widthPt, double heightPt})>
  _imageInputs = const [];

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

  // Watermark & Manual Box Blanker state
  bool _removeWatermark = false;
  double _watermarkStrength = 0.55;
  final List<ManualBlankBox> _manualBlankBoxes = <ManualBlankBox>[];
  bool _isDrawBoxMode = false;
  bool _applyBoxToAllPages = true;
  Offset? _dragStartFrac;
  Offset? _dragCurrentFrac;

  // Live Before / After split preview
  bool _showBeforeAfterSplit = true;
  double _splitFraction = 0.5;
  Uint8List? _cleanedPreviewBytes;
  Timer? _previewDebounce;

  // Busy & Export results
  bool _isBusy = false;
  String _busyMessage = 'Preparing preview...';
  int? _progressCurrent;
  int? _progressTotal;
  List<HistoryRecord> _savedOutputs = const <HistoryRecord>[];

  @override
  void dispose() {
    _previewDebounce?.cancel();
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
      bottomNavigationBar: const AdBannerFooter(),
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
                                      final w = constraints.maxWidth;
                                      final h = constraints.maxHeight;
                                      final topH = h * _topFraction;
                                      final bottomH = h * _bottomFraction;
                                      final fillColor = _autoMatchBackground &&
                                              !_removeWatermark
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
                                      final hasCleaned =
                                          _cleanedPreviewBytes != null;
                                      final visibleBoxes = _manualBlankBoxes
                                          .where(
                                            (b) =>
                                                b.pageNumber == null ||
                                                b.pageNumber ==
                                                    _currentPreviewPage,
                                          )
                                          .toList(growable: false);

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
                                        child: GestureDetector(
                                          behavior: HitTestBehavior.opaque,
                                          onPanStart: _isDrawBoxMode
                                              ? (d) {
                                                  final rel = Offset(
                                                    (d.localPosition.dx / w)
                                                        .clamp(0.0, 1.0),
                                                    (d.localPosition.dy / h)
                                                        .clamp(0.0, 1.0),
                                                  );
                                                  setState(() {
                                                    _dragStartFrac = rel;
                                                    _dragCurrentFrac = rel;
                                                  });
                                                }
                                              : null,
                                          onPanUpdate: _isDrawBoxMode
                                              ? (d) {
                                                  setState(() {
                                                    _dragCurrentFrac = Offset(
                                                      (d.localPosition.dx / w)
                                                          .clamp(0.0, 1.0),
                                                      (d.localPosition.dy / h)
                                                          .clamp(0.0, 1.0),
                                                    );
                                                  });
                                                }
                                              : null,
                                          onPanEnd: _isDrawBoxMode
                                              ? (_) {
                                                  final start = _dragStartFrac;
                                                  final end = _dragCurrentFrac;
                                                  if (start != null &&
                                                      end != null) {
                                                    final box = ManualBlankBox(
                                                      leftFrac: start.dx,
                                                      topFrac: start.dy,
                                                      rightFrac: end.dx,
                                                      bottomFrac: end.dy,
                                                      pageNumber:
                                                          _applyBoxToAllPages
                                                          ? null
                                                          : _currentPreviewPage,
                                                    ).normalized();
                                                    if ((box.rightFrac -
                                                                box.leftFrac) >
                                                            0.015 &&
                                                        (box.bottomFrac -
                                                                box.topFrac) >
                                                            0.015) {
                                                      _manualBlankBoxes.add(
                                                        box,
                                                      );
                                                      _scheduleCleanedPreviewRefresh();
                                                    }
                                                  }
                                                  setState(() {
                                                    _dragStartFrac = null;
                                                    _dragCurrentFrac = null;
                                                  });
                                                }
                                              : null,
                                          child: Stack(
                                            fit: StackFit.expand,
                                            children: [
                                              // Base Before (or full After when split disabled)
                                              Image.memory(
                                                (_showBeforeAfterSplit ||
                                                        !hasCleaned)
                                                    ? _activePreviewPage!
                                                          .imageBytes
                                                    : _cleanedPreviewBytes!,
                                                fit: BoxFit.fill,
                                              ),

                                              // Before/After Right Split Pane
                                              if (_showBeforeAfterSplit &&
                                                  hasCleaned)
                                                ClipRect(
                                                  clipper: _RightHalfClipper(
                                                    _splitFraction,
                                                  ),
                                                  child: Image.memory(
                                                    _cleanedPreviewBytes!,
                                                    fit: BoxFit.fill,
                                                  ),
                                                ),

                                              // Custom Blank Boxes visual overlays
                                              for (final box in visibleBoxes)
                                                Positioned(
                                                  left: box.leftFrac * w,
                                                  top: box.topFrac * h,
                                                  width:
                                                      (box.rightFrac -
                                                          box.leftFrac) *
                                                      w,
                                                  height:
                                                      (box.bottomFrac -
                                                          box.topFrac) *
                                                      h,
                                                  child: Container(
                                                    decoration: BoxDecoration(
                                                      color: Colors.white
                                                          .withValues(
                                                            alpha: 0.55,
                                                          ),
                                                      border: Border.all(
                                                        color:
                                                            AppColors.pdfRed,
                                                        width: 1.3,
                                                      ),
                                                    ),
                                                  ),
                                                ),

                                              if (_dragStartFrac != null &&
                                                  _dragCurrentFrac != null)
                                                Positioned(
                                                  left:
                                                      math.min(
                                                        _dragStartFrac!.dx,
                                                        _dragCurrentFrac!.dx,
                                                      ) *
                                                      w,
                                                  top:
                                                      math.min(
                                                        _dragStartFrac!.dy,
                                                        _dragCurrentFrac!.dy,
                                                      ) *
                                                      h,
                                                  width:
                                                      (_dragStartFrac!.dx -
                                                              _dragCurrentFrac!
                                                                  .dx)
                                                          .abs() *
                                                      w,
                                                  height:
                                                      (_dragStartFrac!.dy -
                                                              _dragCurrentFrac!
                                                                  .dy)
                                                          .abs() *
                                                      h,
                                                  child: Container(
                                                    decoration: BoxDecoration(
                                                      color: Colors.white
                                                          .withValues(
                                                            alpha: 0.72,
                                                          ),
                                                      border: Border.all(
                                                        color: AppColors
                                                            .indigoPrimary,
                                                        width: 1.8,
                                                      ),
                                                    ),
                                                  ),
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
                                                        : AppColors
                                                              .indigoPrimary
                                                              .withValues(
                                                                alpha: 0.14,
                                                              ),
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 8,
                                                    ),
                                                    alignment: _flutterAlign(
                                                      _alignment,
                                                    ),
                                                    child: headerPreview.isEmpty
                                                        ? null
                                                        : Text(
                                                            headerPreview,
                                                            maxLines: 1,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                            style: TextStyle(
                                                              color: Color(
                                                                _textColorValue,
                                                              ),
                                                              fontSize:
                                                                  (_fontSize *
                                                                          0.72)
                                                                      .clamp(
                                                                        7.0,
                                                                        16.0,
                                                                      ),
                                                              fontWeight:
                                                                  _isBold
                                                                  ? FontWeight
                                                                        .bold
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
                                                        : AppColors
                                                              .indigoPrimary
                                                              .withValues(
                                                                alpha: 0.14,
                                                              ),
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 8,
                                                    ),
                                                    alignment: _flutterAlign(
                                                      _alignment,
                                                    ),
                                                    child: footerPreview.isEmpty
                                                        ? null
                                                        : Text(
                                                            footerPreview,
                                                            maxLines: 1,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                            style: TextStyle(
                                                              color: Color(
                                                                _textColorValue,
                                                              ),
                                                              fontSize:
                                                                  (_fontSize *
                                                                          0.72)
                                                                      .clamp(
                                                                        7.0,
                                                                        16.0,
                                                                      ),
                                                              fontWeight:
                                                                  _isBold
                                                                  ? FontWeight
                                                                        .bold
                                                                  : FontWeight
                                                                        .normal,
                                                            ),
                                                          ),
                                                  ),
                                                ),

                                              // Draggable Before | After vertical divider
                                              if (_showBeforeAfterSplit &&
                                                  hasCleaned &&
                                                  !_isDrawBoxMode)
                                                Positioned(
                                                  left: (_splitFraction * w - 14)
                                                      .clamp(0.0, w - 28),
                                                  top: 0,
                                                  bottom: 0,
                                                  width: 28,
                                                  child: GestureDetector(
                                                    behavior:
                                                        HitTestBehavior.opaque,
                                                    onHorizontalDragUpdate: (d) {
                                                      setState(() {
                                                        _splitFraction =
                                                            (_splitFraction +
                                                                    d.delta.dx /
                                                                        w)
                                                                .clamp(
                                                                  0.05,
                                                                  0.95,
                                                                );
                                                      });
                                                    },
                                                    child: Center(
                                                      child: Container(
                                                        width: 3,
                                                        color: AppColors
                                                            .scannerEmerald,
                                                      ),
                                                    ),
                                                  ),
                                                ),

                                              if (_showBeforeAfterSplit &&
                                                  hasCleaned)
                                                Positioned(
                                                  left: 8,
                                                  top: math.max(8, topH + 4),
                                                  child: _SplitBadge(
                                                    label: 'BEFORE',
                                                    color: Colors.black54,
                                                  ),
                                                ),
                                              if (_showBeforeAfterSplit &&
                                                  hasCleaned)
                                                Positioned(
                                                  right: 8,
                                                  top: math.max(8, topH + 4),
                                                  child: _SplitBadge(
                                                    label: 'AFTER',
                                                    color: AppColors
                                                        .scannerEmerald,
                                                  ),
                                                ),

                                              // Draggable Top Header Guide Bar
                                              if (!_isDrawBoxMode)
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
                                                                    d.delta.dy /
                                                                        h)
                                                                .clamp(
                                                                  0.0,
                                                                  0.25,
                                                                );
                                                      });
                                                      _scheduleCleanedPreviewRefresh();
                                                    },
                                                    child: _GuideBar(
                                                      color: AppColors.pdfRed,
                                                      label:
                                                          'Header ${(_topFraction * 100).round()}%',
                                                    ),
                                                  ),
                                                ),

                                              // Draggable Bottom Footer Guide Bar
                                              if (!_isDrawBoxMode)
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
                                                                    d.delta.dy /
                                                                        h)
                                                                .clamp(
                                                                  0.0,
                                                                  0.25,
                                                                );
                                                      });
                                                      _scheduleCleanedPreviewRefresh();
                                                    },
                                                    child: _GuideBar(
                                                      color: AppColors
                                                          .indigoPrimary,
                                                      label:
                                                          'Footer ${(_bottomFraction * 100).round()}%',
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                FilterChip(
                                  avatar: Icon(
                                    _isDrawBoxMode
                                        ? Icons.crop_free_rounded
                                        : Icons.highlight_alt_rounded,
                                    size: 16,
                                  ),
                                  label: Text(
                                    _isDrawBoxMode
                                        ? 'Drawing Blank Box (Drag Page)'
                                        : 'Draw Blank Box',
                                  ),
                                  selected: _isDrawBoxMode,
                                  onSelected: (v) =>
                                      setState(() => _isDrawBoxMode = v),
                                ),
                                FilterChip(
                                  avatar: const Icon(
                                    Icons.compare_rounded,
                                    size: 16,
                                  ),
                                  label: const Text('Before / After Split'),
                                  selected: _showBeforeAfterSplit,
                                  onSelected: (v) =>
                                      setState(() => _showBeforeAfterSplit = v),
                                ),
                                if (_manualBlankBoxes.isNotEmpty)
                                  ActionChip(
                                    avatar: const Icon(
                                      Icons.undo_rounded,
                                      size: 16,
                                    ),
                                    label: Text(
                                      'Undo Box (${_manualBlankBoxes.length})',
                                    ),
                                    onPressed: () {
                                      setState(() => _manualBlankBoxes.removeLast());
                                      _scheduleCleanedPreviewRefresh();
                                    },
                                  ),
                                if (_manualBlankBoxes.isNotEmpty)
                                  ActionChip(
                                    avatar: const Icon(
                                      Icons.clear_all_rounded,
                                      size: 16,
                                    ),
                                    label: const Text('Clear Boxes'),
                                    onPressed: () {
                                      setState(() => _manualBlankBoxes.clear());
                                      _scheduleCleanedPreviewRefresh();
                                    },
                                  ),
                              ],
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
                              onChanged: (v) {
                                setState(() => _topFraction = v);
                                _scheduleCleanedPreviewRefresh();
                              },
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
                              onChanged: (v) {
                                setState(() => _bottomFraction = v);
                                _scheduleCleanedPreviewRefresh();
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // 2b. Built-in Watermark Blanker & Manual Box Eraser Card
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.auto_fix_high_rounded,
                                  color: AppColors.indigoPrimary,
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Watermark Blank / Remover & Eraser',
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              title: const Text('Remove / Blank Watermark'),
                              subtitle: const Text(
                                'Turns faint grey or colored diagonal/center watermarks pure #FFFFFF while keeping dark question/answer text sharp',
                              ),
                              value: _removeWatermark,
                              onChanged: (v) {
                                setState(() => _removeWatermark = v);
                                _scheduleCleanedPreviewRefresh();
                              },
                            ),
                            if (_removeWatermark) ...[
                              Text(
                                'Watermark Removal Strength (${(_watermarkStrength * 100).round()}%)',
                                style: theme.textTheme.labelMedium,
                              ),
                              Slider(
                                value: _watermarkStrength,
                                min: 0.1,
                                max: 1.0,
                                divisions: 18,
                                onChanged: (v) {
                                  setState(() => _watermarkStrength = v);
                                  _scheduleCleanedPreviewRefresh();
                                },
                              ),
                            ],
                            const Divider(height: 12),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              title: const Text(
                                'Apply Custom Blank Boxes to All Pages',
                              ),
                              subtitle: Text(
                                _applyBoxToAllPages
                                    ? 'Drawn whiteout boxes repeat across every targeted page'
                                    : 'Drawn whiteout boxes apply only on Page $_currentPreviewPage',
                              ),
                              value: _applyBoxToAllPages,
                              onChanged: (v) =>
                                  setState(() => _applyBoxToAllPages = v),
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
                              onSelectionChanged: (sel) {
                                setState(() => _mode = sel.first);
                                _scheduleCleanedPreviewRefresh();
                              },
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
                                  label: const Text('Save Clean PDF'),
                                ),
                                FilledButton.tonalIcon(
                                  onPressed: _isBusy
                                      ? null
                                      : _directExportToHindiWord,
                                  icon: const Icon(Icons.description_rounded),
                                  label: const Text(
                                    'Direct Export to Hindi Word (.docx)',
                                  ),
                                ),
                                OutlinedButton.icon(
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
                                      if (rec.fileType.toLowerCase() == 'pdf')
                                        IconButton(
                                          tooltip: 'Convert to Hindi Word (.docx)',
                                          icon: const Icon(
                                            Icons.description_rounded,
                                            color: AppColors.imageBlue,
                                          ),
                                          onPressed: () {
                                            Navigator.of(context).push(
                                              MaterialPageRoute<void>(
                                                builder: (_) => PdfToWordScreen(
                                                  initialPdfPath: rec.filePath,
                                                  initialTitle:
                                                      '${rec.title}_Word',
                                                  initialTopIgnoreFraction:
                                                      _mode ==
                                                              HeaderFooterActionMode
                                                                  .addOnly
                                                          ? 0.0
                                                          : _topFraction,
                                                  initialBottomIgnoreFraction:
                                                      _mode ==
                                                              HeaderFooterActionMode
                                                                  .addOnly
                                                          ? 0.0
                                                          : _bottomFraction,
                                                ),
                                              ),
                                            );
                                          },
                                        ),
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
        _imageInputs = const [];
        _totalPages = count;
        _currentPreviewPage = 1;
        _cleanedPreviewBytes = null;
        _manualBlankBoxes.clear();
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
      final imageRefs =
          <({int pageNumber, String path, double widthPt, double heightPt})>[];
      EditableMarginPage? firstPreview;

      for (var i = 0; i < picked.length; i++) {
        final filePath = picked[i].path;
        final bytes = await File(filePath).readAsBytes();
        final decoded = await decodeImageFromList(bytes);
        final w = decoded.width.toDouble();
        final h = decoded.height.toDouble();
        decoded.dispose();
        final scaleToA4W = PdfPageFormat.a4.width / math.max(1.0, w);
        final heightPt = h * scaleToA4W;
        imageRefs.add((
          pageNumber: i + 1,
          path: filePath,
          widthPt: PdfPageFormat.a4.width,
          heightPt: heightPt,
        ));
        if (i == 0) {
          firstPreview = EditableMarginPage(
            pageNumber: 1,
            imageBytes: bytes,
            widthPt: PdfPageFormat.a4.width,
            heightPt: heightPt,
          );
        }
      }

      if (!mounted || firstPreview == null) return;
      _titleCtrl.text =
          '${p.basenameWithoutExtension(picked.first.path)}_edited';
      setState(() {
        _isPdfInput = false;
        _pdfPath = null;
        _imageInputs = imageRefs;
        _totalPages = imageRefs.length;
        _currentPreviewPage = 1;
        _activePreviewPage = firstPreview;
        _cleanedPreviewBytes = null;
        _manualBlankBoxes.clear();
        _savedOutputs = const <HistoryRecord>[];
      });
      if (_autoMatchBackground) {
        await _refreshSampledColor(firstPreview.imageBytes);
      }
      await _refreshCleanedPreviewNow();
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
        await _refreshCleanedPreviewNow();
      } finally {
        if (mounted) setState(() => _isBusy = false);
      }
    } else if (pageNumber >= 1 && pageNumber <= _imageInputs.length) {
      final refMeta = _imageInputs[pageNumber - 1];
      final bytes = await File(refMeta.path).readAsBytes();
      final editable = EditableMarginPage(
        pageNumber: pageNumber,
        imageBytes: bytes,
        widthPt: refMeta.widthPt,
        heightPt: refMeta.heightPt,
      );
      if (!mounted) return;
      setState(() {
        _currentPreviewPage = pageNumber;
        _activePreviewPage = editable;
      });
      if (_autoMatchBackground) {
        await _refreshSampledColor(editable.imageBytes);
      }
      await _refreshCleanedPreviewNow();
    }
  }

  void _scheduleCleanedPreviewRefresh() {
    _previewDebounce?.cancel();
    _previewDebounce = Timer(const Duration(milliseconds: 140), () {
      _refreshCleanedPreviewNow();
    });
  }

  Future<void> _refreshCleanedPreviewNow() async {
    final active = _activePreviewPage;
    if (active == null || !mounted) return;
    final hasAnyCleaning =
        _removeWatermark ||
        _manualBlankBoxes.any(
          (b) => b.pageNumber == null || b.pageNumber == _currentPreviewPage,
        ) ||
        (_mode != HeaderFooterActionMode.addOnly &&
            (_topFraction > 0.001 || _bottomFraction > 0.001));

    if (!hasAnyCleaning) {
      if (mounted) setState(() => _cleanedPreviewBytes = null);
      return;
    }

    try {
      final bytes = await ref
          .read(headerFooterEditorServiceProvider)
          .renderCleanedPreviewPage(
            imageBytes: active.imageBytes,
            config: _buildCurrentConfig(),
            pageNumber: _currentPreviewPage,
          );
      if (!mounted) return;
      if (_activePreviewPage?.pageNumber == active.pageNumber) {
        setState(() => _cleanedPreviewBytes = bytes);
      }
    } catch (_) {
      // Keep existing preview gracefully on intermediate drag updates.
    }
  }

  HeaderFooterEditorConfig _buildCurrentConfig() {
    return HeaderFooterEditorConfig(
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
      removeWatermark: _removeWatermark,
      watermarkStrength: _watermarkStrength,
      manualBlankBoxes: List<ManualBlankBox>.unmodifiable(_manualBlankBoxes),
    );
  }

  Future<void> _directExportToHindiWord() async {
    if (_activePreviewPage == null) return;
    final baseTitle = _titleCtrl.text.trim().isEmpty
        ? 'Cleaned_Hindi_Word'
        : '${_titleCtrl.text.trim()}_Word';
    final effectiveTop = _mode == HeaderFooterActionMode.addOnly
        ? 0.0
        : _topFraction;
    final effectiveBottom = _mode == HeaderFooterActionMode.addOnly
        ? 0.0
        : _bottomFraction;

    // Fast digital path: when editing a PDF without pixel watermark cleaning,
    // pass the original PDF + ignored header/footer fractions + manual blank
    // boxes so digital Hindi PDFs convert with zero OCR degradation, while
    // scanned/KrutiDev PDFs still auto-trigger Devanagari OCR inside PdfToWord.
    if (_isPdfInput &&
        !_removeWatermark &&
        _scopeMode == PageScopeMode.allPages &&
        _pdfPath != null) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PdfToWordScreen(
            initialPdfPath: _pdfPath,
            initialTitle: baseTitle,
            initialTopIgnoreFraction: effectiveTop,
            initialBottomIgnoreFraction: effectiveBottom,
            initialBlankBoxes: List<ManualBlankBox>.unmodifiable(
              _manualBlankBoxes,
            ),
          ),
        ),
      );
      return;
    }

    // Watermark-cleaned / custom-range / image batch path: produce cleaned pages
    // first, save clean PDF if desired or stream directly to Devanagari OCR -> .docx.
    setState(() {
      _isBusy = true;
      _busyMessage = 'Cleaning pages for Hindi Word export...';
      _progressCurrent = 0;
      _progressTotal = _totalPages;
    });

    try {
      final config = _buildCurrentConfig();
      final service = ref.read(headerFooterEditorServiceProvider);
      final result = _isPdfInput
          ? await service.processPdfToDisk(
              pdfPath: _pdfPath!,
              config: config,
              format: HeaderFooterOutputFormat.jpg,
              onProgress: (c, t, msg) {
                if (!mounted) return;
                setState(() {
                  _progressCurrent = c;
                  _progressTotal = t;
                  _busyMessage = msg;
                });
              },
            )
          : await service.processImageFilesToDisk(
              imageInputs: _imageInputs
                  .map(
                    (e) => (path: e.path, widthPt: e.widthPt, heightPt: e.heightPt),
                  )
                  .toList(growable: false),
              config: config,
              format: HeaderFooterOutputFormat.jpg,
              onProgress: (c, t, msg) {
                if (!mounted) return;
                setState(() {
                  _progressCurrent = c;
                  _progressTotal = t;
                  _busyMessage = msg;
                });
              },
            );

      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _progressCurrent = null;
        _progressTotal = null;
      });

      final diskPagePaths = result.outputImageFiles
          .map((e) => (pageNumber: e.pageNumber, imagePath: e.file.path))
          .toList(growable: false);

      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PdfToWordScreen(
            initialCleanedImagePaths: diskPagePaths,
            initialOwnedTempDir: result.stagingDirPath,
            initialTitle: baseTitle,
            initialTopIgnoreFraction: effectiveTop,
            initialBottomIgnoreFraction: effectiveBottom,
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isBusy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not prepare Word export: $e')),
      );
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

    String? stagingDirToClean;
    try {
      final config = _buildCurrentConfig();

      final service = ref.read(headerFooterEditorServiceProvider);
      final result = _isPdfInput
          ? await service.processPdfToDisk(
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
          : await service.processImageFilesToDisk(
              imageInputs: _imageInputs
                  .map(
                    (e) => (path: e.path, widthPt: e.widthPt, heightPt: e.heightPt),
                  )
                  .toList(growable: false),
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
      stagingDirToClean = result.stagingDirPath;

      final baseTitle = _titleCtrl.text.trim().isEmpty
          ? 'Edited_Header_Footer'
          : _titleCtrl.text.trim();
      final saver = ref.read(fileSaveServiceProvider);
      final savedList = <HistoryRecord>[];

      if (format == HeaderFooterOutputFormat.pdf &&
          result.outputPdfFile != null) {
        savedList.add(
          await saver.saveStreamedFile(
            sourceFile: result.outputPdfFile!,
            title: baseTitle,
            extension: 'pdf',
            toolName: 'Header & Footer Editor',
            subFolder: 'HeaderFooterEditor',
          ),
        );
      } else {
        for (final pageImg in result.outputImageFiles) {
          savedList.add(
            await saver.saveStreamedFile(
              sourceFile: pageImg.file,
              title: result.outputImageFiles.length == 1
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
      if (stagingDirToClean != null) {
        final d = Directory(stagingDirToClean);
        if (await d.exists()) {
          try {
            await d.delete(recursive: true);
          } catch (_) {}
        }
      }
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

class _RightHalfClipper extends CustomClipper<Rect> {
  const _RightHalfClipper(this.splitFraction);

  final double splitFraction;

  @override
  Rect getClip(Size size) {
    final startX = (size.width * splitFraction).clamp(0.0, size.width);
    return Rect.fromLTRB(startX, 0, size.width, size.height);
  }

  @override
  bool shouldReclip(_RightHalfClipper oldClipper) {
    return oldClipper.splitFraction != splitFraction;
  }
}

class _SplitBadge extends StatelessWidget {
  const _SplitBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 9,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}
