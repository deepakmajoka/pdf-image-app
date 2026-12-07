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
import '../services/pdf_compare_service.dart';

/// Compares text across two local PDF versions offline, highlights Added (+)
/// lines in green & Removed (-) lines in red, and exports a Summary PDF.
class PdfCompareScreen extends ConsumerStatefulWidget {
  const PdfCompareScreen({super.key});

  @override
  ConsumerState<PdfCompareScreen> createState() => _PdfCompareScreenState();
}

class _PdfCompareScreenState extends ConsumerState<PdfCompareScreen> {
  String? _pathA;
  String? _nameA;
  String? _pathB;
  String? _nameB;

  PdfCompareResult? _result;
  bool _changesOnly = false;
  bool _isBusy = false;
  String _busyMessage = 'Comparing PDFs...';
  HistoryRecord? _savedSummary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final displayedLines = _result == null
        ? const <DiffLine>[]
        : (_changesOnly
              ? _result!.diffLines
                    .where((d) => d.kind != DiffLineKind.unchanged)
                    .toList(growable: false)
              : _result!.diffLines);

    return Scaffold(
      bottomNavigationBar: const AdBannerFooter(),
      appBar: AppBar(title: const Text('Offline PDF Compare')),
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: _isBusy ? null : () => _pickPdf(true),
                                  icon: const Icon(Icons.looks_one_outlined),
                                  label: Text(
                                    _nameA ?? 'Pick Version A',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: _isBusy ? null : () => _pickPdf(false),
                                  icon: const Icon(Icons.looks_two_outlined),
                                  label: Text(
                                    _nameB ?? 'Pick Version B',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: FilledButton.icon(
                                  onPressed: (_pathA != null &&
                                          _pathB != null &&
                                          !_isBusy)
                                      ? _runCompare
                                      : null,
                                  icon: const Icon(Icons.compare_arrows_rounded),
                                  label: const Text('Compare Text'),
                                ),
                              ),
                              if (_result != null) ...[
                                const SizedBox(width: 8),
                                FilledButton.tonalIcon(
                                  onPressed: _isBusy ? null : _exportSummaryPdf,
                                  icon: const Icon(
                                    Icons.picture_as_pdf_rounded,
                                  ),
                                  label: const Text('Summary PDF'),
                                ),
                              ],
                            ],
                          ),
                          if (_result != null) ...[
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                _CountPill(
                                  label: '+${_result!.addedCount} Added',
                                  bg: const Color(0xFFDCFCE7),
                                  fg: const Color(0xFF166534),
                                ),
                                _CountPill(
                                  label: '-${_result!.removedCount} Removed',
                                  bg: const Color(0xFFFEE2E2),
                                  fg: const Color(0xFF991B1B),
                                ),
                                _CountPill(
                                  label: '${_result!.unchangedCount} Same',
                                  bg: colorScheme.surfaceContainerHighest,
                                  fg: colorScheme.onSurface,
                                ),
                                FilterChip(
                                  label: const Text('Changes Only'),
                                  selected: _changesOnly,
                                  onSelected: (v) =>
                                      setState(() => _changesOnly = v),
                                ),
                              ],
                            ),
                          ],
                          if (_savedSummary != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Wrap(
                                spacing: 8,
                                children: [
                                  ActionChip(
                                    avatar: const Icon(
                                      Icons.open_in_new_rounded,
                                      size: 16,
                                    ),
                                    label: Text(
                                      'Open Report (${AppFormatters.formatBytes(_savedSummary!.sizeBytes)})',
                                    ),
                                    onPressed: () => ref
                                        .read(fileSaveServiceProvider)
                                        .openFile(_savedSummary!),
                                  ),
                                  ActionChip(
                                    avatar: const Icon(
                                      Icons.share_rounded,
                                      size: 16,
                                    ),
                                    label: const Text('Share'),
                                    onPressed: () => ref
                                        .read(fileSaveServiceProvider)
                                        .shareFile(_savedSummary!),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: _result == null
                      ? const EmptyStateView(
                          icon: Icons.compare_rounded,
                          title: 'Compare Two PDF Versions Offline',
                          subtitle:
                              'Pick Version A and Version B to spot every added (green) or removed (red) line cleanly without uploading files.',
                        )
                      : displayedLines.isEmpty
                      ? const EmptyStateView(
                          icon: Icons.check_circle_outline_rounded,
                          title: 'No Text Differences Found',
                          subtitle:
                              'Both PDF documents have matching extracted text lines.',
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                          itemCount: displayedLines.length,
                          itemBuilder: (_, index) {
                            final line = displayedLines[index];
                            final isAdded = line.kind == DiffLineKind.added;
                            final isRemoved = line.kind == DiffLineKind.removed;
                            final bgColor = isAdded
                                ? const Color(0xFFDCFCE7)
                                : (isRemoved
                                      ? const Color(0xFFFEE2E2)
                                      : Colors.transparent);
                            final fgColor = isAdded
                                ? const Color(0xFF14532D)
                                : (isRemoved
                                      ? const Color(0xFF7F1D1D)
                                      : colorScheme.onSurface);
                            final prefix = isAdded
                                ? '+ P${line.pageNumberB ?? 1}'
                                : (isRemoved
                                      ? '- P${line.pageNumberA ?? 1}'
                                      : '  P${line.pageNumberB ?? line.pageNumberA ?? 1}');

                            return Container(
                              margin: const EdgeInsets.only(bottom: 4),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: bgColor,
                                borderRadius: BorderRadius.circular(8),
                                border: (isAdded || isRemoved)
                                    ? Border.all(
                                        color: isAdded
                                            ? AppColors.success.withValues(
                                                alpha: 0.35,
                                              )
                                            : AppColors.error.withValues(
                                                alpha: 0.35,
                                              ),
                                      )
                                    : null,
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(
                                    width: 48,
                                    child: Text(
                                      prefix,
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w800,
                                            fontFamily: 'monospace',
                                            color: fgColor,
                                          ),
                                    ),
                                  ),
                                  Expanded(
                                    child: SelectableText(
                                      line.text,
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        color: fgColor,
                                        fontWeight: (isAdded || isRemoved)
                                            ? FontWeight.w600
                                            : FontWeight.normal,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
            if (_isBusy) ProgressOverlay(message: _busyMessage),
          ],
        ),
      ),
    );
  }

  Future<void> _pickPdf(bool isFirst) async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf'],
    );
    if (picked == null || picked.files.single.path == null || !mounted) return;
    final path = picked.files.single.path!;

    try {
      await PdfErrorHelper.validatePdfFile(path);
      if (!mounted) return;
      setState(() {
        if (isFirst) {
          _pathA = path;
          _nameA = p.basename(path);
        } else {
          _pathB = path;
          _nameB = p.basename(path);
        }
        _result = null;
        _savedSummary = null;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(PdfErrorHelper.friendlyMessage(e))));
    }
  }

  Future<void> _runCompare() async {
    setState(() {
      _isBusy = true;
      _busyMessage = 'Extracting text & diffing pages...';
    });

    try {
      final result = await ref
          .read(pdfCompareServiceProvider)
          .compareFiles(
            pathA: _pathA!,
            pathB: _pathB!,
            nameA: _nameA ?? 'VersionA.pdf',
            nameB: _nameB ?? 'VersionB.pdf',
          );
      if (!mounted) return;
      setState(() {
        _result = result;
        _savedSummary = null;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(PdfErrorHelper.friendlyMessage(e))));
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _exportSummaryPdf() async {
    final res = _result;
    if (res == null) return;
    setState(() {
      _isBusy = true;
      _busyMessage = 'Building Comparison Summary PDF...';
    });

    try {
      final bytes = await ref
          .read(pdfCompareServiceProvider)
          .buildComparisonSummaryPdf(res, changesOnly: _changesOnly);
      final record = await ref
          .read(fileSaveServiceProvider)
          .saveBytes(
            bytes: bytes,
            title:
                'Diff_${p.basenameWithoutExtension(res.fileNameA)}_vs_${p.basenameWithoutExtension(res.fileNameB)}',
            extension: 'pdf',
            toolName: 'Offline PDF Compare',
            subFolder: 'PdfComparisons',
          );
      ref.invalidate(historyListProvider);
      if (!mounted) return;
      setState(() => _savedSummary = record);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Saved "${record.title}.pdf"')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Export failed: $e')));
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }
}

class _CountPill extends StatelessWidget {
  const _CountPill({required this.label, required this.bg, required this.fg});

  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: fg,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}
