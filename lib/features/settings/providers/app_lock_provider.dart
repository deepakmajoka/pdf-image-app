import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';

import '../services/app_lock_service.dart';

/// Immutable state for DocForge Offline's local Biometric / PIN app lock.
class AppLockState {
  const AppLockState({
    required this.enabled,
    required this.isLocked,
    required this.isDeviceSupported,
    required this.canCheckBiometrics,
    required this.availableBiometrics,
    this.isAuthenticating = false,
    this.errorMessage,
  });

  final bool enabled;
  final bool isLocked;
  final bool isDeviceSupported;
  final bool canCheckBiometrics;
  final List<BiometricType> availableBiometrics;
  final bool isAuthenticating;
  final String? errorMessage;

  AppLockState copyWith({
    bool? enabled,
    bool? isLocked,
    bool? isDeviceSupported,
    bool? canCheckBiometrics,
    List<BiometricType>? availableBiometrics,
    bool? isAuthenticating,
    String? errorMessage,
    bool clearError = false,
  }) {
    return AppLockState(
      enabled: enabled ?? this.enabled,
      isLocked: isLocked ?? this.isLocked,
      isDeviceSupported: isDeviceSupported ?? this.isDeviceSupported,
      canCheckBiometrics: canCheckBiometrics ?? this.canCheckBiometrics,
      availableBiometrics: availableBiometrics ?? this.availableBiometrics,
      isAuthenticating: isAuthenticating ?? this.isAuthenticating,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// Manages launch lock state and user preference persistence via [AppLockService].
class AppLockNotifier extends Notifier<AppLockState> {
  @override
  AppLockState build() {
    Future<void>.microtask(_initialize);
    return const AppLockState(
      enabled: false,
      isLocked: false,
      isDeviceSupported: false,
      canCheckBiometrics: false,
      availableBiometrics: <BiometricType>[],
    );
  }

  Future<void> _initialize() async {
    final service = ref.read(appLockServiceProvider);
    final enabled = await service.isLockEnabled();
    final caps = await service.getCapabilities();

    state = state.copyWith(
      enabled: enabled,
      isLocked: enabled && caps.isDeviceSupported,
      isDeviceSupported: caps.isDeviceSupported,
      canCheckBiometrics: caps.canCheckBiometrics,
      availableBiometrics: caps.availableBiometrics,
      clearError: true,
    );
  }

  /// Refreshes device biometric/PIN capabilities from OS.
  Future<void> refreshCapabilities() async {
    final service = ref.read(appLockServiceProvider);
    final caps = await service.getCapabilities();
    state = state.copyWith(
      isDeviceSupported: caps.isDeviceSupported,
      canCheckBiometrics: caps.canCheckBiometrics,
      availableBiometrics: caps.availableBiometrics,
    );
  }

  /// Enables or disables launch app lock after confirming device authentication.
  Future<bool> setEnabled(bool enable) async {
    final service = ref.read(appLockServiceProvider);
    if (!state.isDeviceSupported) {
      await refreshCapabilities();
      if (!state.isDeviceSupported) {
        state = state.copyWith(
          errorMessage:
              'Please configure a screen PIN, fingerprint, or Face ID in device settings first.',
        );
        return false;
      }
    }

    state = state.copyWith(isAuthenticating: true, clearError: true);
    final auth = await service.authenticate(
      reason: enable
          ? 'Verify your identity to enable App Lock'
          : 'Verify your identity to disable App Lock',
    );

    if (!auth.success) {
      state = state.copyWith(
        isAuthenticating: false,
        errorMessage: auth.error,
      );
      return false;
    }

    await service.setLockEnabled(enable);
    state = state.copyWith(
      enabled: enable,
      isLocked: false,
      isAuthenticating: false,
      clearError: true,
    );
    return true;
  }

  /// Attempts to unlock the app using Biometrics or Device PIN.
  Future<bool> unlock() async {
    if (state.isAuthenticating) return false;
    final service = ref.read(appLockServiceProvider);
    state = state.copyWith(isAuthenticating: true, clearError: true);

    final auth = await service.authenticate(
      reason: 'Unlock DocForge Offline',
    );
    state = state.copyWith(
      isLocked: !auth.success,
      isAuthenticating: false,
      errorMessage: auth.success ? null : auth.error,
      clearError: auth.success,
    );
    return auth.success;
  }

  /// Locks the app immediately if App Lock is enabled.
  void lockNow() {
    if (state.enabled) {
      state = state.copyWith(isLocked: true, clearError: true);
    }
  }
}

final appLockProvider = NotifierProvider<AppLockNotifier, AppLockState>(
  AppLockNotifier.new,
);
