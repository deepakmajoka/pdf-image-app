import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offlineerp/core/database/history_db.dart';
import 'package:offlineerp/core/utils/formatters.dart';
import 'package:offlineerp/features/home/providers/history_provider.dart';
import 'package:offlineerp/features/tools/domain/tool_definition.dart';
import 'package:offlineerp/main.dart';

class _FakeHistoryNotifier extends HistoryListNotifier {
  @override
  Future<List<HistoryRecord>> build() async => const <HistoryRecord>[];
}

void main() {
  testWidgets('DocForgeApp renders Dashboard and navigates to Tools tab', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          historyListProvider.overrideWith(_FakeHistoryNotifier.new),
          totalStorageBytesProvider.overrideWith((ref) async => 0),
        ],
        child: const DocForgeApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('DocForge Offline'), findsOneWidget);
    expect(find.text('Quick Actions'), findsOneWidget);
    expect(find.text('Recent Files'), findsOneWidget);
    await tester.drag(find.byType(RefreshIndicator), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(find.text('No offline files generated yet'), findsOneWidget);

    await tester.tap(find.text('Tools'));
    await tester.pumpAndSettle();

    expect(find.text('All Offline Tools'), findsOneWidget);
    expect(find.text('Document Scanner'), findsOneWidget);
  });

  test('AppFormatters formats bytes and sanitizes filenames', () {
    expect(AppFormatters.formatBytes(512), '512 B');
    expect(AppFormatters.formatBytes(2048), '2.0 KB');
    expect(AppFormatters.formatBytes(1048576), '1.00 MB');
    expect(
      AppFormatters.sanitizeFileName('My / Scan: 2026*'),
      'My___Scan__2026_',
    );
  });

  test('ToolCatalog contains unique routes for all tools', () {
    final routes = ToolCatalog.all.map((t) => t.route).toSet();
    expect(routes.length, ToolCatalog.all.length);
    expect(ToolCatalog.all.length, greaterThanOrEqualTo(14));
  });
}
