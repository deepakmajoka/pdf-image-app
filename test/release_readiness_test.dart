import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offlineerp/core/router/app_router.dart';
import 'package:offlineerp/core/router/app_routes.dart';
import 'package:offlineerp/features/settings/presentation/about_privacy_screen.dart';
import 'package:offlineerp/features/settings/presentation/app_lock_settings_screen.dart';
import 'package:offlineerp/features/settings/providers/app_lock_provider.dart';

class _StubAppLockNotifier extends AppLockNotifier {
  @override
  AppLockState build() => const AppLockState(
    enabled: false,
    isLocked: false,
    isDeviceSupported: true,
    canCheckBiometrics: true,
    availableBiometrics: [],
  );
}

void main() {
  test('release branding assets and ProGuard rules exist cleanly', () {
    expect(File('assets/branding/app_icon.png').existsSync(), isTrue);
    expect(File('assets/branding/app_icon_foreground.png').existsSync(), isTrue);
    expect(File('assets/branding/splash_logo.png').existsSync(), isTrue);
    expect(File('assets/branding/README.md').existsSync(), isTrue);

    final proguard = File('android/app/proguard-rules.pro').readAsStringSync();
    expect(proguard, contains('com.google.mlkit.**'));
    expect(proguard, contains('com.google_mlkit_text_recognition.**'));
    expect(proguard, contains('ai.onnxruntime.**'));
    expect(proguard, contains('com.masicai.flutteronnxruntime.**'));
  });

  testWidgets('AboutPrivacyScreen explains 100% offline vs opt-in online tools', (
    tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: AboutPrivacyScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('DocForge Offline'), findsOneWidget);
    expect(find.text('Offline Guarantee & Privacy'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.textContaining('100% Offline On-Device Tools'),
      300,
      scrollable: find.byType(Scrollable),
    );
    expect(find.textContaining('100% Offline On-Device Tools'), findsOneWidget);
    expect(find.text('100% OFFLINE'), findsWidgets);

    await tester.scrollUntilVisible(
      find.textContaining('Optional Internet-Guarded Tools'),
      300,
      scrollable: find.byType(Scrollable),
    );
    expect(find.textContaining('Optional Internet-Guarded Tools'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Office ↔ PDF Converter'),
      300,
      scrollable: find.byType(Scrollable),
    );
    expect(find.text('OPT-IN ONLINE'), findsWidgets);
    expect(find.text('Webpage URL to Clean PDF'), findsOneWidget);
    expect(find.text('OCR Text Translator'), findsOneWidget);
    expect(find.text('Office ↔ PDF Converter'), findsOneWidget);
  });

  testWidgets(
    'AppLockSettingsScreen navigates to AboutPrivacyScreen cleanly',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appLockProvider.overrideWith(_StubAppLockNotifier.new),
          ],
          child: const MaterialApp(
            onGenerateRoute: AppRouter.onGenerateRoute,
            home: AppLockSettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('About, Offline Guarantee & Privacy'),
        300,
        scrollable: find.byType(Scrollable),
      );
      await tester.tap(find.text('About, Offline Guarantee & Privacy'));
      await tester.pumpAndSettle();

      expect(find.byType(AboutPrivacyScreen), findsOneWidget);
      expect(find.text('Offline Guarantee & Privacy'), findsOneWidget);
      expect(AppRoutes.aboutPrivacy, '/settings/about-privacy');
    },
  );
}
