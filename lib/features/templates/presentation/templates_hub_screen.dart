import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:signature/signature.dart';

import '../../../core/database/history_db.dart';
import '../../../core/services/file_save_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../../core/widgets/progress_overlay.dart';
import '../../home/providers/history_provider.dart';
import '../../pdf_toolkit/services/signature_storage_service.dart';
import '../services/document_templates_service.dart';

class _EditableGstItem {
  _EditableGstItem({
    String description = '',
    String hsn = '',
    String qty = '1',
    String rate = '1000',
    String gst = '18',
  }) : descCtrl = TextEditingController(text: description),
       hsnCtrl = TextEditingController(text: hsn),
       qtyCtrl = TextEditingController(text: qty),
       rateCtrl = TextEditingController(text: rate),
       gstCtrl = TextEditingController(text: gst);

  final TextEditingController descCtrl;
  final TextEditingController hsnCtrl;
  final TextEditingController qtyCtrl;
  final TextEditingController rateCtrl;
  final TextEditingController gstCtrl;

  GstLineItem toModel() => GstLineItem(
    description: descCtrl.text.trim().isEmpty
        ? 'Consulting / Product'
        : descCtrl.text.trim(),
    hsnSac: hsnCtrl.text.trim(),
    quantity: double.tryParse(qtyCtrl.text.trim()) ?? 1,
    rate: double.tryParse(rateCtrl.text.trim()) ?? 0,
    gstPercent: double.tryParse(gstCtrl.text.trim()) ?? 0,
  );

  void dispose() {
    descCtrl.dispose();
    hsnCtrl.dispose();
    qtyCtrl.dispose();
    rateCtrl.dispose();
    gstCtrl.dispose();
  }
}

class _EditableExperience {
  _EditableExperience({
    String role = '',
    String company = '',
    String period = '',
    String bullets = '',
  }) : roleCtrl = TextEditingController(text: role),
       companyCtrl = TextEditingController(text: company),
       periodCtrl = TextEditingController(text: period),
       bulletsCtrl = TextEditingController(text: bullets);

  final TextEditingController roleCtrl;
  final TextEditingController companyCtrl;
  final TextEditingController periodCtrl;
  final TextEditingController bulletsCtrl;

  ResumeExperienceItem toModel() => ResumeExperienceItem(
    role: roleCtrl.text.trim(),
    company: companyCtrl.text.trim(),
    period: periodCtrl.text.trim(),
    bullets: bulletsCtrl.text
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList(growable: false),
  );

  void dispose() {
    roleCtrl.dispose();
    companyCtrl.dispose();
    periodCtrl.dispose();
    bulletsCtrl.dispose();
  }
}

class _EditableEducation {
  _EditableEducation({
    String degree = '',
    String institution = '',
    String year = '',
    String score = '',
  }) : degreeCtrl = TextEditingController(text: degree),
       instCtrl = TextEditingController(text: institution),
       yearCtrl = TextEditingController(text: year),
       scoreCtrl = TextEditingController(text: score);

  final TextEditingController degreeCtrl;
  final TextEditingController instCtrl;
  final TextEditingController yearCtrl;
  final TextEditingController scoreCtrl;

  ResumeEducationItem toModel() => ResumeEducationItem(
    degree: degreeCtrl.text.trim(),
    institution: instCtrl.text.trim(),
    year: yearCtrl.text.trim(),
    score: scoreCtrl.text.trim(),
  );

  void dispose() {
    degreeCtrl.dispose();
    instCtrl.dispose();
    yearCtrl.dispose();
    scoreCtrl.dispose();
  }
}

/// Instant Document Templates Builder:
/// Tab 0: GST Invoice / Bill Generator
/// Tab 1: HRA Rent Receipt Generator
/// Tab 2: Clean ATS-Friendly Resume Builder
class TemplatesHubScreen extends ConsumerStatefulWidget {
  const TemplatesHubScreen({super.key, this.initialTab = 0});

  final int initialTab;

