import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offlineerp/core/database/history_db.dart';
import 'package:offlineerp/core/router/app_router.dart';
import 'package:offlineerp/core/router/app_routes.dart';
import 'package:offlineerp/features/business_card/presentation/business_card_screen.dart';
import 'package:offlineerp/features/business_card/services/business_card_service.dart';
import 'package:offlineerp/features/expense_scanner/presentation/expense_tracker_screen.dart';
import 'package:offlineerp/features/expense_scanner/services/expense_scanner_service.dart';
import 'package:offlineerp/features/tools/domain/tool_definition.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

class _InMemoryExpenseDb extends HistoryDb {
  final List<ExpenseRecord> _expenses = <ExpenseRecord>[];
  int _nextId = 1;

  @override
  Future<ExpenseRecord> insertExpense(ExpenseRecord expense) async {
    final stored = expense.copyWith(id: _nextId++);
    _expenses.insert(0, stored);
    return stored;
  }

  @override
  Future<List<ExpenseRecord>> getAllExpenses() async {
    return List<ExpenseRecord>.from(_expenses);
  }

  @override
  Future<List<ExpenseRecord>> getExpensesForMonth(DateTime yearMonth) async {
    return _expenses
        .where(
          (e) =>
              e.date.year == yearMonth.year && e.date.month == yearMonth.month,
        )
        .toList(growable: false);
  }

  @override
  Future<int> deleteExpense(int id) async {
    _expenses.removeWhere((e) => e.id == id);
    return 1;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (call) async {
      return Directory.systemTemp.path;
    });
  });

  test('BusinessCardService parses Name, Phones, Email, Website, Company & exports vCard', () {
    const rawCard = '''
ACME CLOUD SOLUTIONS PVT LTD
Rahul Sharma
Senior Solutions Architect
Mob: +91 98765 43210
Tel: 011-45678910
rahul.sharma@acmecloud.in
www.acmecloud.in
Sector 62, Noida, 201309
''';

    final parsed = BusinessCardService.parseBusinessCardText(rawCard);
    expect(parsed.company, 'ACME CLOUD SOLUTIONS PVT LTD');
    expect(parsed.name, 'Rahul Sharma');
    expect(parsed.jobTitle, 'Senior Solutions Architect');
    expect(parsed.phones.length, 2);
    expect(parsed.phones.first, '+91 98765 43210');
    expect(parsed.email, 'rahul.sharma@acmecloud.in');
    expect(parsed.website, 'https://www.acmecloud.in');

    final service = BusinessCardService();
    final contact = service.buildContact(
      fullName: parsed.name,
      phones: parsed.phones,
      email: parsed.email,
      website: parsed.website,
      company: parsed.company,
      jobTitle: parsed.jobTitle,
    );
    final vcf = service.exportVCardString(contact);
    expect(vcf, contains('BEGIN:VCARD'));
    expect(vcf, contains('Rahul'));
    expect(vcf, contains('Sharma'));
    expect(vcf, contains('rahul.sharma@acmecloud.in'));
    expect(vcf, contains('ACME CLOUD SOLUTIONS PVT LTD'));
  });

  test('ExpenseScannerService parses receipt total, date, merchant & builds Monthly PDF + CSV', () async {
    const rawReceipt = '''
TAX INVOICE
INDIAN OIL PETROL PUMP
GSTIN: 07AAACI1681G1ZN
Date: 18/11/2026
MS Petrol 25.4 L
Subtotal: 2,400.00
CGST 0.00
GRAND TOTAL: Rs. 2,520.50
Thank you for visiting!
''';

    final parsed = ExpenseScannerService.parseReceiptText(rawReceipt);
    expect(parsed.merchantName, 'INDIAN OIL PETROL PUMP');
    expect(parsed.date.year, 2026);
    expect(parsed.date.month, 11);
    expect(parsed.date.day, 18);
    expect(parsed.totalAmount, 2520.50);
    expect(parsed.suggestedCategory, 'Fuel');

    final db = _InMemoryExpenseDb();
    final service = ExpenseScannerService(historyDb: db);
    await service.saveExpense(
      ExpenseRecord(
        merchantName: parsed.merchantName,
        date: parsed.date,
        category: parsed.suggestedCategory,
        totalAmount: parsed.totalAmount!,
      ),
    );
    await service.saveExpense(
      ExpenseRecord(
        merchantName: 'Cafe Aroma',
        date: DateTime(2026, 11, 20),
        category: 'Food',
        totalAmount: 480.00,
      ),
    );

    final novExpenses = await service.getMonthlyExpenses(DateTime(2026, 11));
    expect(novExpenses.length, 2);

    final csvBytes = ExpenseScannerService.buildMonthlyCsvBytes(
      novExpenses,
      DateTime(2026, 11),
    );
    final csvText = utf8.decode(csvBytes);
    expect(csvText, contains('INDIAN OIL PETROL PUMP'));
    expect(csvText, contains('2520.50'));
    expect(csvText, contains('TOTAL (2 receipts),3000.50'));

    final pdfBytes = await ExpenseScannerService.buildMonthlyPdfBytes(
      novExpenses,
      DateTime(2026, 11),
    );
    expect(ascii.decode(pdfBytes.take(5).toList()), '%PDF-');
    final loaded = sf.PdfDocument(inputBytes: pdfBytes);
    final extracted = sf.PdfTextExtractor(loaded)
        .extractText()
        .replaceAll(RegExp(r'\s+'), ' ');
    loaded.dispose();
    expect(extracted, contains('Monthly Expense Report'));
    expect(extracted, contains('INDIAN OIL PETROL PUMP'));
    expect(extracted, contains('3000.50'));
  });

  testWidgets('BusinessCardScreen renders cleanly & route resolves in AppRouter', (
    tester,
  ) async {
    expect(ToolCatalog.byRoute(AppRoutes.businessCardScanner), isNotNull);

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          onGenerateRoute: AppRouter.onGenerateRoute,
          home: BusinessCardScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Visiting Card Scanner'), findsOneWidget);
    expect(find.text('Save to Phone Contacts'), findsOneWidget);
  });

  testWidgets('ExpenseTrackerScreen renders monthly spend & route resolves in AppRouter', (
    tester,
  ) async {
    expect(ToolCatalog.byRoute(AppRoutes.expenseTracker), isNotNull);

    final fakeDb = _InMemoryExpenseDb();
    await fakeDb.insertExpense(
      ExpenseRecord(
        merchantName: 'Apollo Pharmacy',
        date: DateTime(DateTime.now().year, DateTime.now().month, 5),
        category: 'Medical',
        totalAmount: 650.0,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          historyDbProvider.overrideWithValue(fakeDb),
        ],
        child: const MaterialApp(
          onGenerateRoute: AppRouter.onGenerateRoute,
          home: ExpenseTrackerScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Receipt & Expense Tracker'), findsOneWidget);
    expect(find.text('Apollo Pharmacy'), findsOneWidget);
    expect(find.text('650.00'), findsWidgets);
  });
}
