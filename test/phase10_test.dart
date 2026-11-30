import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:offlineerp/core/database/history_db.dart';
import 'package:offlineerp/features/exif_cleaner/presentation/exif_cleaner_screen.dart';
import 'package:offlineerp/features/exif_cleaner/services/exif_cleaner_service.dart';
import 'package:offlineerp/features/qr_tool/presentation/qr_barcode_screen.dart';
import 'package:offlineerp/features/qr_tool/services/qr_generator_service.dart';
import 'package:offlineerp/features/reminders/presentation/expiry_reminders_screen.dart';
import 'package:offlineerp/features/reminders/services/expiry_reminder_service.dart';
import 'package:offlineerp/features/tools/domain/tool_definition.dart';

class _InMemoryHistoryDb extends HistoryDb {
  final Map<int, HistoryRecord> _files = <int, HistoryRecord>{};
  final Map<int, DocumentReminder> _reminders = <int, DocumentReminder>{};
  int _nextId = 1;

  @override
  Future<HistoryRecord> insertRecord(HistoryRecord record) async {
    final id = _nextId++;
    final saved = record.copyWith(id: id);
    _files[id] = saved;
    return saved;
  }

  @override
  Future<List<HistoryRecord>> getAllRecords({
    String? query,
    String? fileType,
  }) async {
    return _files.values.toList();
  }

  @override
  Future<int> deleteRecord(int id) async {
    _reminders.remove(id);
    return _files.remove(id) != null ? 1 : 0;
  }

  @override
  Future<DocumentReminder> upsertReminder(DocumentReminder reminder) async {
    final saved = reminder.copyWith(id: reminder.id ?? _nextId++);
    _reminders[saved.historyId] = saved;
    return saved;
  }

  @override
  Future<DocumentReminder?> getReminderForHistory(int historyId) async {
    return _reminders[historyId];
  }

  @override
  Future<List<DocumentReminder>> getAllReminders() async {
    final list = _reminders.values.toList();
    list.sort((a, b) => a.expiryDate.compareTo(b.expiryDate));
    return list;
  }

  @override
  Future<int> deleteReminderByHistoryId(int historyId) async {
    return _reminders.remove(historyId) != null ? 1 : 0;
  }
}

Uint8List _sampleJpgWithExif() {
  final image = img.Image(width: 240, height: 180);
  img.fill(image, color: img.ColorRgb8(50, 120, 210));
  image.exif.imageIfd['Make'] = 'PixelTest';
  image.exif.imageIfd['Model'] = 'DocForgeCam-X1';
  image.exif.exifIfd['DateTimeOriginal'] = '2026:11:30 14:30:00';
  image.exif.gpsIfd[1] = img.IfdValueAscii('N');
  image.exif.gpsIfd[2] = img.IfdValueRational.list([
    img.IfdValueRational(28, 1).toRational(),
    img.IfdValueRational(36, 1).toRational(),
    img.IfdValueRational(50, 1).toRational(),
  ]);
  image.exif.gpsIfd[3] = img.IfdValueAscii('E');
  image.exif.gpsIfd[4] = img.IfdValueRational.list([
    img.IfdValueRational(77, 1).toRational(),
    img.IfdValueRational(12, 1).toRational(),
    img.IfdValueRational(32, 1).toRational(),
  ]);
  return Uint8List.fromList(img.encodeJpg(image, quality: 92));
}

