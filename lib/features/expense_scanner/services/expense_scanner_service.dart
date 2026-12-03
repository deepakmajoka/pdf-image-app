import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/database/history_db.dart';

/// Parsed structured values extracted from an expense receipt / bill photo.
class ParsedReceiptData {
  const ParsedReceiptData({
    required this.merchantName,
    required this.date,
    required this.totalAmount,
    required this.suggestedCategory,
    required this.rawText,
  });

  final String merchantName;
  final DateTime date;
  final double? totalAmount;
  final String suggestedCategory;
  final String rawText;
}

typedef ReceiptOcrFn = Future<String> Function(File uprightFile);

/// Offline Receipt OCR parser, SQLite `expenses` repository facade, and
/// Monthly PDF / CSV Expense Report generator.
class ExpenseScannerService {
  ExpenseScannerService({
    required HistoryDb historyDb,
    ReceiptOcrFn? ocrFn,
  }) : _historyDb = historyDb,
       _ocrFn = ocrFn ?? _defaultMlKitOcr;

  static const List<String> categories = <String>[
    'Food',
    'Fuel',
    'Travel',
    'Office',
    'Medical',
    'Other',
  ];

  final HistoryDb _historyDb;
  final ReceiptOcrFn _ocrFn;

  static const Set<String> _genericHeaders = <String>{
    'tax invoice',
    'retail invoice',
    'cash memo',
    'invoice',
    'receipt',
    'bill',
    'bill of supply',
    'welcome',
    'customer copy',
    'original',
    'duplicate',
  };

  static const Map<String, int> _monthMap = <String, int>{
    'jan': 1,
    'january': 1,
    'feb': 2,
    'february': 2,
    'mar': 3,
    'march': 3,
    'apr': 4,
    'april': 4,
    'may': 5,
    'jun': 6,
    'june': 6,
    'jul': 7,
    'july': 7,
    'aug': 8,
    'august': 8,
    'sep': 9,
    'sept': 9,
    'september': 9,
    'oct': 10,
    'october': 10,
    'nov': 11,
    'november': 11,
    'dec': 12,
    'december': 12,
  };

  /// Copies [imageFile] into permanent offline receipt storage (`Receipts/`),
  /// runs ML Kit OCR on the upright image, and parses merchant/date/total/category.
  Future<({ParsedReceiptData parsed, String savedReceiptPath})> scanReceipt(
    File imageFile,
  ) async {
    if (!await imageFile.exists()) {
      throw ArgumentError('Selected receipt image does not exist.');
    }

    final rawBytes = await imageFile.readAsBytes();
    final uprightBytes = await Isolate.run(() => _normalizeReceiptJpg(rawBytes));

    final docsDir = await getApplicationDocumentsDirectory();
    final receiptsDir = Directory(
      p.join(docsDir.path, 'DocForgeOutputs', 'Receipts'),
    );
    if (!await receiptsDir.exists()) {
      await receiptsDir.create(recursive: true);
    }

    final savedReceipt = File(
      p.join(
        receiptsDir.path,
        'receipt_${DateTime.now().microsecondsSinceEpoch}.jpg',
      ),
    );
    await savedReceipt.writeAsBytes(uprightBytes, flush: true);

    final rawText = await _ocrFn(savedReceipt);
    final parsed = parseReceiptText(rawText);
    return (parsed: parsed, savedReceiptPath: savedReceipt.path);
  }

