import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Single itemized row inside a GST Tax Invoice.
class GstLineItem {
  const GstLineItem({
    required this.description,
    this.hsnSac = '',
    this.quantity = 1,
    this.rate = 0,
    this.gstPercent = 18,
  });

  final String description;
  final String hsnSac;
  final double quantity;
  final double rate;
  final double gstPercent;

  double get taxableAmount => quantity * rate;
  double get taxAmount => taxableAmount * (gstPercent / 100.0);
  double get lineTotal => taxableAmount + taxAmount;
}

/// Complete input data for a GST Invoice / Bill PDF.
class GstInvoiceData {
  const GstInvoiceData({
    required this.invoiceNumber,
    required this.invoiceDate,
    required this.sellerName,
    required this.sellerGstin,
    required this.sellerAddress,
    required this.buyerName,
    this.buyerGstin = '',
    this.buyerAddress = '',
    this.isInterstate = false,
    required this.items,
    this.notes = '',
    this.signatureBytes,
  });

  final String invoiceNumber;
  final DateTime invoiceDate;
  final String sellerName;
  final String sellerGstin;
  final String sellerAddress;
  final String buyerName;
  final String buyerGstin;
  final String buyerAddress;
  final bool isInterstate;
  final List<GstLineItem> items;
  final String notes;
  final Uint8List? signatureBytes;
}

/// Calculated GST breakdown totals.
class GstTotals {
  const GstTotals({
    required this.taxableSubtotal,
    required this.cgst,
    required this.sgst,
    required this.igst,
    required this.grandTotal,
  });

  final double taxableSubtotal;
  final double cgst;
  final double sgst;
  final double igst;
  final double grandTotal;
}

/// Complete input data for an Indian Income-Tax HRA Rent Receipt PDF.
class HraRentReceiptData {
  const HraRentReceiptData({
    required this.receiptNumber,
    required this.receiptDate,
    required this.tenantName,
    required this.landlordName,
    required this.landlordPan,
    required this.propertyAddress,
    required this.monthlyRent,
    required this.periodLabel,
    this.paymentMode = 'Bank Transfer / UPI',
  });

  final String receiptNumber;
  final DateTime receiptDate;
  final String tenantName;
  final String landlordName;
  final String landlordPan;
  final String propertyAddress;
  final double monthlyRent;
  final String periodLabel;
  final String paymentMode;
}

/// Work history entry in an ATS-friendly Resume.
class ResumeExperienceItem {
  const ResumeExperienceItem({
    required this.role,
    required this.company,
    required this.period,
    required this.bullets,
  });

  final String role;
  final String company;
  final String period;
  final List<String> bullets;
}

/// Education entry in an ATS-friendly Resume.
class ResumeEducationItem {
  const ResumeEducationItem({
    required this.degree,
    required this.institution,
    required this.year,
    this.score = '',
  });

  final String degree;
  final String institution;
  final String year;
  final String score;
}

/// Complete input data for a single-column ATS-parseable Resume PDF.
class ResumeTemplateData {
  const ResumeTemplateData({
    required this.fullName,
    this.headline = '',
    required this.email,
    required this.phone,
    this.location = '',
    this.websiteOrLinkedIn = '',
    required this.summary,
    required this.skills,
    required this.experiences,
    required this.education,
  });

  final String fullName;
  final String headline;
  final String email;
  final String phone;
  final String location;
  final String websiteOrLinkedIn;
  final String summary;
  final List<String> skills;
  final List<ResumeExperienceItem> experiences;
  final List<ResumeEducationItem> education;
}

/// Offline PDF builders for GST Invoices, HRA Rent Receipts, and ATS Resumes.
class DocumentTemplatesService {
  /// Calculates taxable subtotal, CGST/SGST or IGST, and grand total.
  static GstTotals computeGstTotals(GstInvoiceData data) {
    var taxable = 0.0;
    var totalTax = 0.0;
    for (final item in data.items) {
      taxable += item.taxableAmount;
      totalTax += item.taxAmount;
    }
    final cgst = data.isInterstate ? 0.0 : totalTax / 2.0;
    final sgst = data.isInterstate ? 0.0 : totalTax / 2.0;
    final igst = data.isInterstate ? totalTax : 0.0;
    return GstTotals(
      taxableSubtotal: taxable,
      cgst: cgst,
      sgst: sgst,
      igst: igst,
      grandTotal: taxable + totalTax,
    );
  }

