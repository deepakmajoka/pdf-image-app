import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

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
import '../services/pdf_advanced_service.dart';

/// Sensitive Info Redact (Blackout Tool): draws permanent solid blackout boxes
/// over Aadhaar, phone, address, etc. and exports flattened PDF or JPG.
class SensitiveRedactScreen extends ConsumerStatefulWidget {
  const SensitiveRedactScreen({super.key});

  @override
  ConsumerState<SensitiveRedactScreen> createState() =>
      _SensitiveRedactScreenState();
}

class _SensitiveRedactScreenState extends ConsumerState<SensitiveRedactScreen> {
  final TextEditingController _nameController = TextEditingController();

  // Source state (either Image mode or PDF mode)
  bool _isPdfMode = false;
  String? _pdfPath;
  int _pdfPageCount = 0;
  int _currentPage = 1;

  Uint8List? _activePageImageBytes;
  double _activeAspectRatio = 210 / 297;

  final Map<int, List<RedactionBox>> _boxesByPage = <int, List<RedactionBox>>{};
  Offset? _dragStartNorm;
  Offset? _dragCurrentNorm;

  bool _isProcessing = false;
  String _progressMessage = 'Rendering page...';
  int? _progressCurrent;
  int? _progressTotal;
  HistoryRecord? _savedRecord;
  Uint8List? _lastExportBytes;
  String _lastExportExt = 'pdf';

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  List<RedactionBox> get _currentPageBoxes =>
      _boxesByPage[_currentPage] ?? const <RedactionBox>[];

  int get _totalBoxesCount =>
      _boxesByPage.values.fold<int>(0, (sum, list) => sum + list.length);