  /// Pure-Dart receipt parser extracting merchant, bill date, largest currency/total
  /// amount, and best-fit category from OCR text.
  static ParsedReceiptData parseReceiptText(String rawText) {
    final lines = rawText
        .split(RegExp(r'[\r\n]+'))
        .map((l) => l.replaceAll(RegExp(r'\s+'), ' ').trim())
        .where((l) => l.isNotEmpty)
        .toList(growable: false);

    // 1. Merchant Name (first meaningful header line)
    String merchant = '';
    for (final line in lines.take(7)) {
      final lower = line.toLowerCase();
      if (_genericHeaders.contains(lower)) continue;
      if (RegExp(
        r'\b(gstin|gst|tin|cin|phone|tel|mob|bill\s*no|inv|invoice\s*no|date)\b',
        caseSensitive: false,
      ).hasMatch(lower)) {
        continue;
      }
      if (!RegExp(r'[A-Za-z]{2,}').hasMatch(line)) continue;
      final digitCount = RegExp(r'\d').allMatches(line).length;
      if (digitCount > line.length / 2) continue;
      merchant = line;
      break;
    }
    if (merchant.isEmpty) {
      merchant = lines.isNotEmpty ? lines.first : 'Receipt Expense';
    }

    // 2. Date extraction across common numeric and named-month formats
    final date = _extractDate(rawText) ?? DateTime.now();

    // 3. Total / Largest currency amount extraction
    final totalAmount = _extractLargestTotal(lines);

    // 4. Category inference
    final category = _inferCategory(rawText);

    return ParsedReceiptData(
      merchantName: merchant,
      date: date,
      totalAmount: totalAmount,
      suggestedCategory: category,
      rawText: rawText,
    );
  }

  static double? _extractLargestTotal(List<String> lines) {
    final totalKeywordRe = RegExp(
      r'\b(grand\s*total|net\s*payable|total\s*payable|amount\s*payable|net\s*total|amount\s*due|balance\s*due|invoice\s*total|bill\s*total|total\s*amount|total)\b',
      caseSensitive: false,
    );
    final ignoreLineRe = RegExp(
      r'\b(gstin|gst\s*no|tin|cin|pan|phone|tel|mob|mobile|ph:|invoice\s*no|bill\s*no|order\s*id|card\s*no|qty|quantity|hsn|sac)\b',
      caseSensitive: false,
    );

    final currencyAmountRe = RegExp(
      r'(?:₹|Rs\.?|INR|\$|€|£)\s*([0-9]{1,3}(?:,[0-9]{2,3})*(?:\.[0-9]{1,2})?|[0-9]+(?:\.[0-9]{1,2})?)',
      caseSensitive: false,
    );
    final decimalAmountRe = RegExp(
      r'\b([0-9]{1,3}(?:,[0-9]{2,3})*\.[0-9]{2}|[0-9]+\.[0-9]{2})\b',
    );
    final plainNumberRe = RegExp(r'\b([0-9]{1,6}(?:,[0-9]{2,3})*)\b');

    final keywordAmounts = <double>[];
    final allCurrencyAmounts = <double>[];

    for (final line in lines) {
      if (ignoreLineRe.hasMatch(line) && !totalKeywordRe.hasMatch(line)) {
        continue;
      }

      final hasKeyword = totalKeywordRe.hasMatch(line);
      var foundOnLine = false;

      for (final m in currencyAmountRe.allMatches(line)) {
        final v = _parseNum(m.group(1));
        if (v != null && v > 0 && v < 10000000) {
          allCurrencyAmounts.add(v);
          if (hasKeyword) keywordAmounts.add(v);
          foundOnLine = true;
        }
      }

      for (final m in decimalAmountRe.allMatches(line)) {
        final v = _parseNum(m.group(1));
        if (v != null && v > 0 && v < 10000000) {
          allCurrencyAmounts.add(v);
          if (hasKeyword) keywordAmounts.add(v);
          foundOnLine = true;
        }
      }

      if (hasKeyword && !foundOnLine) {
        for (final m in plainNumberRe.allMatches(line)) {
          final v = _parseNum(m.group(1));
          if (v != null && v > 0 && v < 1000000) {
            keywordAmounts.add(v);
          }
        }
      }
    }

    if (keywordAmounts.isNotEmpty) {
      return keywordAmounts.reduce(math.max);
    }
    if (allCurrencyAmounts.isNotEmpty) {
      return allCurrencyAmounts.reduce(math.max);
    }
    return null;
  }

