import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';
import 'package:offlineerp/core/router/app_router.dart';
import 'package:offlineerp/core/router/app_routes.dart';
import 'package:offlineerp/features/ocr/presentation/offline_ocr_screen.dart';
import 'package:offlineerp/features/settings/presentation/app_lock_gate.dart';
import 'package:offlineerp/features/settings/presentation/app_lock_settings_screen.dart';
import 'package:offlineerp/features/settings/providers/app_lock_provider.dart';
import 'package:offlineerp/features/tools/domain/tool_definition.dart';

class _LockedAppLockNotifier extends AppLockNotifier {
  @override
  AppLockState build() => const AppLockState(
    enabled: true,
    isLocked: true,
    isDeviceSupported: true,
    canCheckBiometrics: true,
    availableBiometrics: <BiometricType>[BiometricType.fingerprint],
  );

  @override
  Future<bool> unlock() async => false;
}

void main() {
  testWidgets('OfflineOcrScreen renders acquisition options and editor', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: OfflineOcrScreen())),
    );
    await tester.pumpAndSettle();

    expect(find.text('Offline OCR (Image → Text)'), findsOneWidget);
    expect(find.text('On-Device Text Recognition'), findsOneWidget);
    expect(find.text('Scan'), findsOneWidget);
    expect(find.text('Gallery'), findsOneWidget);
    expect(find.text('Extracted Text (Editable)'), findsOneWidget);
  });

  testWidgets('AppLockSettingsScreen renders toggle and theme options', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: AppLockSettingsScreen())),
    );
    await tester.pumpAndSettle();

    expect(find.text('Security & App Lock'), findsOneWidget);
    expect(find.text('Lock App on Launch'), findsOneWidget);
    expect(find.text('Test Biometrics / Device PIN'), findsOneWidget);
  });

  testWidgets('AppLockGate blocks access when app is locked', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appLockProvider.overrideWith(_LockedAppLockNotifier.new),
        ],
        child: const MaterialApp(
          home: AppLockGate(
            child: Scaffold(body: Text('Protected Workspace')),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('DocForge Offline Locked'), findsOneWidget);
    expect(find.text('Unlock Now'), findsOneWidget);
  });

  test('Route audit: all ToolCatalog routes resolve cleanly in AppRouter', () {
    for (final tool in ToolCatalog.all) {
      final route = AppRouter.onGenerateRoute(RouteSettings(name: tool.route));
      expect(route, isA<MaterialPageRoute<void>>());
    }
    expect(
      AppRouter.onGenerateRoute(const RouteSettings(name: AppRoutes.home)),
      isA<MaterialPageRoute<void>>(),
    );
    expect(
      AppRouter.onGenerateRoute(const RouteSettings(name: AppRoutes.tools)),
      isA<MaterialPageRoute<void>>(),
    );
  });
}
