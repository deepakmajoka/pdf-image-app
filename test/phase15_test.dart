import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:offlineerp/core/database/history_db.dart';
import 'package:offlineerp/core/router/app_router.dart';
import 'package:offlineerp/core/router/app_routes.dart';
import 'package:offlineerp/core/services/file_save_service.dart';
import 'package:offlineerp/features/tools/domain/tool_definition.dart';
import 'package:offlineerp/features/wifi_transfer/presentation/wifi_transfer_screen.dart';
import 'package:offlineerp/features/wifi_transfer/services/wifi_transfer_service.dart';
import 'package:qr_flutter/qr_flutter.dart';

class _InMemoryHistoryDb extends HistoryDb {
  final List<HistoryRecord> _records = <HistoryRecord>[];
  int _nextId = 1;

  @override
  Future<HistoryRecord> insertRecord(HistoryRecord record) async {
    final stored = record.copyWith(id: _nextId++);
    _records.insert(0, stored);
    return stored;
  }

  @override
  Future<List<HistoryRecord>> getAllRecords({
    String? query,
    String? fileType,
  }) async {
    return List<HistoryRecord>.from(_records);
  }

  @override
  Future<void> close() async {}
}

class _AllowRealHttpOverrides extends HttpOverrides {}

class _TestWifiTransferService extends WifiTransferService {
  _TestWifiTransferService({
    required super.historyDb,
    required super.fileSaveService,
  });

  @override
  Future<String> detectLocalIp() async => '127.0.0.1';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory tempRoot;

  setUpAll(() async {
    tempRoot = await Directory.systemTemp.createTemp('docforge_phase15_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (call) async {
      return tempRoot.path;
    });
  });

  tearDownAll(() async {
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test(
    'WifiTransferService serves dashboard, lists/downloads history, handles uploads & fallback ports, and stops cleanly',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final db = _InMemoryHistoryDb();
        final saver = FileSaveService(historyDb: db);

        final seededBytes = Uint8List.fromList(utf8.encode('%PDF-1.4\n%test'));
        final seeded = await saver.saveBytes(
          bytes: seededBytes,
          title: 'Seed_Invoice',
          extension: 'pdf',
          toolName: 'Test Tool',
        );

        final service = _TestWifiTransferService(
          historyDb: db,
          fileSaveService: saver,
        );

        // Hold a busy port to exercise fallback port resolution cleanly.
        final occupier = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        final busyPort = occupier.port;

        try {
          final started = await service.start(
            preferredPort: busyPort,
            bindAddress: InternetAddress.loopbackIPv4,
            overrideHostIp: '127.0.0.1',
          );

          expect(service.isRunning, isTrue);
          expect(started.port, isNot(equals(busyPort)));

          // 1. Web Dashboard HTML
          final homeRes = await http.get(Uri.parse('${started.url}/'));
          expect(homeRes.statusCode, 200);
          expect(homeRes.body, contains('PDF Scanner • Offline Wi-Fi Transfer'));
          expect(homeRes.body, contains('/api/upload'));

          // 2. JSON File Listing
          final listRes = await http.get(Uri.parse('${started.url}/api/files'));
          expect(listRes.statusCode, 200);
          final decodedList = jsonDecode(listRes.body) as Map<String, dynamic>;
          final files = decodedList['files'] as List<dynamic>;
          expect(files.length, 1);
          expect((files.first as Map)['title'], 'Seed_Invoice');

          // 3. Download saved PDF bytes
          final dlRes = await http.get(
            Uri.parse('${started.url}/files/${seeded.id}?download=1'),
          );
          expect(dlRes.statusCode, 200);
          expect(dlRes.headers['content-type'], 'application/pdf');
          expect(dlRes.headers['content-disposition'], contains('attachment'));
          expect(dlRes.bodyBytes, seededBytes);

          // 4. Upload PDF from PC browser -> logs via FileSaveService into SQLite
          final uploadBytes = Uint8List.fromList(
            utf8.encode('%PDF-1.4\n%from_pc'),
          );
          final upRes = await http.post(
            Uri.parse(
              '${started.url}/api/upload?filename=pc_uploaded_scan.pdf',
            ),
            headers: {'x-filename': 'pc_uploaded_scan.pdf'},
            body: uploadBytes,
          );
          expect(upRes.statusCode, 200);

          final allRecords = await db.getAllRecords();
          expect(allRecords.any((r) => r.title == 'pc_uploaded_scan'), isTrue);

          // 5. Stop closes the socket cleanly
          await service.stop();
          expect(service.isRunning, isFalse);
          await expectLater(
            http.get(Uri.parse('${started.url}/api/files')),
            throwsA(isA<SocketException>()),
          );
        } finally {
          await occupier.close();
          await service.dispose();
          await db.close();
        }
      }, _AllowRealHttpOverrides());
    },
  );

  testWidgets(
    'WifiTransferScreen renders toggle, QR code & resolves in AppRouter',
    (tester) async {
      expect(ToolCatalog.byRoute(AppRoutes.wifiTransfer), isNotNull);

      final db = _InMemoryHistoryDb();
      final saver = FileSaveService(historyDb: db);
      final service = _TestWifiTransferService(
        historyDb: db,
        fileSaveService: saver,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            wifiTransferServiceProvider.overrideWithValue(service),
          ],
          child: const MaterialApp(
            onGenerateRoute: AppRouter.onGenerateRoute,
            home: WifiTransferScreen(autoStart: false),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Wi-Fi File Transfer'), findsOneWidget);
      expect(find.text('Local Server Stopped'), findsOneWidget);

      // Start embedded server via toggle switch inside runAsync so real HttpServer binds
      await tester.runAsync(() async {
        await tester.tap(find.byType(Switch));
        await Future<void>.delayed(const Duration(milliseconds: 150));
      });
      await tester.pumpAndSettle();

      expect(service.isRunning, isTrue);
      expect(find.textContaining('Local Server Active'), findsOneWidget);
      expect(find.byType(QrImageView), findsOneWidget);

      // Navigating away (disposing widget) must stop server automatically
      await tester.runAsync(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(service.isRunning, isFalse);

      await tester.runAsync(() async {
        await service.dispose();
        await db.close();
      });
    },
  );
}