  static double? _parseNum(String? raw) {
    if (raw == null) return null;
    return double.tryParse(raw.replaceAll(',', '').trim());
  }

  static DateTime? _extractDate(String rawText) {
    // 1. YYYY-MM-DD or YYYY/MM/DD
    final isoMatch = RegExp(
      r'\b(20\d{2}|19\d{2})[-/](\d{1,2})[-/](\d{1,2})\b',
    ).firstMatch(rawText);
    if (isoMatch != null) {
      final y = int.parse(isoMatch.group(1)!);
      final m = int.parse(isoMatch.group(2)!);
      final d = int.parse(isoMatch.group(3)!);
      final parsed = _safeDate(y, m, d);
      if (parsed != null) return parsed;
    }

    // 2. DD/MM/YYYY or DD-MM-YYYY or DD/MM/YY
    final dmyMatch = RegExp(
      r'\b(\d{1,2})[-/.](\d{1,2})[-/.](\d{2,4})\b',
    ).firstMatch(rawText);
    if (dmyMatch != null) {
      final p1 = int.parse(dmyMatch.group(1)!);
      final p2 = int.parse(dmyMatch.group(2)!);
      var y = int.parse(dmyMatch.group(3)!);
      if (y < 100) y += 2000;
      // If p2 > 12 (US MM/DD), swap cleanly.
      final day = p2 > 12 ? p2 : p1;
      final month = p2 > 12 ? p1 : p2;
      final parsed = _safeDate(y, month, day);
      if (parsed != null) return parsed;
    }

    // 3. "12 Nov 2026" or "12-Nov-26"
    final namedDayFirst = RegExp(
      r'\b(\d{1,2})[\s\-]+([A-Za-z]{3,9})[\s,\-]+(\d{2,4})\b',
    ).firstMatch(rawText);
    if (namedDayFirst != null) {
      final d = int.parse(namedDayFirst.group(1)!);
      final month = _monthMap[namedDayFirst.group(2)!.toLowerCase()];
      var y = int.parse(namedDayFirst.group(3)!);
      if (y < 100) y += 2000;
      if (month != null) {
        final parsed = _safeDate(y, month, d);
        if (parsed != null) return parsed;
      }
    }

    // 4. "Nov 12, 2026"
    final namedMonthFirst = RegExp(
      r'\b([A-Za-z]{3,9})\s+(\d{1,2}),?\s+(\d{4})\b',
    ).firstMatch(rawText);
    if (namedMonthFirst != null) {
      final month = _monthMap[namedMonthFirst.group(1)!.toLowerCase()];
      final d = int.parse(namedMonthFirst.group(2)!);
      final y = int.parse(namedMonthFirst.group(3)!);
      if (month != null) {
        final parsed = _safeDate(y, month, d);
        if (parsed != null) return parsed;
      }
    }

    return null;
  }

  static DateTime? _safeDate(int year, int month, int day) {
    if (year < 1990 || year > 2100 || month < 1 || month > 12 || day < 1 || day > 31) {
      return null;
    }
    final dt = DateTime(year, month, day);
    if (dt.year != year || dt.month != month || dt.day != day) return null;
    return dt;
  }

