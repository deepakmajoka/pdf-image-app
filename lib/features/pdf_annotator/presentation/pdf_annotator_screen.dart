import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/database/history_db.dart';
import '../../../core/services/file_save_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/pdf_error_helper.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/progress_overlay.dart';
import '../../home/providers/history_provider.dart';
import '../../pdf_advanced/services/pdf_advanced_service.dart';
import '../../pdf_toolkit/services/pdf_toolkit_service.dart';
import '../services/pdf_annotator_service.dart';

/// Interactive Offline PDF Highlighter, Fine Pen, Eraser & Sticky Note tool.
class PdfAnnotatorScreen extends ConsumerStatefulWidget {
  const PdfAnnotatorScreen({super.key});

  @override
  ConsumerState<PdfAnnotatorScreen> createState() => _PdfAnnotatorScreenState();
}

class _PdfAnnotatorScreenState extends ConsumerState<PdfAnnotatorScreen> {
  final TextEditingController _nameController = TextEditingController();

  String? _pdfPath;
  int _pageCount = 0;
  int _currentPage = 1;
  PdfPageRaster? _currentRaster;

  PdfAnnotatorTool _activeTool = PdfAnnotatorTool.highlighter;
  HighlightColorPreset _highlightPreset = HighlightColorPreset.yellow;
  PenColorPreset _penPreset = PenColorPreset.indigo;

  final Map<int, List<AnnotationStroke>> _strokesByPage =
      <int, List<AnnotationStroke>>{};
  final Map<int, List<StickyCallout>> _calloutsByPage =
      <int, List<StickyCallout>>{};

  AnnotationStroke? _inProgressStroke;
  bool _isBusy = false;
  String _busyMessage = 'Rendering PDF page...';
  int? _progressCurrent;
  int? _progressTotal;
  HistoryRecord? _savedRecord;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  List<AnnotationStroke> get _currentStrokes =>
      _strokesByPage[_currentPage] ?? const <AnnotationStroke>[];

