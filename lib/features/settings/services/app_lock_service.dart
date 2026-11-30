import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';

import '../../../core/database/history_db.dart';

/// Device security capability snapshot returned by [AppLockService].
class DeviceLockCapabilities {
  const DeviceLockCapabilities({
    required this.isDeviceSupported,
    required this.canCheckBiometrics,
    required this.availableBiometrics,
  });

  final bool isDeviceSupported;
  final bool canCheckBiometrics;
  final List<BiometricType> availableBiometrics;
}

/// Manages 100% offline Biometric / Device PIN lock using `local_auth` & SQLite.
class AppLockService {
  AppLockService({
    required HistoryDb historyDb,
    LocalAuthentication? localAuth,
  }) : _historyDb = historyDb,
       _localAuth = localAuth ?? LocalAuthentication();

  static const String _appLockKey = 'app_lock_enabled';
  final HistoryDb _historyDb;
  final LocalAuthentication _localAuth;

  /// Reads whether app lock on launch is enabled in local SQLite settings.
  Future<bool> isLockEnabled() async {
    try {
      final raw = await _historyDb.getSetting(_appLockKey);
      return raw == 'true';
    } catch (_) {
      return false;
    }
  }

  /// Persists the app lock toggle in local SQLite settings.
  Future<void> setLockEnabled(bool enabled) async {
    await _historyDb.setSetting(_appLockKey, enabled ? 'true' : 'false');
  }

  /// Inspects whether device biometrics or device PIN/passcode are configured.
  Future<DeviceLockCapabilities> getCapabilities() async {
    try {
      final isSupported = await _localAuth.isDeviceSupported();
      final canBiometric = await _localAuth.canCheckBiometrics;
      final biometrics = isSupported
          ? await _localAuth.getAvailableBiometrics()
          : const <BiometricType>[];
      return DeviceLockCapabilities(
        isDeviceSupported: isSupported,
        canCheckBiometrics: canBiometric,
        availableBiometrics: biometrics,
      );
    } on MissingPluginException {
      return const DeviceLockCapabilities(
        isDeviceSupported: false,
        canCheckBiometrics: false,
        availableBiometrics: <BiometricType>[],
      );
    } on PlatformException {
      return const DeviceLockCapabilities(
        isDeviceSupported: false,
        canCheckBiometrics: false,
        availableBiometrics: <BiometricType>[],
      );
    } catch (_) {
      return const DeviceLockCapabilities(
        isDeviceSupported: false,
        canCheckBiometrics: false,
        availableBiometrics: <BiometricType>[],
      );
    }
  }

  /// Prompts OS authentication (Biometrics or Device PIN/Passcode fallback).
  Future<({bool success, String? error})> authenticate({
    String reason = 'Authenticate to unlock DocForge Offline',
  }) async {
    try {
      final authenticated = await _localAuth.authenticate(
        localizedReason: reason,
        biometricOnly: false,
        sensitiveTransaction: true,
        persistAcrossBackgrounding: true,
      );
      return (
        success: authenticated,
        error: authenticated ? null : 'Authentication was cancelled.',
      );
    } on LocalAuthException catch (e) {
      return (
        success: false,
        error: e.description ?? 'Authentication failed (${e.code.name}).',
      );
    } on PlatformException catch (e) {
      return (
        success: false,
        error: e.message ?? 'Device authentication unavailable.',
      );
    } on MissingPluginException {
      return (
        success: false,
        error: 'Biometric / device PIN is not supported on this platform.',
      );
    }
  }
}

final appLockServiceProvider = Provider<AppLockService>((ref) {
  final db = ref.watch(historyDbProvider);
  return AppLockService(historyDb: db);
});