  static String _inferCategory(String rawText) {
    final lower = rawText.toLowerCase();
    if (RegExp(
      r'\b(petrol|diesel|cng|fuel|hpcl|bpcl|iocl|indian oil|bharat petroleum|shell|pump)\b',
    ).hasMatch(lower)) {
      return 'Fuel';
    }
    if (RegExp(
      r'\b(pharmacy|chemist|clinic|hospital|medical|medicine|apollo|medplus|diagnostic|tablet|pathology)\b',
    ).hasMatch(lower)) {
      return 'Medical';
    }
    if (RegExp(
      r'\b(uber|ola|rapido|irctc|flight|indigo|airlines|metro|railway|toll|fastag|hotel|cab|taxi|parking)\b',
    ).hasMatch(lower)) {
      return 'Travel';
    }
    if (RegExp(
      r'\b(restaurant|cafe|coffee|bistro|bakery|kitchen|dining|zomato|swiggy|pizza|burger|biryani|tea|food)\b',
    ).hasMatch(lower)) {
      return 'Food';
    }
    if (RegExp(
      r'\b(stationery|printer|toner|paper|office|courier|fedex|dtdc|hardware|electronics|software)\b',
    ).hasMatch(lower)) {
      return 'Office';
    }
    return 'Other';
  }

  Future<ExpenseRecord> saveExpense(ExpenseRecord record) {
    if (record.id == null) {
      return _historyDb.insertExpense(record);
    }
    return _historyDb.updateExpense(record).then((_) => record);
  }

  Future<List<ExpenseRecord>> getMonthlyExpenses(DateTime month) {
    return _historyDb.getExpensesForMonth(month);
  }

  Future<void> deleteExpense(int id) {
    return _historyDb.deleteExpense(id);
  }

  /// Generates RFC-4180 CSV bytes for a monthly expense report.
  static Uint8List buildMonthlyCsvBytes(
    List<ExpenseRecord> items,
    DateTime month,
  ) {
    final buf = StringBuffer();
    final monthLabel = '${_monthShort(month.month)} ${month.year}';
    buf.writeln('DocForge Offline - Monthly Expense Report ($monthLabel)');
    buf.writeln('Date,Merchant,Category,Amount,Receipt Path');

    var grandTotal = 0.0;
    final categoryTotals = <String, double>{};

    for (final e in items) {
      grandTotal += e.totalAmount;
      categoryTotals[e.category] =
          (categoryTotals[e.category] ?? 0.0) + e.totalAmount;
      final d = _formatYmd(e.date);
      buf.writeln(
        '${_csvCell(d)},${_csvCell(e.merchantName)},${_csvCell(e.category)},${e.totalAmount.toStringAsFixed(2)},${_csvCell(e.receiptPath)}',
      );
    }

    buf.writeln();
    buf.writeln('Category Breakdown,Amount');
    for (final entry in categoryTotals.entries) {
      buf.writeln(
        '${_csvCell(entry.key)},${entry.value.toStringAsFixed(2)}',
      );
    }
    buf.writeln('TOTAL (${items.length} receipts),${grandTotal.toStringAsFixed(2)}');

    return Uint8List.fromList(utf8.encode(buf.toString()));
  }