  @override
  ConsumerState<TemplatesHubScreen> createState() => _TemplatesHubScreenState();
}

class _TemplatesHubScreenState extends ConsumerState<TemplatesHubScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  // --- Shared UI state ---
  bool _isBusy = false;
  String _busyMessage = 'Generating PDF...';
  HistoryRecord? _savedRecord;

  // --- GST Invoice State ---
  final _invNoCtrl = TextEditingController(text: 'INV-2026-001');
  final _sellerNameCtrl = TextEditingController();
  final _sellerGstinCtrl = TextEditingController();
  final _sellerAddrCtrl = TextEditingController();
  final _buyerNameCtrl = TextEditingController();
  final _buyerGstinCtrl = TextEditingController();
  final _buyerAddrCtrl = TextEditingController();
  final _invNotesCtrl = TextEditingController(
    text: 'Payment due within 15 days. Thank you for your business.',
  );
  DateTime _invoiceDate = DateTime.now();
  bool _isInterstate = false;
  final List<_EditableGstItem> _gstItems = <_EditableGstItem>[
    _EditableGstItem(
      description: 'Consulting / Service Fee',
      hsn: '998313',
      qty: '1',
      rate: '10000',
      gst: '18',
    ),
  ];
  List<SavedSignature> _savedSignatures = const <SavedSignature>[];
  Uint8List? _selectedSignatureBytes;
  String? _selectedSignatureName;

  // --- HRA Rent Receipt State ---
  final _hraNoCtrl = TextEditingController(text: 'HRA-001');
  final _tenantCtrl = TextEditingController();
  final _landlordCtrl = TextEditingController();
  final _landlordPanCtrl = TextEditingController();
  final _propertyAddrCtrl = TextEditingController();
  final _rentAmountCtrl = TextEditingController(text: '18000');
  final _rentPeriodCtrl = TextEditingController(text: 'November 2026');
  String _paymentMode = 'Bank Transfer / UPI';
  DateTime _hraDate = DateTime.now();

  // --- ATS Resume State ---
  final _resNameCtrl = TextEditingController();
  final _resHeadlineCtrl = TextEditingController();
  final _resEmailCtrl = TextEditingController();
  final _resPhoneCtrl = TextEditingController();
  final _resLocationCtrl = TextEditingController();
  final _resLinkCtrl = TextEditingController();
  final _resSummaryCtrl = TextEditingController();
  final _resSkillsCtrl = TextEditingController();
  final List<_EditableExperience> _experiences = <_EditableExperience>[
    _EditableExperience(
      role: 'Software Engineer',
      company: 'Acme Tech',
      period: '2023 - Present',
      bullets:
          'Built offline-first mobile workflows with SQLite and background workers.\nReduced app memory consumption by 35% on low-RAM Android devices.',
    ),
  ];
  final List<_EditableEducation> _education = <_EditableEducation>[
    _EditableEducation(
      degree: 'B.Tech in Computer Science',
      institution: 'National Institute of Technology',
      year: '2022',
      score: '8.7 CGPA',
    ),
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 2),
    );
    Future.microtask(_loadSignatures);
  }

  Future<void> _loadSignatures() async {
    try {
      final list = await ref
          .read(signatureStorageServiceProvider)
          .listSignatures();
      if (!mounted) return;
      setState(() => _savedSignatures = list);
    } catch (_) {
      // Ignore path errors in constrained test sandboxes
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _invNoCtrl.dispose();
    _sellerNameCtrl.dispose();
    _sellerGstinCtrl.dispose();
    _sellerAddrCtrl.dispose();
    _buyerNameCtrl.dispose();
    _buyerGstinCtrl.dispose();
    _buyerAddrCtrl.dispose();
    _invNotesCtrl.dispose();
    for (final item in _gstItems) {
      item.dispose();
    }
    _hraNoCtrl.dispose();
    _tenantCtrl.dispose();
    _landlordCtrl.dispose();
    _landlordPanCtrl.dispose();
    _propertyAddrCtrl.dispose();
    _rentAmountCtrl.dispose();
    _rentPeriodCtrl.dispose();
    _resNameCtrl.dispose();
    _resHeadlineCtrl.dispose();
    _resEmailCtrl.dispose();
    _resPhoneCtrl.dispose();
    _resLocationCtrl.dispose();
    _resLinkCtrl.dispose();
    _resSummaryCtrl.dispose();
    _resSkillsCtrl.dispose();
    for (final exp in _experiences) {
      exp.dispose();
    }
    for (final edu in _education) {
      edu.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      bottomNavigationBar: const AdBannerFooter(),
      appBar: AppBar(
        title: const Text('Instant Document Templates'),
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(icon: Icon(Icons.receipt_outlined), text: 'GST Invoice'),
            Tab(icon: Icon(Icons.home_work_outlined), text: 'HRA Receipt'),
            Tab(icon: Icon(Icons.badge_outlined), text: 'ATS Resume'),
          ],
        ),
      ),
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                if (_savedRecord != null)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.scannerEmerald.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppColors.scannerEmerald.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Icon(
                          Icons.check_circle_rounded,
                          color: AppColors.scannerEmerald,
                          size: 18,
                        ),
                        Text(
                          '${_savedRecord!.title}.pdf (${AppFormatters.formatBytes(_savedRecord!.sizeBytes)})',
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        ActionChip(
                          label: const Text('Open PDF'),
                          onPressed: () => ref
                              .read(fileSaveServiceProvider)
                              .openFile(_savedRecord!),
                        ),
                        ActionChip(
                          label: const Text('Share'),
                          onPressed: () => ref
                              .read(fileSaveServiceProvider)
                              .shareFile(_savedRecord!),
                        ),
                      ],
                    ),
                  ),
                Expanded(
                  child: TabBarView(
                    controller: _tabController,
                    children: [
                      _buildGstInvoiceTab(context),
                      _buildHraReceiptTab(context),
                      _buildAtsResumeTab(context),
                    ],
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

  Widget _buildGstInvoiceTab(BuildContext context) {
    final previewData = _collectGstData();
    final totals = DocumentTemplatesService.computeGstTotals(previewData);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Invoice Metadata & Tax Supply Type',
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _invNoCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Invoice Number',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: _invoiceDate,
                          firstDate: DateTime(2000),
                          lastDate: DateTime(2100),
                        );
                        if (picked != null) {
                          setState(() => _invoiceDate = picked);
                        }
                      },
                      icon: const Icon(Icons.calendar_today_rounded, size: 16),
                      label: Text(_shortDate(_invoiceDate)),
                    ),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('Interstate Supply (IGST)'),
                  subtitle: const Text(
                    'Off = CGST + SGST (half each) • On = IGST',
                  ),
                  value: _isInterstate,
                  onChanged: (v) => setState(() => _isInterstate = v),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Seller Details',
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _sellerNameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Seller / Business Name',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _sellerGstinCtrl,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    labelText: 'Seller GSTIN',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _sellerAddrCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Seller Address',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Buyer Details',
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _buyerNameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Buyer / Client Name',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _buyerGstinCtrl,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    labelText: 'Buyer GSTIN (Optional)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _buyerAddrCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Buyer Address',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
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
                        'Line Items (${_gstItems.length})',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () =>
                          setState(() => _gstItems.add(_EditableGstItem())),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Add Row'),
                    ),
                  ],
                ),
                for (var i = 0; i < _gstItems.length; i++) ...[
                  if (i > 0) const Divider(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Item #${i + 1}',
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                      ),
                      if (_gstItems.length > 1)
                        IconButton(
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            size: 18,
                          ),
                          onPressed: () => setState(() {
                            final removed = _gstItems.removeAt(i);
                            removed.dispose();
                          }),
                        ),
                    ],
                  ),
                  TextField(
                    controller: _gstItems[i].descCtrl,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Item / Service Description',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _gstItems[i].hsnCtrl,
                          decoration: const InputDecoration(
                            labelText: 'HSN/SAC',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: TextField(
                          controller: _gstItems[i].qtyCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Qty',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: TextField(
                          controller: _gstItems[i].rateCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Rate',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: TextField(
                          controller: _gstItems[i].gstCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'GST%',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.indigoPrimary.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Grand Total: INR ${totals.grandTotal.toStringAsFixed(2)}',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        DocumentTemplatesService.amountToWordsInr(
                          totals.grandTotal,
                        ),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Authorized Signature (Optional)',
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _drawNewSignature,
                      icon: const Icon(Icons.draw_rounded),
                      label: const Text('Draw Signature'),
                    ),
                    for (final sig in _savedSignatures)
                      ChoiceChip(
                        label: Text(sig.name),
                        selected: _selectedSignatureName == sig.name,
                        onSelected: (_) async {
                          final bytes = await sig.file.readAsBytes();
                          if (!mounted) return;
                          setState(() {
                            _selectedSignatureBytes = bytes;
                            _selectedSignatureName = sig.name;
                          });
                        },
                      ),
                    if (_selectedSignatureBytes != null)
                      TextButton(
                        onPressed: () => setState(() {
                          _selectedSignatureBytes = null;
                          _selectedSignatureName = null;
                        }),
                        child: const Text('Remove'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _isBusy ? null : _generateGstInvoice,
          icon: const Icon(Icons.picture_as_pdf_rounded),
          label: const Text('Generate GST Invoice PDF'),
        ),
      ],
    );
  }

  Widget _buildHraReceiptTab(BuildContext context) {
    final rent = double.tryParse(_rentAmountCtrl.text.trim()) ?? 0.0;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'HRA Rent Receipt Details',
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _hraNoCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Receipt No',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: _hraDate,
                          firstDate: DateTime(2000),
                          lastDate: DateTime(2100),
                        );
                        if (picked != null) setState(() => _hraDate = picked);
                      },
                      icon: const Icon(Icons.calendar_today_rounded, size: 16),
                      label: Text(_shortDate(_hraDate)),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _tenantCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Tenant Name',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _landlordCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Landlord Name',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _landlordPanCtrl,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    labelText: 'Landlord PAN (Required if annual rent > ₹1L)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _propertyAddrCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Rented Property Address',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _rentAmountCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          labelText: 'Monthly Rent (INR)',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _rentPeriodCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Period (e.g. Nov 2026)',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _paymentMode,
                  decoration: const InputDecoration(
                    labelText: 'Payment Mode',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'Bank Transfer / UPI',
                      child: Text('Bank Transfer / UPI'),
                    ),
                    DropdownMenuItem(value: 'NEFT / IMPS', child: Text('NEFT / IMPS')),
                    DropdownMenuItem(value: 'Cheque', child: Text('Cheque')),
                    DropdownMenuItem(value: 'Cash', child: Text('Cash')),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _paymentMode = v);
                  },
                ),
                const SizedBox(height: 10),
                Text(
                  'In Words: ${DocumentTemplatesService.amountToWordsInr(rent)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _isBusy ? null : _generateHraReceipt,
          icon: const Icon(Icons.picture_as_pdf_rounded),
          label: const Text('Generate HRA Rent Receipt PDF'),
        ),
      ],
    );
  }

  Widget _buildAtsResumeTab(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Personal & Contact Details',
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _resNameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Full Name',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _resHeadlineCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Professional Title / Headline',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _resEmailCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Email',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _resPhoneCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Phone',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _resLocationCtrl,
                        decoration: const InputDecoration(
                          labelText: 'City, Country',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _resLinkCtrl,
                        decoration: const InputDecoration(
                          labelText: 'LinkedIn / Portfolio URL',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _resSummaryCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Professional Summary',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _resSkillsCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Skills (comma-separated)',
                    hintText: 'Flutter, Dart, SQLite, REST APIs, Git',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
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
                        'Experience (${_experiences.length})',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () => setState(
                        () => _experiences.add(_EditableExperience()),
                      ),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Add Role'),
                    ),
                  ],
                ),
                for (var i = 0; i < _experiences.length; i++) ...[
                  if (i > 0) const Divider(height: 16),
                  TextField(
                    controller: _experiences[i].roleCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Role Title',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _experiences[i].companyCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Company',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _experiences[i].periodCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Period',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _experiences[i].bulletsCtrl,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Achievement Bullets (1 per line)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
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
                        'Education (${_education.length})',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () =>
                          setState(() => _education.add(_EditableEducation())),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Add'),
                    ),
                  ],
                ),
                for (var i = 0; i < _education.length; i++) ...[
                  if (i > 0) const Divider(height: 14),
                  TextField(
                    controller: _education[i].degreeCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Degree / Program',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _education[i].instCtrl,
                    decoration: const InputDecoration(
                      labelText: 'University / Institute',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _education[i].yearCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Year',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _education[i].scoreCtrl,
                          decoration: const InputDecoration(
                            labelText: 'CGPA / Grade',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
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
        FilledButton.icon(
          onPressed: _isBusy ? null : _generateAtsResume,
          icon: const Icon(Icons.picture_as_pdf_rounded),
          label: const Text('Generate ATS Resume PDF'),
        ),
      ],
    );
  }

  GstInvoiceData _collectGstData() => GstInvoiceData(
    invoiceNumber: _invNoCtrl.text.trim().isEmpty
        ? 'INV-001'
        : _invNoCtrl.text.trim(),
    invoiceDate: _invoiceDate,
    sellerName: _sellerNameCtrl.text.trim().isEmpty
        ? 'Your Business Name'
        : _sellerNameCtrl.text.trim(),
    sellerGstin: _sellerGstinCtrl.text.trim(),
    sellerAddress: _sellerAddrCtrl.text.trim(),
    buyerName: _buyerNameCtrl.text.trim().isEmpty
        ? 'Client Name'
        : _buyerNameCtrl.text.trim(),
    buyerGstin: _buyerGstinCtrl.text.trim(),
    buyerAddress: _buyerAddrCtrl.text.trim(),
    isInterstate: _isInterstate,
    items: _gstItems.map((e) => e.toModel()).toList(growable: false),
    notes: _invNotesCtrl.text.trim(),
    signatureBytes: _selectedSignatureBytes,
  );

  Future<void> _drawNewSignature() async {
    final controller = SignatureController(
      penStrokeWidth: 3,
      penColor: const Color(0xFF0F172A),
      exportBackgroundColor: Colors.transparent,
    );

    final bytes = await showDialog<Uint8List?>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Draw Signature'),
        content: SizedBox(
          width: 320,
          height: 170,
          child: Container(
            decoration: BoxDecoration(
              border: Border.all(color: Colors.grey.shade400),
              borderRadius: BorderRadius.circular(10),
              color: Colors.white,
            ),
            child: Signature(
              controller: controller,
              backgroundColor: Colors.white,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: controller.clear,
            child: const Text('Clear'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final png = await controller.toPngBytes();
              if (!ctx.mounted) return;
              Navigator.of(ctx).pop(png);
            },
            child: const Text('Use Signature'),
          ),
        ],
      ),
    );
    controller.dispose();

    if (bytes == null || bytes.isEmpty || !mounted) return;
    try {
      final saved = await ref
          .read(signatureStorageServiceProvider)
          .saveSignature(
            bytes,
            label: 'Invoice_Sig_${DateTime.now().millisecondsSinceEpoch % 10000}',
          );
      if (!mounted) return;
      await _loadSignatures();
      setState(() {
        _selectedSignatureBytes = bytes;
        _selectedSignatureName = saved.name;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _selectedSignatureBytes = bytes;
        _selectedSignatureName = 'Custom';
      });
    }
  }

  Future<void> _generateGstInvoice() async {
    setState(() {
      _isBusy = true;
      _busyMessage = 'Generating GST Tax Invoice PDF...';
    });
    try {
      final data = _collectGstData();
      final bytes = await ref
          .read(documentTemplatesServiceProvider)
          .buildGstInvoicePdf(data);
      await _saveTemplatePdf(
        bytes: bytes,
        title: 'GST_Invoice_${data.invoiceNumber}',
        toolName: 'GST Invoice Generator',
      );
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _generateHraReceipt() async {
    setState(() {
      _isBusy = true;
      _busyMessage = 'Generating HRA Rent Receipt PDF...';
    });
    try {
      final data = HraRentReceiptData(
        receiptNumber: _hraNoCtrl.text.trim().isEmpty
            ? 'HRA-001'
            : _hraNoCtrl.text.trim(),
        receiptDate: _hraDate,
        tenantName: _tenantCtrl.text.trim().isEmpty
            ? 'Tenant Name'
            : _tenantCtrl.text.trim(),
        landlordName: _landlordCtrl.text.trim().isEmpty
            ? 'Landlord Name'
            : _landlordCtrl.text.trim(),
        landlordPan: _landlordPanCtrl.text.trim(),
        propertyAddress: _propertyAddrCtrl.text.trim().isEmpty
            ? 'Residential Property Address'
            : _propertyAddrCtrl.text.trim(),
        monthlyRent: double.tryParse(_rentAmountCtrl.text.trim()) ?? 0.0,
        periodLabel: _rentPeriodCtrl.text.trim().isEmpty
            ? 'Current Month'
            : _rentPeriodCtrl.text.trim(),
        paymentMode: _paymentMode,
      );
      final bytes = await ref
          .read(documentTemplatesServiceProvider)
          .buildHraRentReceiptPdf(data);
      await _saveTemplatePdf(
        bytes: bytes,
        title: 'HRA_Receipt_${data.receiptNumber}',
        toolName: 'HRA Rent Receipt Generator',
      );
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _generateAtsResume() async {
    setState(() {
      _isBusy = true;
      _busyMessage = 'Generating ATS-Friendly Resume PDF...';
    });
    try {
      final name = _resNameCtrl.text.trim().isEmpty
          ? 'Candidate Name'
          : _resNameCtrl.text.trim();
      final data = ResumeTemplateData(
        fullName: name,
        headline: _resHeadlineCtrl.text.trim(),
        email: _resEmailCtrl.text.trim(),
        phone: _resPhoneCtrl.text.trim(),
        location: _resLocationCtrl.text.trim(),
        websiteOrLinkedIn: _resLinkCtrl.text.trim(),
        summary: _resSummaryCtrl.text.trim(),
        skills: _resSkillsCtrl.text
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList(growable: false),
        experiences: _experiences
            .map((e) => e.toModel())
            .where((e) => e.role.isNotEmpty || e.company.isNotEmpty)
            .toList(growable: false),
        education: _education
            .map((e) => e.toModel())
            .where((e) => e.degree.isNotEmpty || e.institution.isNotEmpty)
            .toList(growable: false),
      );
      final bytes = await ref
          .read(documentTemplatesServiceProvider)
          .buildAtsResumePdf(data);
      await _saveTemplatePdf(
        bytes: bytes,
        title: '${name.replaceAll(' ', '_')}_Resume',
        toolName: 'ATS Resume Builder',
      );
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _saveTemplatePdf({
    required Uint8List bytes,
    required String title,
    required String toolName,
  }) async {
    final record = await ref
        .read(fileSaveServiceProvider)
        .saveBytes(
          bytes: bytes,
          title: title,
          extension: 'pdf',
          toolName: toolName,
          subFolder: 'Templates',
        );
    ref.invalidate(historyListProvider);
    if (!mounted) return;
    setState(() => _savedRecord = record);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('Saved "${record.title}.pdf"')));
  }

  String _shortDate(DateTime d) {
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  }
}
