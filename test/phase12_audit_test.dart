import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offlineerp/core/database/history_db.dart';
import 'package:offlineerp/core/services/export_settings_provider.dart';
import 'package:offlineerp/core/services/file_save_service.dart';
import 'package:offlineerp/core/services/permission_service.dart';
import 'package:offlineerp/core/utils/pdf_error_helper.dart';
import 'package:offlineerp/features/pdf_toolkit/services/pdf_toolkit_service.dart';
import 'package:offlineerp/features/settings/presentation/app_lock_settings_screen.dart';

class _InMemorySettingsDb extends HistoryDb {
  final Map<String, String> _kv = <String, String>{};

  @override
  Future<String?> getSetting(String key) async => _kv[key];

  @override
  Future<void> setSetting(String key, String value) async {
    _kv[key] = value;
  }
}

void main() {
  test('FileSaveService flags externally deleted files as isMissingFile', () async {
    final db = _InMemorySettingsDb();
    final service = FileSaveService(historyDb: db);
    final missingRecord = HistoryRecord(
      id: 99,
      title: 'Deleted_Externally',
      filePath: '/tmp/non_existent_docforge_file_12345.pdf',
      fileType: 'pdf',
      sizeBytes: 1024,
      toolName: 'Test',
      createdAt: DateTime.now(),
    );

    final openRes = await service.openFile(missingRecord);
    expect(openRes.success, isFalse);
    expect(openRes.isMissingFile, isTrue);

    final shareRes = await service.shareFile(missingRecord);
    expect(shareRes.success, isFalse);
    expect(shareRes.isMissingFile, isTrue);
  });

  test('PdfToolkitService validates corrupted PDF before opening', () async {
    final tempDir = await Directory.systemTemp.createTemp('docforge_audit_');
    final corrupt = File('${tempDir.path}/corrupt.pdf');
    await corrupt.writeAsBytes(Uint8List.fromList('NOT_A_PDF'.codeUnits));

    final toolkit = PdfToolkitService();
    await expectLater(
      toolkit.mergePdfs(pdfPaths: [corrupt.path, corrupt.path]),
      throwsA(isA<PdfValidationException>()),
    );
    await expectLater(
      toolkit.extractPages(pdfPath: corrupt.path, pageNumbers: [1]),
      throwsA(isA<PdfValidationException>()),
    );

    await tempDir.delete(recursive: true);
  });

  testWidgets('PermissionService.handleCameraError opens Settings dialog on denial', (
    tester,
  ) async {
    bool? handled;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  handled = await PermissionService.handleCameraError(
                    context,
                    Exception('camera_access_denied by OS'),
                  );
                },
                child: const Text('Trigger'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Trigger'));
    await tester.pumpAndSettle();

    expect(find.text('Camera Permission Required'), findsOneWidget);
    expect(find.text('Open App Settings'), findsOneWidget);

    await tester.tap(find.text('Not Now'));
    await tester.pumpAndSettle();
    expect(handled, isTrue);
  });

  testWidgets('Global Gallery & Downloads Export settings toggle persists cleanly', (
    tester,
  ) async {
    final db = _InMemorySettingsDb();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [historyDbProvider.overrideWithValue(db)],
        child: const MaterialApp(home: AppLockSettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Public Gallery & Downloads Export'), findsOneWidget);
    expect(find.text('Auto-Save Photos to Phone Gallery'), findsOneWidget);
    expect(find.text('Highlight Public Downloads Export'), findsOneWidget);

    await tester.tap(find.text('Highlight Public Downloads Export'));
    await tester.pumpAndSettle();

    expect(await db.getSetting('export_auto_downloads'), 'true');
  });

  test('ExportSettingsNotifier toggles persist in SQLite settings', () async {
    final db = _InMemorySettingsDb();
    final container = ProviderContainer(
      overrides: [historyDbProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);

    await container
        .read(exportSettingsProvider.notifier)
        .setAutoSaveImagesToGallery(true);
    expect(container.read(exportSettingsProvider).autoSaveImagesToGallery, isTrue);
    expect(await db.getSetting('export_auto_gallery'), 'true');
  });
}
