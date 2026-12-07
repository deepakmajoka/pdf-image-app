import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offlineerp/core/database/history_db.dart';
import 'package:offlineerp/core/router/app_router.dart';
import 'package:offlineerp/core/router/app_routes.dart';
import 'package:offlineerp/core/widgets/ad_banner_footer.dart';
import 'package:offlineerp/features/home/presentation/main_shell_screen.dart';
import 'package:offlineerp/features/home/providers/history_provider.dart';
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

class _EmptyHistoryNotifier extends HistoryListNotifier {
  @override
  Future<List<HistoryRecord>> build() async => const <HistoryRecord>[];
}

void main() {
  test('release branding assets and ProGuard rules exist cleanly', () {
    expect(File('assets/branding/app_icon.png').existsSync(), isTrue);
    expect(File('assets/branding/app_icon_foreground.png').existsSync(), isTrue);
    expect(File('assets/branding/splash_logo.png').existsSync(), isTrue);
    expect(File('assets/branding/README.md').existsSync(), isTrue);

    final proguard = File('android/app/proguard-rules.pro').readAsStringSync();
    expect(proguard, contains('com.google.mlkit.**'));
    expect(proguard, contains('com.google.mlkit.vision.text.devanagari.**'));
    expect(proguard, contains('com.google_mlkit_text_recognition.**'));
    expect(proguard, contains('com.syncfusion.**'));
    expect(proguard, contains('ai.onnxruntime.**'));
    expect(proguard, contains('com.masicai.flutteronnxruntime.**'));

    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    expect(gradle, contains('namespace = "com.secucorelabs.docforge"'));
    expect(gradle, contains('applicationId = "com.secucorelabs.docforge"'));
    expect(gradle, contains('rootProject.file("key.properties")'));
    expect(gradle, contains('create("release")'));

    final mainKt = File(
      'android/app/src/main/kotlin/com/secucorelabs/docforge/MainActivity.kt',
    );
    expect(mainKt.existsSync(), isTrue);
    expect(
      mainKt.readAsStringSync(),
      contains('package com.secucorelabs.docforge'),
    );
    expect(
      Directory('android/app/src/main/kotlin/com/offlineerp').existsSync(),
      isFalse,
    );

    final gitignore = File('.gitignore').readAsStringSync();
    expect(gitignore, contains('android/key.properties'));
    expect(gitignore, contains('*.jks'));

    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    expect(manifest, contains('android:label="PDF Scanner"'));

    final infoPlist = File('ios/Runner/Info.plist').readAsStringSync();
    expect(infoPlist, contains('<string>PDF Scanner</string>'));
    expect(
      infoPlist,
      contains('<string>PDF Scanner, Word &amp; Editor</string>'),
    );
    expect(infoPlist, contains('<key>GADApplicationIdentifier</key>'));
    expect(
      infoPlist,
      contains('<string>ca-app-pub-3940256099942544~1458002511</string>'),
    );

    expect(manifest, contains('com.google.android.gms.ads.APPLICATION_ID'));
    expect(manifest, contains('ca-app-pub-3940256099942544~3347511713'));
    expect(proguard, contains('com.google.android.gms.ads.**'));
    expect(proguard, contains('io.flutter.plugins.googlemobileads.**'));
  });

  test('AdBannerFooter resolves official test ad unit IDs by platform', () {
    expect(
      AdBannerFooter.resolveTestAdUnitId(
        isAndroid: true,
        isIos: false,
        isWeb: false,
      ),
      'ca-app-pub-3940256099942544/6300978111',
    );
    expect(
      AdBannerFooter.resolveTestAdUnitId(
        isAndroid: false,
        isIos: true,
        isWeb: false,
      ),
      'ca-app-pub-3940256099942544/2934735716',
    );
    expect(
      AdBannerFooter.resolveTestAdUnitId(
        isAndroid: false,
        isIos: false,
        isWeb: false,
      ),
      isNull,
    );
    expect(
      AdBannerFooter.resolveTestAdUnitId(
        isAndroid: true,
        isIos: false,
        isWeb: true,
      ),
      isNull,
    );
  });

  testWidgets('AdBannerFooter and MainShellScreen collapse cleanly offline', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          historyListProvider.overrideWith(_EmptyHistoryNotifier.new),
          totalStorageBytesProvider.overrideWith((ref) async => 0),
        ],
        child: const MaterialApp(home: MainShellScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(AdBannerFooter), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Tools'));
    await tester.pumpAndSettle();
    expect(find.text('All Offline Tools'), findsOneWidget);
    expect(find.byType(AdBannerFooter), findsOneWidget);
    expect(tester.takeException(), isNull);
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

    expect(find.text('PDF Scanner, Word & Editor'), findsOneWidget);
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

  testWidgets(
    'AdBannerFooter constrains height strictly to banner size in Scaffold',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LayoutBuilder(
              builder: (context, constraints) => SizedBox(
                key: const ValueKey<String>('scaffold_body'),
                width: constraints.maxWidth,
                height: constraints.maxHeight,
                child: const Center(child: Text('Pick PDF')),
              ),
            ),
            bottomNavigationBar: const AdBannerFooter(
              debugLoadedSize: Size(320, 50),
              debugAdChild: SizedBox.expand(child: Text('Test Banner')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final adSize = tester.getSize(find.byType(AdBannerFooter));
      final bodySize = tester.getSize(
        find.byKey(const ValueKey<String>('scaffold_body')),
      );
      expect(adSize.height, 50.0);
      expect(bodySize.height, 550.0);
      expect(find.text('Pick PDF'), findsOneWidget);
      expect(find.text('Test Banner'), findsOneWidget);
    },
  );
}