  /// Converts an INR amount to Indian English words (Crore / Lakh / Thousand / Paise).
  static String amountToWordsInr(double amount) {
    if (amount.isNaN || amount.isInfinite || amount <= 0) {
      return 'Zero Rupees Only';
    }
    final totalPaise = (amount * 100).round();
    final rupees = totalPaise ~/ 100;
    final paise = totalPaise % 100;

    final rupeesWords = _indianIntToWords(rupees);
    if (paise == 0) {
      return '$rupeesWords Rupees Only';
    }
    final paiseWords = _indianIntToWords(paise);
    return '$rupeesWords Rupees and $paiseWords Paise Only';
  }

  /// (a) Generates a clean A4 GST Tax Invoice PDF with CGST/SGST/IGST & signature.
  Future<Uint8List> buildGstInvoicePdf(GstInvoiceData data) async {
    final totals = computeGstTotals(data);
    final words = amountToWordsInr(totals.grandTotal);
    final doc = pw.Document(
      title: 'GST Tax Invoice ${data.invoiceNumber}',
      creator: 'DocForge Offline',
    );

    final sigImage =
        (data.signatureBytes != null && data.signatureBytes!.isNotEmpty)
        ? pw.MemoryImage(data.signatureBytes!)
        : null;

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (_) => [
          // Header Banner
          pw.Container(
            padding: const pw.EdgeInsets.all(16),
            decoration: pw.BoxDecoration(
              color: PdfColor.fromInt(0xFF4F46E5),
              borderRadius: pw.BorderRadius.circular(8),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'TAX INVOICE',
                        style: pw.TextStyle(
                          color: PdfColors.white,
                          fontSize: 19,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.SizedBox(height: 4),
                      pw.Text(
                        _safeText(data.sellerName),
                        style: pw.TextStyle(
                          color: PdfColors.white,
                          fontSize: 12,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      if (data.sellerGstin.trim().isNotEmpty)
                        pw.Text(
                          'GSTIN: ${_safeText(data.sellerGstin.toUpperCase())}',
                          style: const pw.TextStyle(
                            color: PdfColors.white,
                            fontSize: 10,
                          ),
                        ),
                    ],
                  ),
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(
                      'Invoice #: ${_safeText(data.invoiceNumber)}',
                      style: pw.TextStyle(
                        color: PdfColors.white,
                        fontSize: 11,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    pw.SizedBox(height: 3),
                    pw.Text(
                      'Date: ${_formatDate(data.invoiceDate)}',
                      style: const pw.TextStyle(
                        color: PdfColors.white,
                        fontSize: 10,
                      ),
                    ),
                    pw.SizedBox(height: 3),
                    pw.Text(
                      data.isInterstate
                          ? 'Supply: Interstate (IGST)'
                          : 'Supply: Intrastate (CGST+SGST)',
                      style: const pw.TextStyle(
                        color: PdfColors.white,
                        fontSize: 9,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 14),

          // Seller & Buyer Boxes
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: _partyBox(
                  label: 'BILLED BY (SELLER)',
                  name: data.sellerName,
                  gstin: data.sellerGstin,
                  address: data.sellerAddress,
                ),
              ),
              pw.SizedBox(width: 12),
              pw.Expanded(
                child: _partyBox(
                  label: 'BILLED TO (BUYER)',
                  name: data.buyerName,
                  gstin: data.buyerGstin,
                  address: data.buyerAddress,
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 14),

          // Line Items Table
          pw.TableHelper.fromTextArray(
            headerDecoration: pw.BoxDecoration(
              color: PdfColor.fromInt(0xFFE0E7FF),
            ),
            headerStyle: pw.TextStyle(
              fontWeight: pw.FontWeight.bold,
              fontSize: 9,
            ),
            cellStyle: const pw.TextStyle(fontSize: 9),
            cellAlignments: {
              0: pw.Alignment.centerLeft,
              1: pw.Alignment.center,
              2: pw.Alignment.centerRight,
              3: pw.Alignment.centerRight,
              4: pw.Alignment.centerRight,
              5: pw.Alignment.centerRight,
              6: pw.Alignment.centerRight,
            },
            headers: const [
              'Item / Description',
              'HSN/SAC',
              'Qty',
              'Rate',
              'Taxable',
              'GST %',
              'Total',
            ],
            data: data.items
                .map(
                  (item) => [
                    _safeText(item.description),
                    _safeText(item.hsnSac.isEmpty ? '-' : item.hsnSac),
                    item.quantity.toStringAsFixed(
                      item.quantity == item.quantity.roundToDouble() ? 0 : 2,
                    ),
                    item.rate.toStringAsFixed(2),
                    item.taxableAmount.toStringAsFixed(2),
                    '${item.gstPercent.toStringAsFixed(0)}%',
                    item.lineTotal.toStringAsFixed(2),
                  ],
                )
                .toList(growable: false),
          ),
          pw.SizedBox(height: 14),

          // Totals Summary + Signature Row
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                flex: 6,
                child: pw.Container(
                  padding: const pw.EdgeInsets.all(10),
                  decoration: pw.BoxDecoration(
                    color: PdfColors.grey100,
                    borderRadius: pw.BorderRadius.circular(6),
                    border: pw.Border.all(color: PdfColors.grey300),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'Amount in Words (INR):',
                        style: pw.TextStyle(
                          fontSize: 9,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.SizedBox(height: 3),
                      pw.Text(
                        words,
                        style: pw.TextStyle(
                          fontSize: 10,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColor.fromInt(0xFF1E293B),
                        ),
                      ),
                      if (data.notes.trim().isNotEmpty) ...[
                        pw.SizedBox(height: 8),
                        pw.Text(
                          'Notes / Terms:',
                          style: pw.TextStyle(
                            fontSize: 8.5,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                        pw.Text(
                          _safeText(data.notes),
                          style: const pw.TextStyle(fontSize: 8.5),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              pw.SizedBox(width: 12),
              pw.Expanded(
                flex: 4,
                child: pw.Container(
                  padding: const pw.EdgeInsets.all(10),
                  decoration: pw.BoxDecoration(
                    borderRadius: pw.BorderRadius.circular(6),
                    border: pw.Border.all(color: PdfColors.grey300),
                  ),
                  child: pw.Column(
                    children: [
                      _summaryRow(
                        'Taxable Subtotal',
                        totals.taxableSubtotal.toStringAsFixed(2),
                      ),
                      if (!data.isInterstate) ...[
                        _summaryRow('CGST', totals.cgst.toStringAsFixed(2)),
                        _summaryRow('SGST', totals.sgst.toStringAsFixed(2)),
                      ] else
                        _summaryRow('IGST', totals.igst.toStringAsFixed(2)),
                      pw.Divider(height: 8),
                      _summaryRow(
                        'Grand Total (INR)',
                        totals.grandTotal.toStringAsFixed(2),
                        bold: true,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 24),

          // Authorized Signatory Block
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                if (sigImage != null)
                  pw.Image(sigImage, width: 130, height: 48, fit: pw.BoxFit.contain)
                else
                  pw.SizedBox(height: 36),
                pw.Container(width: 150, height: 1, color: PdfColors.grey600),
                pw.SizedBox(height: 4),
                pw.Text(
                  'For ${_safeText(data.sellerName)}',
                  style: pw.TextStyle(
                    fontSize: 9,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.Text(
                  'Authorized Signatory',
                  style: const pw.TextStyle(
                    fontSize: 8,
                    color: PdfColors.grey700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    return Uint8List.fromList(await doc.save());
  }

  /// (b) Generates a clean HRA Rent Receipt PDF with Landlord PAN & Revenue Stamp box.
  Future<Uint8List> buildHraRentReceiptPdf(HraRentReceiptData data) async {
    final words = amountToWordsInr(data.monthlyRent);
    final doc = pw.Document(
      title: 'HRA Rent Receipt ${data.receiptNumber}',
      creator: 'DocForge Offline',
    );

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Container(
              padding: const pw.EdgeInsets.all(20),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(
                  color: PdfColor.fromInt(0xFF334155),
                  width: 1.4,
                ),
                borderRadius: pw.BorderRadius.circular(8),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                children: [
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            'RENT RECEIPT',
                            style: pw.TextStyle(
                              fontSize: 20,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColor.fromInt(0xFF4F46E5),
                            ),
                          ),
                          pw.Text(
                            '(For HRA Exemption u/s 10(13A) of Income Tax Act)',
                            style: const pw.TextStyle(
                              fontSize: 9,
                              color: PdfColors.grey700,
                            ),
                          ),
                        ],
                      ),
                      pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.end,
                        children: [
                          pw.Text(
                            'Receipt No: ${_safeText(data.receiptNumber)}',
                            style: pw.TextStyle(
                              fontSize: 10.5,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                          pw.Text(
                            'Date: ${_formatDate(data.receiptDate)}',
                            style: const pw.TextStyle(fontSize: 10),
                          ),
                        ],
                      ),
                    ],
                  ),
                  pw.Divider(height: 22),
                  pw.Text(
                    'Received with thanks from ${_safeText(data.tenantName)} a sum of INR ${data.monthlyRent.toStringAsFixed(2)} ($words) towards monthly house rent for the period ${_safeText(data.periodLabel)} in respect of residential premises situated at:',
                    style: const pw.TextStyle(fontSize: 11.5, lineSpacing: 5),
                  ),
                  pw.SizedBox(height: 12),
                  pw.Container(
                    padding: const pw.EdgeInsets.all(10),
                    decoration: pw.BoxDecoration(
                      color: PdfColors.grey100,
                      borderRadius: pw.BorderRadius.circular(6),
                    ),
                    child: pw.Text(
                      _safeText(data.propertyAddress),
                      style: pw.TextStyle(
                        fontSize: 10.5,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ),
                  pw.SizedBox(height: 16),
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            'Rent Amount: INR ${data.monthlyRent.toStringAsFixed(2)}',
                            style: pw.TextStyle(
                              fontSize: 12,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                          pw.SizedBox(height: 4),
                          pw.Text(
                            'Payment Mode: ${_safeText(data.paymentMode)}',
                            style: const pw.TextStyle(fontSize: 10),
                          ),
                          pw.SizedBox(height: 4),
                          pw.Text(
                            'Landlord Name: ${_safeText(data.landlordName)}',
                            style: pw.TextStyle(
                              fontSize: 10.5,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                          if (data.landlordPan.trim().isNotEmpty)
                            pw.Text(
                              'Landlord PAN: ${_safeText(data.landlordPan.toUpperCase())}',
                              style: pw.TextStyle(
                                fontSize: 10.5,
                                fontWeight: pw.FontWeight.bold,
                              ),
                            ),
                        ],
                      ),
                      pw.Column(
                        children: [
                          pw.Container(
                            width: 82,
                            height: 68,
                            alignment: pw.Alignment.center,
                            decoration: pw.BoxDecoration(
                              border: pw.Border.all(
                                color: PdfColors.grey600,
                                style: pw.BorderStyle.dashed,
                              ),
                              borderRadius: pw.BorderRadius.circular(4),
                            ),
                            child: pw.Text(
                              'Affix Re. 1\nRevenue Stamp',
                              textAlign: pw.TextAlign.center,
                              style: const pw.TextStyle(
                                fontSize: 8,
                                color: PdfColors.grey700,
                              ),
                            ),
                          ),
                          pw.SizedBox(height: 14),
                          pw.Container(
                            width: 140,
                            height: 1,
                            color: PdfColors.grey700,
                          ),
                          pw.SizedBox(height: 4),
                          pw.Text(
                            'Signature of Landlord',
                            style: const pw.TextStyle(fontSize: 9),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    return Uint8List.fromList(await doc.save());
  }

  /// (c) Generates a clean single-column ATS-friendly Resume A4 PDF.
  Future<Uint8List> buildAtsResumePdf(ResumeTemplateData data) async {
    final doc = pw.Document(
      title: '${_safeText(data.fullName)} - Resume',
      creator: 'DocForge Offline',
    );

    final contactParts = <String>[
      if (data.email.trim().isNotEmpty) _safeText(data.email.trim()),
      if (data.phone.trim().isNotEmpty) _safeText(data.phone.trim()),
      if (data.location.trim().isNotEmpty) _safeText(data.location.trim()),
      if (data.websiteOrLinkedIn.trim().isNotEmpty)
        _safeText(data.websiteOrLinkedIn.trim()),
    ];

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.symmetric(horizontal: 34, vertical: 30),
        build: (_) => [
          // Name & Contact Header
          pw.Text(
            _safeText(data.fullName),
            style: pw.TextStyle(
              fontSize: 21,
              fontWeight: pw.FontWeight.bold,
              color: PdfColor.fromInt(0xFF0F172A),
            ),
          ),
          if (data.headline.trim().isNotEmpty) ...[
            pw.SizedBox(height: 2),
            pw.Text(
              _safeText(data.headline),
              style: pw.TextStyle(
                fontSize: 11.5,
                fontWeight: pw.FontWeight.bold,
                color: PdfColor.fromInt(0xFF334155),
              ),
            ),
          ],
          if (contactParts.isNotEmpty) ...[
            pw.SizedBox(height: 4),
            pw.Text(
              contactParts.join('  |  '),
              style: const pw.TextStyle(
                fontSize: 9.5,
                color: PdfColors.grey800,
              ),
            ),
          ],
          pw.SizedBox(height: 10),

          // Professional Summary
          if (data.summary.trim().isNotEmpty) ...[
            _resumeSectionHeader('PROFESSIONAL SUMMARY'),
            pw.Text(
              _safeText(data.summary),
              style: const pw.TextStyle(fontSize: 10, lineSpacing: 3),
            ),
            pw.SizedBox(height: 10),
          ],

          // Core Skills
          if (data.skills.isNotEmpty) ...[
            _resumeSectionHeader('SKILLS'),
            pw.Text(
              data.skills.map(_safeText).where((s) => s.isNotEmpty).join(', '),
              style: const pw.TextStyle(fontSize: 10, lineSpacing: 3),
            ),
            pw.SizedBox(height: 10),
          ],

          // Experience
          if (data.experiences.isNotEmpty) ...[
            _resumeSectionHeader('EXPERIENCE'),
            for (final exp in data.experiences) ...[
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Expanded(
                    child: pw.Text(
                      '${_safeText(exp.role)} - ${_safeText(exp.company)}',
                      style: pw.TextStyle(
                        fontSize: 10.5,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ),
                  pw.Text(
                    _safeText(exp.period),
                    style: const pw.TextStyle(
                      fontSize: 9.5,
                      color: PdfColors.grey700,
                    ),
                  ),
                ],
              ),
              pw.SizedBox(height: 3),
              for (final b in exp.bullets)
                if (b.trim().isNotEmpty)
                  pw.Padding(
                    padding: const pw.EdgeInsets.only(left: 10, bottom: 2.5),
                    child: pw.Row(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text('- ', style: const pw.TextStyle(fontSize: 10)),
                        pw.Expanded(
                          child: pw.Text(
                            _safeText(b.trim()),
                            style: const pw.TextStyle(
                              fontSize: 9.8,
                              lineSpacing: 2,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              pw.SizedBox(height: 7),
            ],
          ],

          // Education
          if (data.education.isNotEmpty) ...[
            _resumeSectionHeader('EDUCATION'),
            for (final edu in data.education) ...[
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Expanded(
                    child: pw.Text(
                      '${_safeText(edu.degree)}, ${_safeText(edu.institution)}',
                      style: pw.TextStyle(
                        fontSize: 10,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ),
                  pw.Text(
                    _safeText(
                      edu.score.trim().isEmpty
                          ? edu.year
                          : '${edu.year} (${edu.score})',
                    ),
                    style: const pw.TextStyle(
                      fontSize: 9.5,
                      color: PdfColors.grey700,
                    ),
                  ),
                ],
              ),
              pw.SizedBox(height: 5),
            ],
          ],
        ],
      ),
    );

    return Uint8List.fromList(await doc.save());
  }

  static pw.Widget _partyBox({
    required String label,
    required String name,
    required String gstin,
    required String address,
  }) {
    return pw.Container(
      padding: const pw.EdgeInsets.all(10),
      decoration: pw.BoxDecoration(
        borderRadius: pw.BorderRadius.circular(6),
        border: pw.Border.all(color: PdfColors.grey300),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            label,
            style: pw.TextStyle(
              fontSize: 8,
              fontWeight: pw.FontWeight.bold,
              color: PdfColor.fromInt(0xFF4F46E5),
            ),
          ),
          pw.SizedBox(height: 3),
          pw.Text(
            _safeText(name),
            style: pw.TextStyle(fontSize: 10.5, fontWeight: pw.FontWeight.bold),
          ),
          if (gstin.trim().isNotEmpty)
            pw.Text(
              'GSTIN: ${_safeText(gstin.toUpperCase())}',
              style: const pw.TextStyle(fontSize: 9),
            ),
          if (address.trim().isNotEmpty)
            pw.Text(
              _safeText(address),
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
            ),
        ],
      ),
    );
  }

  static pw.Widget _summaryRow(String label, String value, {bool bold = false}) {
    final style = pw.TextStyle(
      fontSize: bold ? 10.5 : 9.5,
      fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
    );
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(label, style: style),
          pw.Text(value, style: style),
        ],
      ),
    );
  }

  static pw.Widget _resumeSectionHeader(String title) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Text(
          title,
          style: pw.TextStyle(
            fontSize: 11,
            fontWeight: pw.FontWeight.bold,
            letterSpacing: 0.6,
            color: PdfColor.fromInt(0xFF0F172A),
          ),
        ),
        pw.Container(
          height: 1,
          color: PdfColor.fromInt(0xFFCBD5E1),
          margin: const pw.EdgeInsets.only(top: 2, bottom: 6),
        ),
      ],
    );
  }

  static String _formatDate(DateTime d) {
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  }

  static String _safeText(String raw) {
    final buf = StringBuffer();
    for (final rune in raw.runes) {
      if (rune == 0x0A ||
          (rune >= 0x20 && rune <= 0x7E) ||
          (rune >= 0xA0 && rune <= 0xFF)) {
        buf.writeCharCode(rune);
      } else {
        buf.write(' ');
      }
    }
    return buf.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String _indianIntToWords(int n) {
    if (n == 0) return 'Zero';
    const ones = [
      '',
      'One',
      'Two',
      'Three',
      'Four',
      'Five',
      'Six',
      'Seven',
      'Eight',
      'Nine',
      'Ten',
      'Eleven',
      'Twelve',
      'Thirteen',
      'Fourteen',
      'Fifteen',
      'Sixteen',
      'Seventeen',
      'Eighteen',
      'Nineteen',
    ];
    const tens = [
      '',
      '',
      'Twenty',
      'Thirty',
      'Forty',
      'Fifty',
      'Sixty',
      'Seventy',
      'Eighty',
      'Ninety',
    ];

    String twoDigits(int v) {
      if (v < 20) return ones[v];
      final t = tens[v ~/ 10];
      final o = ones[v % 10];
      return o.isEmpty ? t : '$t $o';
    }

    final parts = <String>[];
    final crore = n ~/ 10000000;
    var rem = n % 10000000;
    final lakh = rem ~/ 100000;
    rem %= 100000;
    final thousand = rem ~/ 1000;
    rem %= 1000;
    final hundred = rem ~/ 100;
    final rest = rem % 100;

    if (crore > 0) parts.add('${_indianIntToWords(crore)} Crore');
    if (lakh > 0) parts.add('${twoDigits(lakh)} Lakh');
    if (thousand > 0) parts.add('${twoDigits(thousand)} Thousand');
    if (hundred > 0) parts.add('${ones[hundred]} Hundred');
    if (rest > 0) parts.add(twoDigits(rest));

    return parts.join(' ').trim();
  }
}

final documentTemplatesServiceProvider = Provider<DocumentTemplatesService>(
  (ref) => DocumentTemplatesService(),
);