void main() {
  test('QrGeneratorService builds UPI Payment, Wi-Fi, vCard & PNG bytes', () async {
    final upi = QrGeneratorService.buildUpiPaymentUri(
      upiId: 'merchant@okaxis',
      payeeName: 'DocForge Store',
      amount: '499.50',
      note: 'Scan & Pay',
    );
    expect(upi, startsWith('upi://pay?'));
    expect(upi, contains('pa=merchant%40okaxis'));
    expect(upi, contains('pn=DocForge+Store'));
    expect(upi, contains('am=499.50'));
    expect(upi, contains('cu=INR'));

    final wifi = QrGeneratorService.buildWifiPayload(
      ssid: 'OfficeWiFi',
      password: 'Secret123',
      security: 'WPA',
    );
    expect(wifi, 'WIFI:T:WPA;S:OfficeWiFi;P:Secret123;;');

    final vcard = QrGeneratorService.buildVCardPayload(
      fullName: 'Aarav Sharma',
      phone: '+919876543210',
      email: 'aarav@example.com',
    );
    expect(vcard, contains('BEGIN:VCARD'));
    expect(vcard, contains('FN:Aarav Sharma'));
    expect(vcard, contains('TEL:+919876543210'));

    final pngBytes = await QrGeneratorService().generateQrPngBytes(
      data: upi,
      sizePx: 256,
    );
    expect(pngBytes.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
  });

  test('ExifCleanerService inspects GPS/Camera/Timestamp and strips all EXIF cleanly', () async {
    final service = ExifCleanerService();
    final dirtyBytes = _sampleJpgWithExif();

    final before = await service.inspectBytes(dirtyBytes);
    expect(before.cameraMake, 'PixelTest');
    expect(before.cameraModel, 'DocForgeCam-X1');
    expect(before.timestamp, '2026:11:30 14:30:00');
    expect(before.hasGps, isTrue);
    expect(before.gpsLatitude, closeTo(28.613888, 0.001));
    expect(before.gpsLongitude, closeTo(77.208888, 0.001));
    expect(before.hasPrivacyMetadata, isTrue);

    final cleanBytes = await service.stripMetadata(dirtyBytes);
    final after = await service.inspectBytes(cleanBytes);
    expect(after.hasGps, isFalse);
    expect(after.cameraMake, isNull);
    expect(after.cameraModel, isNull);
    expect(after.timestamp, isNull);
    expect(after.allTags, isEmpty);
    expect(after.width, 240);
    expect(after.height, 180);
  });

  test('ExpiryReminderService 15d/1d schedule math, map roundtrip & storage cleanup', () async {
    final db = _InMemoryHistoryDb();
    final savedFile = await db.insertRecord(
      HistoryRecord(
        title: 'My Driving License',
        filePath: '/tmp/dl.pdf',
        fileType: 'pdf',
        sizeBytes: 2048,
        toolName: 'Document Scanner',
        createdAt: DateTime(2026, 11, 30),
      ),
    );

    final expiry = DateTime(2027, 1, 20);
    final plan = ExpiryReminderService.computeSchedules(
      expiry,
      now: DateTime(2026, 12, 1, 10, 0),
    );
    expect(plan.reminder15DaysAt, DateTime(2027, 1, 5, 9, 0));
    expect(plan.reminder1DayAt, DateTime(2027, 1, 19, 9, 0));

    final reminderService = ExpiryReminderService(historyDb: db);
    final savedReminder = await reminderService.setExpiryReminder(
      record: savedFile,
      expiryDate: expiry,
      category: 'Driving License',
    );
    expect(savedReminder.historyId, savedFile.id);
    expect(savedReminder.category, 'Driving License');

    // Verify SQLite map serialization roundtrip.
    final roundtripped = DocumentReminder.fromMap(savedReminder.toMap());
    expect(roundtripped.documentTitle, 'My Driving License');
    expect(roundtripped.category, 'Driving License');
    expect(roundtripped.notify15Days, isTrue);
    expect(roundtripped.notify1Day, isTrue);

    expect((await db.getAllReminders()).length, 1);
    await db.deleteRecord(savedFile.id!);
    expect(await db.getAllReminders(), isEmpty);
  });

  testWidgets('Phase 10 screens render cleanly and catalog registers tools', (
    tester,
  ) async {
    expect(ToolCatalog.all.any((t) => t.id == 'exif_cleaner' && t.isReady), isTrue);
    expect(
      ToolCatalog.all.any((t) => t.id == 'expiry_reminders' && t.isReady),
      isTrue,
    );

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: QrBarcodeScreen(initialMode: QrToolMode.generate),
        ),
      ),
    );
    expect(find.text('UPI Payment'), findsOneWidget);
    await tester.tap(find.text('UPI Payment'));
    await tester.pumpAndSettle();
    expect(find.text('UPI ID (pa)'), findsOneWidget);

    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: ExifCleanerScreen())),
    );
    expect(find.text('EXIF Viewer & Privacy Cleaner'), findsOneWidget);

    final testDb = _InMemoryHistoryDb();
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [historyDbProvider.overrideWithValue(testDb)],
        child: const MaterialApp(home: ExpiryRemindersScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Document Expiry Reminders'), findsOneWidget);
  });
}
