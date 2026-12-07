import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';

import '../../../core/router/app_routes.dart';
import '../../../core/services/export_settings_provider.dart';
import '../../../core/services/permission_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/theme_provider.dart';
import '../providers/app_lock_provider.dart';
import '../services/app_lock_service.dart';

/// Settings screen for Offline Biometric / Device PIN App Lock & Theme.
class AppLockSettingsScreen extends ConsumerWidget {
  const AppLockSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final lockState = ref.watch(appLockProvider);
    final exportSettings = ref.watch(exportSettingsProvider);
    final themeMode = ref.watch(themeModeProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Security & App Lock')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Row(
                  children: [
                    Container(
                      width: 54,
                      height: 54,
                      decoration: BoxDecoration(
                        color:
                            (lockState.enabled
                                    ? AppColors.success
                                    : AppColors.securityAmber)
                                .withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Icon(
                        lockState.enabled
                            ? Icons.verified_user_rounded
                            : Icons.fingerprint_rounded,
                        size: 28,
                        color: lockState.enabled
                            ? AppColors.success
                            : AppColors.securityAmber,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            lockState.enabled
                                ? 'App Lock Enabled'
                                : 'App Lock Disabled',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _capabilitySummary(lockState),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.7,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            Card(
              child: Column(
                children: [
                  SwitchListTile(
                    secondary: const Icon(Icons.lock_outline_rounded),
                    title: const Text('Lock App on Launch'),
                    subtitle: const Text(
                      'Require Fingerprint, Face ID, or device PIN on startup',
                    ),
                    value: lockState.enabled,
                    onChanged: lockState.isAuthenticating
                        ? null
                        : (value) async {
                            final ok = await ref
                                .read(appLockProvider.notifier)
                                .setEnabled(value);
                            if (!context.mounted) return;
                            if (!ok) {
                              final err = ref.read(appLockProvider).errorMessage;
                              if (err != null) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(err)),
                                );
                              }
                            } else {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    value
                                        ? 'App Lock enabled on launch.'
                                        : 'App Lock disabled.',
                                  ),
                                ),
                              );
                            }
                          },
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.security_rounded),
                    title: const Text('Test Biometrics / Device PIN'),
                    subtitle: const Text(
                      'Verify local OS authentication prompt',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () async {
                      final res = await ref
                          .read(appLockServiceProvider)
                          .authenticate(
                            reason:
                                'Testing local authentication for PDF Scanner',
                          );
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            res.success
                                ? 'Authentication succeeded!'
                                : (res.error ?? 'Authentication failed.'),
                          ),
                        ),
                      );
                    },
                  ),
                  if (lockState.enabled) ...[
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.phonelink_lock_rounded),
                      title: const Text('Lock Workspace Now'),
                      subtitle: const Text(
                        'Immediately trigger the lock screen gate',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        ref.read(appLockProvider.notifier).lockNow();
                      },
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),
            Card(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                    child: Text(
                      'Public Gallery & Downloads Export',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  SwitchListTile(
                    secondary: const Icon(Icons.photo_library_outlined),
                    title: const Text('Auto-Save Photos to Phone Gallery'),
                    subtitle: const Text(
                      'Mirror generated JPG/PNG images into the system Gallery automatically alongside History',
                    ),
                    value: exportSettings.autoSaveImagesToGallery,
                    onChanged: (value) async {
                      if (value) {
                        final allowed =
                            await PermissionService.ensureGalleryWritePermission(
                              context,
                            );
                        if (!allowed || !context.mounted) return;
                      }
                      await ref
                          .read(exportSettingsProvider.notifier)
                          .setAutoSaveImagesToGallery(value);
                    },
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    secondary: const Icon(Icons.download_for_offline_outlined),
                    title: const Text('Highlight Public Downloads Export'),
                    subtitle: const Text(
                      'Prioritize public Downloads / Files export alongside local app storage',
                    ),
                    value: exportSettings.autoOfferDownloadsExport,
                    onChanged: (value) => ref
                        .read(exportSettingsProvider.notifier)
                        .setAutoOfferDownloadsExport(value),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Appearance',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<ThemeMode>(
                        segments: const [
                          ButtonSegment(
                            value: ThemeMode.system,
                            label: Text('System'),
                          ),
                          ButtonSegment(
                            value: ThemeMode.light,
                            label: Text('Light'),
                          ),
                          ButtonSegment(
                            value: ThemeMode.dark,
                            label: Text('Dark'),
                          ),
                        ],
                        selected: <ThemeMode>{themeMode},
                        onSelectionChanged: (sel) => ref
                            .read(themeModeProvider.notifier)
                            .setThemeMode(sel.first),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            Card(
              child: ListTile(
                leading: const Icon(Icons.enhanced_encryption_outlined),
                title: const Text('Encrypted Backup & Restore'),
                subtitle: const Text(
                  'Export or restore all documents & SQLite database offline (.dfbak)',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  Navigator.of(context).pushNamed(AppRoutes.backupRestore);
                },
              ),
            ),
            const SizedBox(height: 14),
            Card(
              child: ListTile(
                leading: const Icon(Icons.verified_user_outlined),
                title: const Text('About, Offline Guarantee & Privacy'),
                subtitle: const Text(
                  'See which tools run 100% offline vs. optional internet tools',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  Navigator.of(context).pushNamed(AppRoutes.aboutPrivacy);
                },
              ),
            ),
            const SizedBox(height: 14),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.shield_outlined, color: colorScheme.primary),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        '100% On-Device Privacy: Authentication relies solely on Android BiometricPrompt / Keystore or iOS Face ID / Touch ID / Passcode. No credentials leave your device.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurface.withValues(alpha: 0.72),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _capabilitySummary(AppLockState state) {
    if (!state.isDeviceSupported) {
      return 'No device PIN or biometrics detected on this device.';
    }
    if (state.availableBiometrics.isEmpty) {
      return 'Device PIN / Passcode supported';
    }
    final labels = state.availableBiometrics.map((b) {
      return switch (b) {
        BiometricType.face => 'Face ID',
        BiometricType.fingerprint => 'Fingerprint',
        BiometricType.iris => 'Iris',
        BiometricType.strong => 'Strong Biometric',
        BiometricType.weak => 'Biometric',
      };
    }).toSet();
    return '${labels.join(', ')} + Device PIN supported';
  }
}
