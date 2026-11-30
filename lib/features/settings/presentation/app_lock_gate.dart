import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../providers/app_lock_provider.dart';

/// Gates the entire application behind Biometric / Device PIN authentication when locked.
class AppLockGate extends ConsumerStatefulWidget {
  const AppLockGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends ConsumerState<AppLockGate> {
  bool _autoPromptTriggered = false;

  @override
  Widget build(BuildContext context) {
    final lockState = ref.watch(appLockProvider);

    if (!lockState.isLocked) {
      _autoPromptTriggered = false;
      return widget.child;
    }

    if (!_autoPromptTriggered && !lockState.isAuthenticating) {
      _autoPromptTriggered = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ref.read(appLockProvider.notifier).unlock();
        }
      });
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Stack(
      children: [
        IgnorePointer(child: widget.child),
        Positioned.fill(
          child: Material(
            color: colorScheme.surface,
            child: SafeArea(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 380),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 82,
                          height: 82,
                          decoration: BoxDecoration(
                            color: AppColors.indigoPrimary.withValues(
                              alpha: 0.14,
                            ),
                            borderRadius: BorderRadius.circular(24),
                          ),
                          child: const Icon(
                            Icons.fingerprint_rounded,
                            size: 46,
                            color: AppColors.indigoPrimary,
                          ),
                        ),
                        const SizedBox(height: 22),
                        Text(
                          'DocForge Offline Locked',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Verify with Biometrics or your device PIN to access your local documents.',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurface.withValues(
                              alpha: 0.72,
                            ),
                          ),
                        ),
                        if (lockState.errorMessage != null) ...[
                          const SizedBox(height: 14),
                          Text(
                            lockState.errorMessage!,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.error,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                        const SizedBox(height: 24),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: lockState.isAuthenticating
                                ? null
                                : () =>
                                      ref.read(appLockProvider.notifier).unlock(),
                            icon: lockState.isAuthenticating
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.lock_open_rounded),
                            label: Text(
                              lockState.isAuthenticating
                                  ? 'Verifying...'
                                  : 'Unlock Now',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