  Future<void> _pickImage(ImageSource source) async {
    final allowed = await (source == ImageSource.camera
        ? PermissionService.ensureCameraPermission(context)
        : PermissionService.ensurePhotosReadPermission(context));
    if (!allowed || !mounted) return;

    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(source: source, imageQuality: 96);
      if (picked == null || !mounted) return;

      final bytes = await File(picked.path).readAsBytes();
      final decoded = await decodeImageFromList(bytes);
      final aspect = decoded.width / math.max(decoded.height, 1);
      decoded.dispose();

      if (!mounted) return;
      _nameController.text =
          '${p.basenameWithoutExtension(picked.path)}_redacted';
      setState(() {
        _isPdfMode = false;
        _pdfPath = null;
        _pdfPageCount = 0;
        _currentPage = 1;
        _activePageImageBytes = bytes;
        _activeAspectRatio = aspect;
        _boxesByPage.clear();
        _savedRecord = null;
        _lastExportBytes = null;
      });
    } catch (error) {
      if (mounted) _showSnack('Failed to load image: $error', isError: true);
    }
  }

  Future<void> _pickPdf() async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
      );
      final path = result?.files.single.path;
      if (path == null || !mounted) return;

      setState(() {
        _isProcessing = true;
        _progressMessage = 'Opening PDF for redaction...';
      });

      final service = ref.read(pdfAdvancedServiceProvider);
      final count = await service.getPageCount(path);
      final page1 = await service.renderPageForEditor(path, 1, dpi: 160);

      if (!mounted) return;
      _nameController.text = '${p.basenameWithoutExtension(path)}_redacted';
      setState(() {
        _isPdfMode = true;
        _pdfPath = path;
        _pdfPageCount = count;
        _currentPage = 1;
        _activePageImageBytes = page1?.imageBytes;
        _activeAspectRatio = page1 != null
            ? (page1.widthPt / math.max(page1.heightPt, 1))
            : (210 / 297);
        _boxesByPage.clear();
        _savedRecord = null;
        _lastExportBytes = null;
      });
    } catch (error) {
      if (mounted) {
        _showSnack(PdfErrorHelper.friendlyMessage(error), isError: true);
      }
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _switchPdfPage(int targetPage) async {
    final path = _pdfPath;
    if (path == null || targetPage < 1 || targetPage > _pdfPageCount) return;

    setState(() {
      _isProcessing = true;
      _progressMessage = 'Loading page $targetPage of $_pdfPageCount...';
    });

    try {
      final raster = await ref
          .read(pdfAdvancedServiceProvider)
          .renderPageForEditor(path, targetPage, dpi: 160);
      if (!mounted) return;
      setState(() {
        _currentPage = targetPage;
        _activePageImageBytes = raster?.imageBytes;
        if (raster != null) {
          _activeAspectRatio = raster.widthPt / math.max(raster.heightPt, 1);
        }
      });
    } catch (error) {
      if (mounted) {
        _showSnack(PdfErrorHelper.friendlyMessage(error), isError: true);
      }
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  void _undoBox() {
    final list = _boxesByPage[_currentPage];
    if (list == null || list.isEmpty) return;
    setState(() {
      list.removeLast();
      _savedRecord = null;
      _lastExportBytes = null;
    });
  }

  void _clearPageBoxes() {
    setState(() {
      _boxesByPage.remove(_currentPage);
      _savedRecord = null;
      _lastExportBytes = null;
    });
  }

  Future<void> _exportFlattened({required bool asPdf}) async {
    if (_totalBoxesCount == 0) {
      _showSnack(
        'Draw at least one blackout box over sensitive text first.',
        isError: true,
      );
      return;
    }

    setState(() {
      _isProcessing = true;
      _progressMessage = asPdf
          ? 'Burning permanent blackout into flattened PDF...'
          : 'Burning permanent blackout into flattened JPG...';
      _progressCurrent = null;
      _progressTotal = null;
    });

    try {
      final service = ref.read(pdfAdvancedServiceProvider);
      final title = _nameController.text.trim().isEmpty
          ? 'redacted_${DateTime.now().millisecondsSinceEpoch}'
          : _nameController.text.trim();

      late final Uint8List outBytes;
      late final String ext;

      if (_isPdfMode && asPdf) {
        outBytes = await service.redactPdf(
          pdfPath: _pdfPath!,
          boxesByPage: _boxesByPage,
          title: title,
          onProgress: (current, total) {
            if (!mounted) return;
            setState(() {
              _progressCurrent = current;
              _progressTotal = total;
              _progressMessage = 'Redacting page $current of $total...';
            });
          },
        );
        ext = 'pdf';
      } else if (!_isPdfMode && asPdf) {
        outBytes = await service.redactImageToPdf(
          imageBytes: _activePageImageBytes!,
          boxes: _currentPageBoxes,
          title: title,
        );
        ext = 'pdf';
      } else {
        outBytes = await service.burnRedactionBoxesIntoImage(
          imageBytes: _activePageImageBytes!,
          boxes: _currentPageBoxes,
        );
        ext = 'jpg';
      }

      final record = await ref
          .read(fileSaveServiceProvider)
          .saveBytes(
            bytes: outBytes,
            title: title,
            extension: ext,
            toolName: 'Sensitive Info Redact',
            subFolder: 'RedactedDocs',
          );

      ref.invalidate(historyListProvider);
      ref.invalidate(totalStorageBytesProvider);

      if (!mounted) return;
      setState(() {
        _savedRecord = record;
        _lastExportBytes = outBytes;
        _lastExportExt = ext;
      });
      _showSnack(
        'Saved flattened ${ext.toUpperCase()}: ${record.title}.$ext (${AppFormatters.formatBytes(outBytes.length)})',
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
    final bytes = _lastExportBytes;
    if (bytes == null) return;
    final title = _nameController.text.trim().isEmpty
        ? 'redacted_doc'
        : _nameController.text.trim();
    final res = await ref
        .read(fileSaveServiceProvider)
        .saveToDownloadsOrFiles(
          bytes: bytes,
          fileName: '${AppFormatters.sanitizeFileName(title)}.$_lastExportExt',
        );
    if (!mounted) return;
    _showSnack(
      res.message ?? (res.success ? 'Exported.' : 'Export cancelled.'),
      isError: !res.success && res.message != null,
    );
  }

  Future<void> _shareExport() async {
    if (_savedRecord != null) {
      await ref.read(fileSaveServiceProvider).shareFile(_savedRecord!);
      return;
    }
    final bytes = _lastExportBytes;
    if (bytes == null) return;
    final tempDir = await getTemporaryDirectory();
    final tempFile = File(
      p.join(
        tempDir.path,
        'redacted_${DateTime.now().millisecondsSinceEpoch}.$_lastExportExt',
      ),
    );
    await tempFile.writeAsBytes(bytes, flush: true);
    await SharePlus.instance.share(ShareParams(files: [XFile(tempFile.path)]));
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
            title: const Text('Sensitive Info Redact'),
            actions: [
              if (_currentPageBoxes.isNotEmpty) ...[
                IconButton(
                  tooltip: 'Undo Last Blackout Box',
                  onPressed: _undoBox,
                  icon: const Icon(Icons.undo_rounded),
                ),
                IconButton(
                  tooltip: 'Clear Page Boxes',
                  onPressed: _clearPageBoxes,
                  icon: const Icon(Icons.layers_clear_rounded),
                ),
              ],
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
            children: [
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: _isProcessing ? null : _pickPdf,
                      icon: const Icon(Icons.picture_as_pdf_rounded),
                      label: const Text('Pick PDF'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _isProcessing
                          ? null
                          : () => _pickImage(ImageSource.gallery),
                      icon: const Icon(Icons.photo_library_rounded),
                      label: const Text('Pick Image'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.outlined(
                    tooltip: 'Camera',
                    onPressed: _isProcessing
                        ? null
                        : () => _pickImage(ImageSource.camera),
                    icon: const Icon(Icons.camera_alt_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              if (_activePageImageBytes == null)
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 280),
                  child: Card(
                    child: EmptyStateView(
                      icon: Icons.visibility_off_rounded,
                      badgeIcon: Icons.shield_rounded,
                      accentColor: AppColors.securityAmber,
                      title: 'Permanent Blackout Tool',
                      subtitle:
                          'Draw solid black boxes over Aadhaar numbers, phones, or addresses. Exports a flattened image/PDF so hidden text cannot be copied or selected.',
                      actionLabel: 'Pick PDF or Photo',
                      actionIcon: Icons.add_moderator_rounded,
                      onAction: _pickPdf,
                    ),
                  ),
                )
              else ...[
                // Security notice pill
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.tertiaryContainer.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.verified_user_rounded,
                        size: 18,
                        color: scheme.tertiary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Drag anywhere on the document to black out details • ${_currentPageBoxes.length} box(es) on this page',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),

                if (_isPdfMode && _pdfPageCount > 1) ...[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton.filledTonal(
                        onPressed: _currentPage > 1 && !_isProcessing
                            ? () => _switchPdfPage(_currentPage - 1)
                            : null,
                        icon: const Icon(Icons.chevron_left_rounded),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Text(
                          'Page $_currentPage of $_pdfPageCount',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton.filledTonal(
                        onPressed:
                            _currentPage < _pdfPageCount && !_isProcessing
                            ? () => _switchPdfPage(_currentPage + 1)
                            : null,
                        icon: const Icon(Icons.chevron_right_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                ],

                // Interactive Blackout Drawing Canvas
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: _activeAspectRatio.clamp(0.4, 2.5),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final w = math.max(constraints.maxWidth, 1.0);
                          final h = math.max(constraints.maxHeight, 1.0);

                          Offset toNorm(Offset local) => Offset(
                            (local.dx / w).clamp(0.0, 1.0),
                            (local.dy / h).clamp(0.0, 1.0),
                          );

                          return GestureDetector(
                            onPanStart: (details) {
                              final norm = toNorm(details.localPosition);
                              setState(() {
                                _dragStartNorm = norm;
                                _dragCurrentNorm = norm;
                              });
                            },
                            onPanUpdate: (details) {
                              setState(() {
                                _dragCurrentNorm = toNorm(
                                  details.localPosition,
                                );
                              });
                            },
                            onPanEnd: (_) {
                              final start = _dragStartNorm;
                              final end = _dragCurrentNorm;
                              setState(() {
                                _dragStartNorm = null;
                                _dragCurrentNorm = null;
                                if (start != null && end != null) {
                                  final left = math.min(start.dx, end.dx);
                                  final top = math.min(start.dy, end.dy);
                                  final bw = (start.dx - end.dx).abs();
                                  final bh = (start.dy - end.dy).abs();
                                  if (bw >= 0.015 && bh >= 0.01) {
                                    final list = _boxesByPage.putIfAbsent(
                                      _currentPage,
                                      () => <RedactionBox>[],
                                    );
                                    list.add(
                                      RedactionBox(
                                        left: left,
                                        top: top,
                                        width: bw,
                                        height: bh,
                                        pageNumber: _currentPage,
                                      ),
                                    );
                                    _savedRecord = null;
                                    _lastExportBytes = null;
                                  }
                                }
                              });
                            },
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                Image.memory(
                                  _activePageImageBytes!,
                                  fit: BoxFit.fill,
                                ),
                                CustomPaint(
                                  painter: _RedactionCanvasPainter(
                                    boxes: _currentPageBoxes,
                                    dragStart: _dragStartNorm,
                                    dragCurrent: _dragCurrentNorm,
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
                const SizedBox(height: 14),

                TextField(
                  controller: _nameController,
                  decoration: const InputDecoration(
                    labelText: 'Redacted Output Name',
                    prefixIcon: Icon(Icons.edit_rounded),
                  ),
                ),
                const SizedBox(height: 12),

                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _isProcessing
                            ? null
                            : () => _exportFlattened(asPdf: true),
                        icon: const Icon(Icons.picture_as_pdf_rounded),
                        label: const Text('Export Flattened PDF'),
                      ),
                    ),
                    if (!_isPdfMode || _pdfPageCount == 1) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: _isProcessing
                              ? null
                              : () => _exportFlattened(asPdf: false),
                          icon: const Icon(Icons.image_rounded),
                          label: const Text('Export JPG'),
                        ),
                      ),
                    ],
                  ],
                ),
                if (_lastExportBytes != null) ...[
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
                          onPressed: _shareExport,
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
                            'Permanent redacted file saved to History: ${_savedRecord!.title}.${_savedRecord!.fileType}',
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

class _RedactionCanvasPainter extends CustomPainter {
  const _RedactionCanvasPainter({
    required this.boxes,
    required this.dragStart,
    required this.dragCurrent,
  });

  final List<RedactionBox> boxes;
  final Offset? dragStart;
  final Offset? dragCurrent;

  @override
  void paint(Canvas canvas, Size size) {
    final fillPaint = Paint()..color = Colors.black;
    final outlinePaint = Paint()
      ..color = Colors.redAccent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;

    for (final box in boxes) {
      final rect = Rect.fromLTWH(
        box.left * size.width,
        box.top * size.height,
        box.width * size.width,
        box.height * size.height,
      );
      canvas.drawRect(rect, fillPaint);
    }

    if (dragStart != null && dragCurrent != null) {
      final left = math.min(dragStart!.dx, dragCurrent!.dx) * size.width;
      final top = math.min(dragStart!.dy, dragCurrent!.dy) * size.height;
      final right = math.max(dragStart!.dx, dragCurrent!.dx) * size.width;
      final bottom = math.max(dragStart!.dy, dragCurrent!.dy) * size.height;
      final draft = Rect.fromLTRB(left, top, right, bottom);
      canvas.drawRect(draft, fillPaint);
      canvas.drawRect(draft, outlinePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _RedactionCanvasPainter oldDelegate) => true;
}
