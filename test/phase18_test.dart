import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offlineerp/core/database/history_db.dart';
import 'package:offlineerp/core/router/app_router.dart';
import 'package:offlineerp/core/router/app_routes.dart';
import 'package:offlineerp/features/backup/presentation/backup_restore_screen.dart';
import 'package:offlineerp/features/backup/services/backup_service.dart';
import 'package:offlineerp/features/pdf_compare/presentation/pdf_compare_screen.dart';
import 'package:offlineerp/features/pdf_compare/services/pdf_compare_service.dart';
import 'package:offlineerp/features/tools/domain/tool_definition.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/widgets.dart' as pw;
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

class _MockBackupDb extends HistoryDb {
  List<Map<String, Object?>> historyRows = <Map<String, Object?>>[];
  List<Map<String, Object?>> settingRows = <Map<String, Object?>>[];
  List<Map<String, Object?>> reminderRows = <Map<String, Object?>>[];
  List<Map<String, Object?>> expenseRows = <Map<String, Object?>>[];

  @override
  Future<Map<String, List<Map<String, Object?>>>> exportAllTables() async {
    return <String, List<Map<String, Object?>>>{
      HistoryDb.tableName: historyRows,
      HistoryDb.settingsTable: settingRows,
      HistoryDb.remindersTable: reminderRows,
      HistoryDb.expensesTable: expenseRows,
    };
  }

  @override
  Future<void> restoreAllTables(
    Map<String, dynamic> snapshot, {
    required String remappedDocsDir,
  }) async {
    String remap(String oldPath) {
      if (oldPath.isEmpty) return '';
      const marker = 'DocForgeOutputs/';
      final idx = oldPath.indexOf(marker);
      if (idx != -1) {
        return p.joinAll([remappedDocsDir, ...oldPath.substring(idx).split('/')]);
      }
      return oldPath;
    }

    historyRows = (snapshot[HistoryDb.tableName] as List<dynamic>)
        .map((e) {
          final m = Map<String, Object?>.from(e as Map);
          m['filePath'] = remap((m['filePath'] as String?) ?? '');
          return m;
        })
        .toList();
    settingRows = (snapshot[HistoryDb.settingsTable] as List<dynamic>)
        .map((e) => Map<String, Object?>.from(e as Map))
        .toList();
    reminderRows = (snapshot[HistoryDb.remindersTable] as List<dynamic>)
        .map((e) => Map<String, Object?>.from(e as Map))
        .toList();
    expenseRows = (snapshot[HistoryDb.expensesTable] as List<dynamic>)
        .map((e) {
          final m = Map<String, Object?>.from(e as Map);
          m['receiptPath'] = remap((m['receiptPath'] as String?) ?? '');
          return m;
        })
        .toList();
  }
}

Future<Uint8List> _buildSampleTextPdf(List<String> lines) async {
  final doc = pw.Document();
  doc.addPage(
    pw.Page(
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [for (final line in lines) pw.Text(line)],
      ),
    ),
  );
  return Uint8List.fromList(await doc.save());
}

