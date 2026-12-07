import 'dart:io';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/database/history_db.dart';
import '../../../core/services/file_save_service.dart';
import '../../../core/services/permission_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/progress_overlay.dart';
import '../../home/providers/history_provider.dart';
import '../services/expense_scanner_service.dart';

/// Offline Receipt Scanner & Monthly Expense Tracker backed by SQLite `expenses`.
class ExpenseTrackerScreen extends ConsumerStatefulWidget {
  const ExpenseTrackerScreen({super.key});

  @override
  ConsumerState<ExpenseTrackerScreen> createState() =>
      _ExpenseTrackerScreenState();
}

class _ExpenseTrackerScreenState extends ConsumerState<ExpenseTrackerScreen> {
  final ImagePicker _picker = ImagePicker();

  DateTime _selectedMonth = DateTime(DateTime.now().year, DateTime.now().month);
  List<ExpenseRecord> _expenses = const <ExpenseRecord>[];
  bool _isLoading = true;
  bool _isBusy = false;
  String _busyMessage = 'Processing receipt...';
  HistoryRecord? _lastPdfReport;
  HistoryRecord? _lastCsvReport;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadMonth);
  }

  Future<void> _loadMonth() async {
    setState(() => _isLoading = true);
    try {
      final rows = await ref
          .read(expenseScannerServiceProvider)
          .getMonthlyExpenses(_selectedMonth);
      if (!mounted) return;
      setState(() => _expenses = rows);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final monthlyTotal = _expenses.fold<double>(
      0.0,
      (sum, e) => sum + e.totalAmount,
    );

    final categoryTotals = <String, double>{};
    for (final e in _expenses) {
      categoryTotals[e.category] =
          (categoryTotals[e.category] ?? 0.0) + e.totalAmount;
    }

    return Scaffold(
      bottomNavigationBar: const AdBannerFooter(),
      appBar: AppBar(
        title: const Text('Receipt & Expense Tracker'),
        actions: [
          IconButton(
            tooltip: 'Add Manual Expense',
            onPressed: _isBusy ? null : () => _showEditDialog(),
            icon: const Icon(Icons.add_circle_outline_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                // Month Switcher + Summary Hero
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              IconButton(
                                tooltip: 'Previous Month',
                                onPressed: () => _shiftMonth(-1),
                                icon: const Icon(Icons.chevron_left_rounded),
                              ),
                              Expanded(
                                child: Text(
                                  _monthTitle(_selectedMonth),
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Next Month',
                                onPressed: () => _shiftMonth(1),
                                icon: const Icon(Icons.chevron_right_rounded),
                              ),
                            ],
                          ),
                          const Divider(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Monthly Spend (${_expenses.length} receipts)',
                                      style: theme.textTheme.labelMedium
                                          ?.copyWith(
                                            color: colorScheme.onSurface
                                                .withValues(alpha: 0.7),
                                          ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      monthlyTotal.toStringAsFixed(2),
                                      style: theme.textTheme.headlineSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w800,
                                            color: colorScheme.primary,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                              FilledButton.icon(
                                onPressed: _isBusy ? null : _exportMonthlyBoth,
                                icon: const Icon(Icons.file_download_outlined),
                                label: const Text('Export Report'),
                              ),
                            ],
                          ),
                          if (categoryTotals.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: categoryTotals.entries
                                  .map(
                                    (e) => Chip(
                                      visualDensity: VisualDensity.compact,
                                      label: Text(
                                        '${e.key}: ${e.value.toStringAsFixed(0)}',
                                        style: theme.textTheme.labelSmall,
                                      ),
                                    ),
                                  )
                                  .toList(growable: false),
                            ),
                          ],
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton.tonalIcon(
                                onPressed: _isBusy ? null : _scanWithScanner,
                                icon: const Icon(
                                  Icons.document_scanner_rounded,
                                ),
                                label: const Text('Scan Bill'),
                              ),
                              OutlinedButton.icon(
                                onPressed: _isBusy ? null : _captureCamera,
                                icon: const Icon(Icons.photo_camera_outlined),
                                label: const Text('Camera'),
                              ),
                              OutlinedButton.icon(
                                onPressed: _isBusy ? null : _pickGallery,
                                icon: const Icon(Icons.photo_library_outlined),
                                label: const Text('Gallery'),
                              ),
                            ],
                          ),
                          if (_lastPdfReport != null || _lastCsvReport != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 10),
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                children: [
                                  if (_lastPdfReport != null)
                                    ActionChip(
                                      avatar: const Icon(
                                        Icons.picture_as_pdf_rounded,
                                        size: 16,
                                      ),
                                      label: const Text('Open PDF'),
                                      onPressed: () => ref
                                          .read(fileSaveServiceProvider)
                                          .openFile(_lastPdfReport!),
                                    ),
                                  if (_lastCsvReport != null)
                                    ActionChip(
                                      avatar: const Icon(
                                        Icons.share_rounded,
                                        size: 16,
                                      ),
                                      label: const Text('Share CSV'),
                                      onPressed: () => ref
                                          .read(fileSaveServiceProvider)
                                          .shareFile(_lastCsvReport!),
                                    ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                // Expenses List
                Expanded(
                  child: _isLoading
                      ? const Center(child: CircularProgressIndicator())
                      : _expenses.isEmpty
                      ? const EmptyStateView(
                          icon: Icons.receipt_long_outlined,
                          title: 'No Receipts For This Month',
                          subtitle:
                              'Tap Scan Bill, Camera, or Gallery to auto-extract total amount, merchant, and date offline.',
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                          itemCount: _expenses.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (_, index) {
                            final item = _expenses[index];
                            return Card(
                              child: ListTile(
                                leading: _ReceiptThumb(path: item.receiptPath),
                                title: Text(
                                  item.merchantName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                subtitle: Text(
                                  '${item.category} • ${_formatShortDate(item.date)}',
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      item.totalAmount.toStringAsFixed(2),
                                      style: theme.textTheme.titleSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w800,
                                            color: AppColors.indigoPrimary,
                                          ),
                                    ),
                                    IconButton(
                                      tooltip: 'Delete',
                                      icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        size: 20,
                                      ),
                                      onPressed: () => _deleteItem(item),
                                    ),
                                  ],
                                ),
                                onTap: () => _showEditDialog(existing: item),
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

  void _shiftMonth(int delta) {
    setState(() {
      _selectedMonth = DateTime(
        _selectedMonth.year,
        _selectedMonth.month + delta,
      );
      _lastPdfReport = null;
      _lastCsvReport = null;
    });
    _loadMonth();
  }

  Future<void> _scanWithScanner() async {
    final granted = await PermissionService.ensureCameraPermission(context);
    if (!granted || !mounted) return;
    try {
      final res = await CunningDocumentScanner.scanDocuments(
        noOfPages: 1,
        scannerSource: ScannerSource.cameraAndGallery,
        output: ScanOutput.images,
        androidScannerMode: AndroidScannerMode.full,
      );
      if (res == null || res.images.isEmpty) return;
      await _scanAndPromptReceipt(File(res.images.first));
    } catch (e) {
      if (!mounted) return;
      final handled = await PermissionService.handleCameraError(context, e);
      if (!handled && mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Scan error: $e')));
      }
    }
  }

  Future<void> _captureCamera() async {
    final granted = await PermissionService.ensureCameraPermission(context);
    if (!granted || !mounted) return;
    try {
      final picked = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 95,
      );
      if (picked == null) return;
      await _scanAndPromptReceipt(File(picked.path));
    } catch (e) {
      if (!mounted) return;
      await PermissionService.handleCameraError(context, e);
    }
  }

  Future<void> _pickGallery() async {
    final granted = await PermissionService.ensurePhotosReadPermission(context);
    if (!granted || !mounted) return;
    final picked = await _picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 95,
    );
    if (picked == null) return;
    await _scanAndPromptReceipt(File(picked.path));
  }

  Future<void> _scanAndPromptReceipt(File file) async {
    setState(() {
      _isBusy = true;
      _busyMessage = 'Scanning receipt with offline OCR...';
    });

    try {
      final res = await ref
          .read(expenseScannerServiceProvider)
          .scanReceipt(file);
      if (!mounted) return;
      setState(() => _isBusy = false);

      await _showEditDialog(
        initialMerchant: res.parsed.merchantName,
        initialDate: res.parsed.date,
        initialAmount: res.parsed.totalAmount,
        initialCategory: res.parsed.suggestedCategory,
        receiptPath: res.savedReceiptPath,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isBusy = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not read receipt: $e')));
    }
  }

  Future<void> _showEditDialog({
    ExpenseRecord? existing,
    String? initialMerchant,
    DateTime? initialDate,
    double? initialAmount,
    String? initialCategory,
    String? receiptPath,
  }) async {
    final merchantCtrl = TextEditingController(
      text: existing?.merchantName ?? initialMerchant ?? '',
    );
    final amountCtrl = TextEditingController(
      text: (existing?.totalAmount ?? initialAmount)?.toStringAsFixed(2) ?? '',
    );
    var date = existing?.date ?? initialDate ?? DateTime.now();
    var category = existing?.category ?? initialCategory ?? 'Other';
    final imgPath = existing?.receiptPath ?? receiptPath ?? '';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: Text(existing == null ? 'Confirm Expense' : 'Edit Expense'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (imgPath.isNotEmpty && File(imgPath).existsSync())
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.file(
                        File(imgPath),
                        height: 110,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                TextField(
                  controller: merchantCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Merchant / Store Name',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: amountCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Total Amount',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () async {
                    final pickedDate = await showDatePicker(
                      context: ctx,
                      initialDate: date,
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100),
                    );
                    if (pickedDate != null) {
                      setDlgState(() => date = pickedDate);
                    }
                  },
                  icon: const Icon(Icons.calendar_today_rounded, size: 18),
                  label: Text('Bill Date: ${_formatShortDate(date)}'),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: ExpenseScannerService.categories
                      .map(
                        (cat) => ChoiceChip(
                          label: Text(cat),
                          selected: category == cat,
                          onSelected: (_) => setDlgState(() => category = cat),
                        ),
                      )
                      .toList(growable: false),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Save Expense'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true || !mounted) {
      merchantCtrl.dispose();
      amountCtrl.dispose();
      return;
    }

    final parsedAmount = double.tryParse(amountCtrl.text.trim()) ?? 0.0;
    final merchant = merchantCtrl.text.trim().isEmpty
        ? 'Receipt Expense'
        : merchantCtrl.text.trim();
    merchantCtrl.dispose();
    amountCtrl.dispose();

    final record = ExpenseRecord(
      id: existing?.id,
      merchantName: merchant,
      date: date,
      category: category,
      totalAmount: parsedAmount,
      receiptPath: imgPath,
    );

    await ref.read(expenseScannerServiceProvider).saveExpense(record);
    if (!mounted) return;
    setState(() {
      _selectedMonth = DateTime(date.year, date.month);
    });
    await _loadMonth();
  }

  Future<void> _deleteItem(ExpenseRecord item) async {
    if (item.id == null) return;
    await ref.read(expenseScannerServiceProvider).deleteExpense(item.id!);
    await _loadMonth();
  }

  Future<void> _exportMonthlyBoth() async {
    setState(() {
      _isBusy = true;
      _busyMessage = 'Generating PDF & CSV Monthly Reports...';
    });

    try {
      final csvBytes = ExpenseScannerService.buildMonthlyCsvBytes(
        _expenses,
        _selectedMonth,
      );
      final pdfBytes = await ExpenseScannerService.buildMonthlyPdfBytes(
        _expenses,
        _selectedMonth,
      );

      final ym =
          '${_selectedMonth.year}_${_selectedMonth.month.toString().padLeft(2, '0')}';
      final saver = ref.read(fileSaveServiceProvider);
      final pdfRecord = await saver.saveBytes(
        bytes: pdfBytes,
        title: 'Expense_Report_$ym',
        extension: 'pdf',
        toolName: 'Expense Tracker',
        subFolder: 'ExpenseReports',
      );
      final csvRecord = await saver.saveBytes(
        bytes: csvBytes,
        title: 'Expense_Report_$ym',
        extension: 'csv',
        toolName: 'Expense Tracker',
        subFolder: 'ExpenseReports',
      );
      ref.invalidate(historyListProvider);

      if (!mounted) return;
      setState(() {
        _lastPdfReport = pdfRecord;
        _lastCsvReport = csvRecord;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Exported Monthly PDF & CSV reports for ${_monthTitle(_selectedMonth)}.',
          ),
        ),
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

  String _monthTitle(DateTime m) {
    const names = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    return '${names[(m.month - 1).clamp(0, 11)]} ${m.year}';
  }

  String _formatShortDate(DateTime d) {
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  }
}

class _ReceiptThumb extends StatelessWidget {
  const _ReceiptThumb({required this.path});

  final String path;

  @override
  Widget build(BuildContext context) {
    if (path.isNotEmpty && File(path).existsSync()) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.file(
          File(path),
          width: 44,
          height: 52,
          fit: BoxFit.cover,
        ),
      );
    }
    return Container(
      width: 44,
      height: 52,
      decoration: BoxDecoration(
        color: AppColors.indigoPrimary.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
      ),
      child: const Icon(
        Icons.receipt_long_rounded,
        color: AppColors.indigoPrimary,
      ),
    );
  }
}