  /// Generates a styled A4 multi-page PDF Monthly Expense Statement.
  static Future<Uint8List> buildMonthlyPdfBytes(
    List<ExpenseRecord> items,
    DateTime month,
  ) async {
    final monthLabel = '${_monthShort(month.month)} ${month.year}';
    var grandTotal = 0.0;
    final categoryTotals = <String, double>{};
    for (final e in items) {
      grandTotal += e.totalAmount;
      categoryTotals[e.category] =
          (categoryTotals[e.category] ?? 0.0) + e.totalAmount;
    }

    final doc = pw.Document(
      title: 'Monthly Expense Report - $monthLabel',
      creator: 'DocForge Offline',
    );

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (context) => [
          pw.Container(
            padding: const pw.EdgeInsets.all(16),
            decoration: pw.BoxDecoration(
              color: PdfColor.fromInt(0xFF4F46E5),
              borderRadius: pw.BorderRadius.circular(10),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'Monthly Expense Report',
                      style: pw.TextStyle(
                        color: PdfColors.white,
                        fontSize: 18,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    pw.SizedBox(height: 4),
                    pw.Text(
                      '$monthLabel  |  ${items.length} recorded receipts',
                      style: const pw.TextStyle(
                        color: PdfColors.white,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
                pw.Text(
                  'Total: ${grandTotal.toStringAsFixed(2)}',
                  style: pw.TextStyle(
                    color: PdfColors.white,
                    fontSize: 16,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 16),
          if (categoryTotals.isNotEmpty) ...[
            pw.Text(
              'Category Summary',
              style: pw.TextStyle(
                fontSize: 13,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.SizedBox(height: 6),
            pw.TableHelper.fromTextArray(
              headerDecoration: const pw.BoxDecoration(
                color: PdfColors.grey200,
              ),
              headerStyle: pw.TextStyle(
                fontWeight: pw.FontWeight.bold,
                fontSize: 10,
              ),
              cellStyle: const pw.TextStyle(fontSize: 10),
              headers: const ['Category', 'Subtotal'],
              data: categoryTotals.entries
                  .map((e) => [e.key, e.value.toStringAsFixed(2)])
                  .toList(growable: false),
            ),
            pw.SizedBox(height: 16),
          ],
          pw.Text(
            'Itemized Expenses',
            style: pw.TextStyle(
              fontSize: 13,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
          pw.SizedBox(height: 6),
          if (items.isEmpty)
            pw.Text(
              'No expenses logged for $monthLabel.',
              style: const pw.TextStyle(fontSize: 11),
            )
          else
            pw.TableHelper.fromTextArray(
              headerDecoration: pw.BoxDecoration(
                color: PdfColor.fromInt(0xFFE0E7FF),
              ),
              headerStyle: pw.TextStyle(
                fontWeight: pw.FontWeight.bold,
                fontSize: 10,
              ),
              cellStyle: const pw.TextStyle(fontSize: 9.5),
              headers: const ['Date', 'Merchant', 'Category', 'Amount'],
              data: items
                  .map(
                    (e) => [
                      _formatYmd(e.date),
                      _asciiSafe(e.merchantName),
                      e.category,
                      e.totalAmount.toStringAsFixed(2),
                    ],
                  )
                  .toList(growable: false),
            ),
        ],
      ),
    );

    return Uint8List.fromList(await doc.save());
  }

  static String _csvCell(String raw) {
    final escaped = raw.replaceAll('"', '""');
    return '"$escaped"';
  }

  static String _formatYmd(DateTime d) {
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  static String _monthShort(int m) {
    const names = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return names[(m - 1).clamp(0, 11)];
  }

  static String _asciiSafe(String raw) {
    final buf = StringBuffer();
    for (final rune in raw.runes) {
      if ((rune >= 0x20 && rune <= 0x7E) || (rune >= 0xA0 && rune <= 0xFF)) {
        buf.writeCharCode(rune);
      } else {
        buf.write(' ');
      }
    }
    return buf.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static Future<String> _defaultMlKitOcr(File uprightFile) async {
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final input = InputImage.fromFilePath(uprightFile.path);
      final recognized = await recognizer.processImage(input);
      return recognized.text;
    } finally {
      await recognizer.close();
    }
  }
}

Uint8List _normalizeReceiptJpg(Uint8List rawBytes) {
  final decoded = img.decodeImage(rawBytes);
  if (decoded == null) {
    throw StateError('Unable to decode receipt image.');
  }
  var oriented = img.bakeOrientation(decoded);
  final maxSide = math.max(oriented.width, oriented.height);
  if (maxSide > 2200) {
    final scale = 2200 / maxSide;
    oriented = img.copyResize(
      oriented,
      width: math.max(1, (oriented.width * scale).round()),
      height: math.max(1, (oriented.height * scale).round()),
      interpolation: img.Interpolation.linear,
    );
  }
  return Uint8List.fromList(img.encodeJpg(oriented, quality: 90));
}

final expenseScannerServiceProvider = Provider<ExpenseScannerService>((ref) {
  final db = ref.watch(historyDbProvider);
  return ExpenseScannerService(historyDb: db);
});
