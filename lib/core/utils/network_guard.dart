import 'dart:io';

import 'package:app_settings/app_settings.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Offline/online connectivity checker and reusable Material 3 internet guard.
abstract final class NetworkGuard {
  /// Default connectivity check using `connectivity_plus`.
  static Future<List<ConnectivityResult>> _defaultConnectivityCheck() {
    return Connectivity().checkConnectivity();
  }

  /// Quick DNS / socket reachability probe to verify real internet access.
  static Future<bool> _defaultReachabilityCheck() async {
    if (kIsWeb) return true;
    try {
      final result = await InternetAddress.lookup(
        'one.one.one.one',
      ).timeout(const Duration(seconds: 2));
      if (result.isNotEmpty && result.first.rawAddress.isNotEmpty) {
        return true;
      }
    } on SocketException catch (e) {
      // On Android without android.permission.INTERNET, raw sockets fail with
      // EPERM (1) or EACCES (13); fall back to TCP check or radio connectivity.
      final code = e.osError?.errorCode;
      if (Platform.isAndroid && (code == 1 || code == 13)) {
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }

    try {
      final socket = await Socket.connect(
        '1.1.1.1',
        53,
        timeout: const Duration(seconds: 2),
      );
      socket.destroy();
      return true;
    } on SocketException catch (e) {
      final code = e.osError?.errorCode;
      if (Platform.isAndroid && (code == 1 || code == 13)) {
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Opens device Wi-Fi / Mobile Data settings cleanly on Android & iOS.
  static Future<void> openInternetSettings() async {
    if (kIsWeb) return;
    if (Platform.isAndroid) {
      try {
        await AppSettings.openAppSettingsPanel(
          AppSettingsPanelType.internetConnectivity,
        );
        return;
      } catch (_) {
        await AppSettings.openAppSettings(type: AppSettingsType.wireless);
        return;
      }
    }
    await AppSettings.openAppSettings(type: AppSettingsType.settings);
  }

  /// Returns `true` when device has active network interface AND passes DNS/socket check.
  static Future<bool> hasInternet({
    Future<List<ConnectivityResult>> Function()? connectivityChecker,
    Future<bool> Function()? reachabilityChecker,
  }) async {
    try {
      final results = await (connectivityChecker ?? _defaultConnectivityCheck)();
      final hasInterface = results.any((r) => r != ConnectivityResult.none);
      if (!hasInterface) {
        return false;
      }
      return await (reachabilityChecker ?? _defaultReachabilityCheck)();
    } catch (_) {
      return false;
    }
  }
}

/// Checks active internet access and shows a Material 3 prompt when offline.
///
/// Returns `true` when internet becomes available (initially or via Retry),
/// or `false` if the user cancels.
Future<bool> requireInternet(
  BuildContext context, {
  required String featureName,
  Future<bool> Function()? checkInternet,
  Future<void> Function()? openInternetSettings,
}) async {
  Future<bool> evaluate() => checkInternet != null
      ? checkInternet()
      : NetworkGuard.hasInternet();

  if (await evaluate()) {
    return true;
  }

  while (true) {
    if (!context.mounted) {
      return false;
    }
    final retryRequested = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) {
        final scheme = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          icon: Icon(
            Icons.wifi_off_rounded,
            size: 36,
            color: scheme.error,
          ),
          title: const Text('Internet Required'),
          content: Text(
            'Internet Required: Please turn on Mobile Data or Wi-Fi to use $featureName',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                if (openInternetSettings != null) {
                  await openInternetSettings();
                } else {
                  await NetworkGuard.openInternetSettings();
                }
              },
              icon: const Icon(Icons.settings_rounded, size: 18),
              label: const Text('Open Internet Settings'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Retry'),
            ),
          ],
        );
      },
    );

    if (retryRequested != true) {
      return false;
    }

    if (await evaluate()) {
      return true;
    }
  }
}