void main() {
  test('PdfCompareService detects added/removed lines and builds Summary PDF', () async {
    final pdfA = await _buildSampleTextPdf([
      'Agreement Clause 1: Confidentiality applies.',
      'Agreement Clause 2: Fee is INR 10,000.',
      'Agreement Clause 3: Governing law India.',
    ]);
    final pdfB = await _buildSampleTextPdf([
      'Agreement Clause 1: Confidentiality applies.',
      'Agreement Clause 2: Fee is INR 15,000.',
      'Agreement Clause 3: Governing law India.',
      'Agreement Clause 4: Added arbitration clause.',
    ]);

    final dir = await Directory.systemTemp.createTemp('docforge_cmp_');
    try {
      final fA = File(p.join(dir.path, 'v1.pdf'))..writeAsBytesSync(pdfA);
      final fB = File(p.join(dir.path, 'v2.pdf'))..writeAsBytesSync(pdfB);

      final service = PdfCompareService();
      final result = await service.compareFiles(
        pathA: fA.path,
        pathB: fB.path,
        nameA: 'Contract_v1.pdf',
        nameB: 'Contract_v2.pdf',
      );

      expect(result.unchangedCount, 2);
      expect(result.removedCount, 1);
      expect(result.addedCount, 2);
      expect(
        result.diffLines.any(
          (l) =>
              l.kind == DiffLineKind.removed &&
              l.text.contains('Fee is INR 10,000.'),
        ),
        isTrue,
      );
      expect(
        result.diffLines.any(
          (l) =>
              l.kind == DiffLineKind.added &&
              l.text.contains('Added arbitration clause.'),
        ),
        isTrue,
      );

      final summaryPdf = await service.buildComparisonSummaryPdf(result);
      expect(ascii.decode(summaryPdf.take(5).toList()), '%PDF-');
      final loaded = sf.PdfDocument(inputBytes: summaryPdf);
      final text = sf.PdfTextExtractor(loaded)
          .extractText()
          .replaceAll(RegExp(r'\s+'), ' ');
      loaded.dispose();
      expect(text, contains('Offline PDF Comparison Summary'));
      expect(text, contains('Added: +2'));
      expect(text, contains('Removed: -1'));
    } finally {
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  });

  test('BackupService exports encrypted .dfbak, rejects wrong password, and restores cross-device', () async {
    final sourceRoot = await Directory.systemTemp.createTemp('docforge_bak_src_');
    final targetRoot = await Directory.systemTemp.createTemp('docforge_bak_dst_');

    try {
      final outDir = Directory(p.join(sourceRoot.path, 'DocForgeOutputs', 'PDFs'))
        ..createSync(recursive: true);
      final sampleDoc = File(p.join(outDir.path, 'tax_return.pdf'));
      final sampleBytes = Uint8List.fromList(utf8.encode('%PDF-1.4\n%vault'));
      sampleDoc.writeAsBytesSync(sampleBytes);

      final srcDb = _MockBackupDb()
        ..historyRows = [
          {
            'id': 1,
            'title': 'tax_return',
            'filePath': sampleDoc.path,
            'fileType': 'pdf',
            'sizeBytes': sampleBytes.length,
            'toolName': 'Document Scanner',
            'createdAt': '2026-12-03T10:00:00.000',
          },
        ]
        ..settingRows = [
          {'key': 'export_auto_gallery', 'value': '1'},
        ]
        ..expenseRows = [
          {
            'id': 1,
            'merchantName': 'Metro Fuel',
            'date': '2026-12-01T10:00:00.000',
            'category': 'Fuel',
            'totalAmount': 1500.0,
            'receiptPath': sampleDoc.path,
          },
        ];

      final srcService = BackupService(
        historyDb: srcDb,
        docsDirProvider: () async => sourceRoot,
        databasesDirProvider: () async => sourceRoot.path,
      );

      final exported = await srcService.createEncryptedBackup(
        password: 'MyStrongOfflinePass#9',
      );
      expect(exported.fileCount, 1);
      expect(exported.historyCount, 1);
      expect(ascii.decode(exported.encryptedBytes.take(5).toList()), 'DFBK1');

      final dstDb = _MockBackupDb();
      final dstService = BackupService(
        historyDb: dstDb,
        docsDirProvider: () async => targetRoot,
        databasesDirProvider: () async => targetRoot.path,
      );

      // Wrong password must fail cleanly
      await expectLater(
        dstService.restoreEncryptedBackup(
          encryptedBytes: exported.encryptedBytes,
          password: 'WrongPassword',
        ),
        throwsA(isA<FormatException>()),
      );

      // Correct password restores files + remaps SQLite paths to targetRoot
      final restored = await dstService.restoreEncryptedBackup(
        encryptedBytes: exported.encryptedBytes,
        password: 'MyStrongOfflinePass#9',
      );
      expect(restored.restoredFilesCount, 1);
      expect(restored.historyCount, 1);
      expect(restored.expenseCount, 1);

      final restoredFilePath = dstDb.historyRows.first['filePath'] as String;
      expect(restoredFilePath, startsWith(targetRoot.path));
      expect(File(restoredFilePath).readAsBytesSync(), sampleBytes);
      expect(dstDb.settingRows.first['value'], '1');
    } finally {
      if (await sourceRoot.exists()) await sourceRoot.delete(recursive: true);
      if (await targetRoot.exists()) await targetRoot.delete(recursive: true);
    }
  });

  testWidgets('Phase 18 screens render cleanly & routes resolve in AppRouter', (
    tester,
  ) async {
    expect(ToolCatalog.byRoute(AppRoutes.pdfCompare), isNotNull);
    expect(ToolCatalog.byRoute(AppRoutes.backupRestore), isNotNull);

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          onGenerateRoute: AppRouter.onGenerateRoute,
          home: PdfCompareScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Offline PDF Compare'), findsOneWidget);
    expect(find.text('Pick Version A'), findsOneWidget);
    expect(find.text('Pick Version B'), findsOneWidget);

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          onGenerateRoute: AppRouter.onGenerateRoute,
          home: BackupRestoreScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Encrypted Backup & Restore'), findsOneWidget);
    expect(find.text('1. Export Encrypted Backup'), findsOneWidget);
    expect(find.text('2. Restore From Offline Backup'), findsOneWidget);
  });
}