  List<StickyCallout> get _currentCallouts =>
      _calloutsByPage[_currentPage] ?? const <StickyCallout>[];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      bottomNavigationBar: const AdBannerFooter(),
      appBar: AppBar(
        title: const Text('PDF Highlighter & Markup'),
        actions: [
          if (_pdfPath != null) ...[
            IconButton(
              tooltip: 'Undo last stroke',
              onPressed: _currentStrokes.isEmpty ? null : _undoLastStroke,
              icon: const Icon(Icons.undo_rounded),
            ),
            IconButton(
              tooltip: 'Clear page annotations',
              onPressed: (_currentStrokes.isEmpty && _currentCallouts.isEmpty)
                  ? null
                  : _clearCurrentPage,
              icon: const Icon(Icons.layers_clear_outlined),
            ),
          ],
        ],
      ),
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                // Top Bar: Pick PDF + Page Switcher + Tool Ribbon
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: FilledButton.tonalIcon(
                                  onPressed: _isBusy ? null : _pickPdf,
                                  icon: const Icon(Icons.picture_as_pdf_rounded),
                                  label: Text(
                                    _pdfPath == null
                                        ? 'Choose PDF to Annotate'
                                        : 'Change PDF',
                                  ),
                                ),
                              ),
                              if (_pdfPath != null) ...[
                                const SizedBox(width: 8),
                                FilledButton.icon(
                                  onPressed: _isBusy ? null : _exportPdf,
                                  icon: const Icon(Icons.save_alt_rounded),
                                  label: const Text('Save PDF'),
                                ),
                              ],
                            ],
                          ),
                          if (_pdfPath != null) ...[
                            const SizedBox(height: 8),
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (final tool in PdfAnnotatorTool.values) ...[
                                    ChoiceChip(
                                      avatar: Icon(_iconForTool(tool), size: 16),
                                      label: Text(tool.label),
                                      selected: _activeTool == tool,
                                      onSelected: (_) =>
                                          setState(() => _activeTool = tool),
                                    ),
                                    const SizedBox(width: 6),
                                  ],
                                ],
                              ),
                            ),
                            if (_activeTool == PdfAnnotatorTool.highlighter)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Row(
                                  children: [
                                    Text(
                                      'Highlight: ',
                                      style: theme.textTheme.labelMedium,
                                    ),
                                    const SizedBox(width: 6),
                                    for (final preset
                                        in HighlightColorPreset.values) ...[
                                      _ColorSwatchChip(
                                        color: Color(preset.colorValue),
                                        label: preset.label,
                                        selected: _highlightPreset == preset,
                                        onTap: () => setState(
                                          () => _highlightPreset = preset,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                    ],
                                  ],
                                ),
                              ),
                            if (_activeTool == PdfAnnotatorTool.pen)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Row(
                                  children: [
                                    Text(
                                      'Pen Ink: ',
                                      style: theme.textTheme.labelMedium,
                                    ),
                                    const SizedBox(width: 6),
                                    for (final preset
                                        in PenColorPreset.values) ...[
                                      _ColorSwatchChip(
                                        color: Color(preset.colorValue),
                                        label: preset.label,
                                        selected: _penPreset == preset,
                                        onTap: () =>
                                            setState(() => _penPreset = preset),
                                      ),
                                      const SizedBox(width: 8),
                                    ],
                                  ],
                                ),
                              ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),

                // Main Interactive Canvas
                Expanded(
                  child: _currentRaster == null
                      ? const EmptyStateView(
                          icon: Icons.draw_rounded,
                          title: 'Highlight, Draw & Add Notes Offline',
                          subtitle:
                              'Open any local PDF to draw translucent Yellow/Green/Pink highlights, fine pen notes, erase strokes, or pin sticky callouts.',
                        )
                      : Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 4,
                          ),
                          child: Center(
                            child: AspectRatio(
                              aspectRatio: _currentRaster!.widthPt /
                                  math.max(1.0, _currentRaster!.heightPt),
                              child: LayoutBuilder(
                                builder: (context, constraints) {
                                  final w = constraints.maxWidth;
                                  final h = constraints.maxHeight;
                                  return GestureDetector(
                                    onTapUp: _activeTool ==
                                            PdfAnnotatorTool.callout
                                        ? (details) => _handleTapPlaceCallout(
                                            details.localPosition,
                                            w,
                                            h,
                                          )
                                        : (_activeTool ==
                                                  PdfAnnotatorTool.eraser
                                              ? (details) => _eraseAt(
                                                  details.localPosition,
                                                  w,
                                                  h,
                                                )
                                              : null),
                                    onPanStart:
                                        (_activeTool ==
                                                    PdfAnnotatorTool
                                                        .highlighter ||
                                                _activeTool ==
                                                    PdfAnnotatorTool.pen ||
                                                _activeTool ==
                                                    PdfAnnotatorTool.eraser)
                                            ? (details) => _onPanStart(
                                                details.localPosition,
                                                w,
                                                h,
                                              )
                                            : null,
                                    onPanUpdate:
                                        (_activeTool ==
                                                    PdfAnnotatorTool
                                                        .highlighter ||
                                                _activeTool ==
                                                    PdfAnnotatorTool.pen ||
                                                _activeTool ==
                                                    PdfAnnotatorTool.eraser)
                                            ? (details) => _onPanUpdate(
                                                details.localPosition,
                                                w,
                                                h,
                                              )
                                            : null,
                                    onPanEnd: (_) => _onPanEnd(),
                                    child: Container(
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: colorScheme.outlineVariant,
                                        ),
                                        boxShadow: const [
                                          BoxShadow(
                                            blurRadius: 8,
                                            color: Colors.black12,
                                          ),
                                        ],
                                      ),
                                      clipBehavior: Clip.antiAlias,
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          Image.memory(
                                            _currentRaster!.imageBytes,
                                            fit: BoxFit.fill,
                                          ),
                                          CustomPaint(
                                            painter: _CanvasStrokesPainter(
                                              strokes: _currentStrokes,
                                              activeStroke: _inProgressStroke,
                                            ),
                                          ),
                                          for (final callout in _currentCallouts)
                                            Positioned(
                                              left: callout.xNorm.clamp(
                                                    0.02,
                                                    0.72,
                                                  ) *
                                                  w,
                                              top: callout.yNorm.clamp(
                                                    0.02,
                                                    0.85,
                                                  ) *
                                                  h,
                                              child: GestureDetector(
                                                onTap: () =>
                                                    _editCallout(callout),
                                                onPanUpdate: (d) => _moveCallout(
                                                  callout,
                                                  d.delta,
                                                  w,
                                                  h,
                                                ),
                                                child: Container(
                                                  constraints: BoxConstraints(
                                                    maxWidth: math.min(
                                                      165,
                                                      w * 0.38,
                                                    ),
                                                  ),
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 6,
                                                      ),
                                                  decoration: BoxDecoration(
                                                    color: Color(
                                                      callout.colorValue,
                                                    ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          6,
                                                        ),
                                                    border: Border.all(
                                                      color: AppColors
                                                          .securityAmber,
                                                    ),
                                                    boxShadow: const [
                                                      BoxShadow(
                                                        blurRadius: 4,
                                                        color: Colors.black26,
                                                      ),
                                                    ],
                                                  ),
                                                  child: Text(
                                                    callout.text,
                                                    style: const TextStyle(
                                                      fontSize: 11,
                                                      color: Color(0xFF1E293B),
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                                  ),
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
                ),

                // Bottom Page Nav / Export Action Result
                if (_pdfPath != null)
                  Container(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
                    decoration: BoxDecoration(
                      color: colorScheme.surface,
                      border: Border(
                        top: BorderSide(color: colorScheme.outlineVariant),
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            IconButton(
                              onPressed: _currentPage > 1 && !_isBusy
                                  ? () => _loadPage(_currentPage - 1)
                                  : null,
                              icon: const Icon(Icons.chevron_left_rounded),
                            ),
                            Text(
                              'Page $_currentPage of $_pageCount',
                              style: theme.textTheme.labelLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            IconButton(
                              onPressed: _currentPage < _pageCount && !_isBusy
                                  ? () => _loadPage(_currentPage + 1)
                                  : null,
                              icon: const Icon(Icons.chevron_right_rounded),
                            ),
                          ],
                        ),
                        if (_savedRecord != null)
                          Wrap(
                            spacing: 8,
                            children: [
                              ActionChip(
                                avatar: const Icon(
                                  Icons.open_in_new_rounded,
                                  size: 16,
                                ),
                                label: const Text('Open Annotated PDF'),
                                onPressed: () => ref
                                    .read(fileSaveServiceProvider)
                                    .openFile(_savedRecord!),
                              ),
                              ActionChip(
                                avatar: const Icon(Icons.share_rounded, size: 16),
                                label: const Text('Share'),
                                onPressed: () => ref
                                    .read(fileSaveServiceProvider)
                                    .shareFile(_savedRecord!),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
              ],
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

  IconData _iconForTool(PdfAnnotatorTool tool) {
    return switch (tool) {
      PdfAnnotatorTool.highlighter => Icons.highlight_rounded,
      PdfAnnotatorTool.pen => Icons.edit_rounded,
      PdfAnnotatorTool.callout => Icons.sticky_note_2_outlined,
      PdfAnnotatorTool.eraser => Icons.auto_fix_off_rounded,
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
      _busyMessage = 'Validating PDF...';
    });

    try {
      await PdfErrorHelper.validatePdfFile(path);
      final count = await ref.read(pdfAdvancedServiceProvider).getPageCount(path);
      if (!mounted) return;
      _nameController.text =
          '${p.basenameWithoutExtension(path)}_annotated';
      setState(() {
        _pdfPath = path;
        _pageCount = count;
        _currentPage = 1;
        _strokesByPage.clear();
        _calloutsByPage.clear();
        _savedRecord = null;
      });
      await _loadPage(1);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isBusy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(PdfErrorHelper.friendlyMessage(e))),
      );
    }
  }

  Future<void> _loadPage(int pageNumber) async {
    final path = _pdfPath;
    if (path == null) return;
    setState(() {
      _isBusy = true;
      _busyMessage = 'Rendering page $pageNumber...';
    });
    try {
      final raster = await ref
          .read(pdfAdvancedServiceProvider)
          .renderPageForEditor(path, pageNumber, dpi: 160);
      if (!mounted) return;
      setState(() {
        _currentPage = pageNumber;
        _currentRaster = raster;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not load page: $e')),
      );
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  void _onPanStart(Offset pos, double w, double h) {
    final norm = Offset((pos.dx / w).clamp(0.0, 1.0), (pos.dy / h).clamp(0.0, 1.0));
    if (_activeTool == PdfAnnotatorTool.eraser) {
      _eraseAt(pos, w, h);
      return;
    }
    final isHigh = _activeTool == PdfAnnotatorTool.highlighter;
    setState(() {
      _inProgressStroke = AnnotationStroke(
        points: <Offset>[norm],
        isHighlighter: isHigh,
        colorValue: isHigh ? _highlightPreset.colorValue : _penPreset.colorValue,
        widthFraction: isHigh ? 0.030 : 0.0045,
      );
    });
  }

  void _onPanUpdate(Offset pos, double w, double h) {
    if (_activeTool == PdfAnnotatorTool.eraser) {
      _eraseAt(pos, w, h);
      return;
    }
    final active = _inProgressStroke;
    if (active == null) return;
    final norm = Offset((pos.dx / w).clamp(0.0, 1.0), (pos.dy / h).clamp(0.0, 1.0));
    setState(() {
      _inProgressStroke = AnnotationStroke(
        points: <Offset>[...active.points, norm],
        isHighlighter: active.isHighlighter,
        colorValue: active.colorValue,
        widthFraction: active.widthFraction,
      );
    });
  }

  void _onPanEnd() {
    final active = _inProgressStroke;
    if (active == null) return;
    setState(() {
      final list = _strokesByPage.putIfAbsent(
        _currentPage,
        () => <AnnotationStroke>[],
      );
      list.add(active);
      _inProgressStroke = null;
      _savedRecord = null;
    });
  }

  void _eraseAt(Offset pos, double w, double h) {
    final norm = Offset((pos.dx / w).clamp(0.0, 1.0), (pos.dy / h).clamp(0.0, 1.0));
    const threshold = 0.045;
    final strokes = _strokesByPage[_currentPage];
    if (strokes == null || strokes.isEmpty) return;

    final remaining = strokes.where((stroke) {
      for (final pt in stroke.points) {
        if ((pt - norm).distance <= threshold) {
          return false;
        }
      }
      return true;
    }).toList();

    if (remaining.length != strokes.length) {
      setState(() {
        _strokesByPage[_currentPage] = remaining;
        _savedRecord = null;
      });
    }
  }

  Future<void> _handleTapPlaceCallout(Offset pos, double w, double h) async {
    final text = await _promptNoteText(title: 'Add Sticky Note Callout');
    if (text == null || text.trim().isEmpty || !mounted) return;
    setState(() {
      final list = _calloutsByPage.putIfAbsent(
        _currentPage,
        () => <StickyCallout>[],
      );
      list.add(
        StickyCallout(
          id: '${DateTime.now().microsecondsSinceEpoch}',
          text: text.trim(),
          xNorm: (pos.dx / w).clamp(0.02, 0.72),
          yNorm: (pos.dy / h).clamp(0.02, 0.85),
        ),
      );
      _savedRecord = null;
    });
  }

  Future<void> _editCallout(StickyCallout callout) async {
    final controller = TextEditingController(text: callout.text);
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit Sticky Note'),
        content: TextField(
          controller: controller,
          maxLines: 3,
          autofocus: true,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            hintText: 'Enter note text...',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('delete'),
            child: const Text('Delete'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('cancel'),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop('save'),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    final nextText = controller.text.trim();
    controller.dispose();
    if (!mounted) return;

    if (action == 'delete') {
      setState(() {
        _calloutsByPage[_currentPage]?.removeWhere((c) => c.id == callout.id);
        _savedRecord = null;
      });
    } else if (action == 'save' && nextText.isNotEmpty) {
      setState(() {
        final list = _calloutsByPage[_currentPage];
        if (list != null) {
          final idx = list.indexWhere((c) => c.id == callout.id);
          if (idx != -1) {
            list[idx] = callout.copyWith(text: nextText);
          }
        }
        _savedRecord = null;
      });
    }
  }

  void _moveCallout(StickyCallout callout, Offset delta, double w, double h) {
    final list = _calloutsByPage[_currentPage];
    if (list == null) return;
    final idx = list.indexWhere((c) => c.id == callout.id);
    if (idx == -1) return;
    setState(() {
      list[idx] = callout.copyWith(
        xNorm: (callout.xNorm + delta.dx / w).clamp(0.02, 0.72),
        yNorm: (callout.yNorm + delta.dy / h).clamp(0.02, 0.85),
      );
      _savedRecord = null;
    });
  }

  Future<String?> _promptNoteText({required String title}) async {
    final controller = TextEditingController();
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          maxLines: 3,
          autofocus: true,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            hintText: 'Write sticky callout note...',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            child: const Text('Add Note'),
          ),
        ],
      ),
    );
    controller.dispose();
    return res;
  }

  void _undoLastStroke() {
    setState(() {
      final list = _strokesByPage[_currentPage];
      if (list != null && list.isNotEmpty) {
        list.removeLast();
        _savedRecord = null;
      }
    });
  }

  void _clearCurrentPage() {
    setState(() {
      _strokesByPage.remove(_currentPage);
      _calloutsByPage.remove(_currentPage);
      _savedRecord = null;
    });
  }

  Future<void> _exportPdf() async {
    final path = _pdfPath;
    if (path == null) return;

    setState(() {
      _isBusy = true;
      _busyMessage = 'Flattening annotated PDF...';
      _progressCurrent = 0;
      _progressTotal = _pageCount;
    });

    try {
      final bytes = await ref
          .read(pdfAnnotatorServiceProvider)
          .exportAnnotatedPdf(
            pdfPath: path,
            strokesByPage: _strokesByPage,
            calloutsByPage: _calloutsByPage,
            onProgress: (current, total) {
              if (!mounted) return;
              setState(() {
                _progressCurrent = current;
                _progressTotal = total;
                _busyMessage = 'Flattening page $current of $total...';
              });
            },
          );

      final title = _nameController.text.trim().isEmpty
          ? 'Annotated_PDF'
          : _nameController.text.trim();
      final record = await ref
          .read(fileSaveServiceProvider)
          .saveBytes(
            bytes: bytes,
            title: title,
            extension: 'pdf',
            toolName: 'PDF Highlighter & Markup',
            subFolder: 'AnnotatedPDFs',
          );
      ref.invalidate(historyListProvider);

      if (!mounted) return;
      setState(() => _savedRecord = record);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Saved "${record.title}.pdf" (${AppFormatters.formatBytes(record.sizeBytes)})',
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

class _ColorSwatchChip extends StatelessWidget {
  const _ColorSwatchChip({
    required this.color,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final Color color;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? Theme.of(context).colorScheme.primary
                : Colors.grey.shade400,
            width: selected ? 2 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircleAvatar(radius: 7, backgroundColor: color),
            const SizedBox(width: 5),
            Text(label, style: Theme.of(context).textTheme.labelSmall),
          ],
        ),
      ),
    );
  }
}

class _CanvasStrokesPainter extends CustomPainter {
  const _CanvasStrokesPainter({
    required this.strokes,
    required this.activeStroke,
  });

  final List<AnnotationStroke> strokes;
  final AnnotationStroke? activeStroke;

  @override
  void paint(Canvas canvas, Size size) {
    final all = <AnnotationStroke>[
      ...strokes,
      if (activeStroke != null) activeStroke!,
    ];

    for (final s in all) {
      if (s.points.isEmpty) continue;
      final paint = Paint()
        ..color = Color(s.colorValue).withValues(
          alpha: s.isHighlighter ? 0.38 : 1.0,
        )
        ..strokeWidth = (s.widthFraction * size.width).clamp(1.5, 42.0)
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;

      final path = Path();
      final first = s.points.first;
      path.moveTo(first.dx * size.width, first.dy * size.height);
      if (s.points.length == 1) {
        path.lineTo(first.dx * size.width + 0.5, first.dy * size.height + 0.5);
      } else {
        for (var i = 1; i < s.points.length; i++) {
          path.lineTo(s.points[i].dx * size.width, s.points[i].dy * size.height);
        }
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _CanvasStrokesPainter oldDelegate) => true;
}
