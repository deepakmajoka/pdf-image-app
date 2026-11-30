import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:permission_handler/permission_handler.dart';

/// Handles Android 13/14/15 & iOS runtime permissions with "Open App Settings" fallback.
abstract final class PermissionService {
  /// Ensures Camera permission is granted; prompts settings dialog on permanent denial.
  static Future<bool> ensureCameraPermission(BuildContext context) async {
    return _ensurePermission(
      context,
      permission: Permission.camera,
      title: 'Camera Permission Required',
      rationale:
          'DocForge Offline needs camera access to scan documents, ID cards, and extract text locally on your device.',
    );
  }

  /// Ensures Photo/Gallery read permission is granted on Android 13–15 & iOS.
  static Future<bool> ensurePhotosReadPermission(BuildContext context) async {
    if (kIsWeb) return true;
    if (Platform.isIOS) {
      return _ensurePermission(
        context,
        permission: Permission.photos,
        title: 'Photos Access Required',
        rationale:
            'DocForge Offline needs photo library access so you can select local images for resizing, scanning, and PDF creation.',
      );
    }
    if (Platform.isAndroid) {
      // Android 13+ uses Permission.photos (READ_MEDIA_IMAGES); older Android uses storage.
      final ok = await _ensurePermission(
        context,
        permission: Permission.photos,
        title: 'Photos & Media Permission Required',
        rationale:
            'Allow access to your device photos so DocForge Offline can import images completely offline.',
        allowStorageFallback: true,
      );
      return ok;
    }
    return true;
  }

  /// Ensures permission to save images directly to the system Photos Gallery (`gal`).
  static Future<bool> ensureGalleryWritePermission(BuildContext context) async {
    try {
      final hasAccess = await Gal.hasAccess(toAlbum: true);
      if (hasAccess) return true;
      final granted = await Gal.requestAccess(toAlbum: true);
      if (granted) return true;
      if (!context.mounted) return false;
      await showOpenSettingsDialog(
        context,
        title: 'Gallery Save Permission Required',
        message:
            'Permission to save images to your Photos Gallery was denied. Open App Settings to allow photo library access.',
      );
      return false;
    } on MissingPluginException {
      return true;
    } on UnimplementedError {
      return true;
    } catch (_) {
      return true;
    }
  }

  static Future<bool> _ensurePermission(
    BuildContext context, {
    required Permission permission,
    required String title,
    required String rationale,
    bool allowStorageFallback = false,
  }) async {
    try {
      var status = await permission.status;
      if (status.isGranted || status.isLimited) {
        return true;
      }

      if (status.isPermanentlyDenied || status.isRestricted) {
        if (!context.mounted) return false;
        await showOpenSettingsDialog(context, title: title, message: rationale);
        return false;
      }

      status = await permission.request();
      if (status.isGranted || status.isLimited) {
        return true;
      }

      if (allowStorageFallback && Platform.isAndroid) {
        final storageStatus = await Permission.storage.request();
        if (storageStatus.isGranted) return true;
        if (storageStatus.isPermanentlyDenied) {
          if (!context.mounted) return false;
          await showOpenSettingsDialog(
            context,
            title: title,
            message: rationale,
          );
          return false;
        }
      }

      if (status.isPermanentlyDenied || status.isRestricted) {
        if (!context.mounted) return false;
        await showOpenSettingsDialog(context, title: title, message: rationale);
        return false;
      }

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$title. Please allow access to continue.')),
        );
      }
      return false;
    } on MissingPluginException {
      return true;
    } on UnimplementedError {
      return true;
    }
  }

  /// Checks whether [error] represents a camera permission denial and prompts
  /// the user with "Open App Settings" when appropriate.
  static Future<bool> handleCameraError(
    BuildContext context,
    Object error,
  ) async {
    final lower = error.toString().toLowerCase();
    final isDenied =
        lower.contains('permission') ||
        lower.contains('denied') ||
        lower.contains('camera_access') ||
        lower.contains('not authorized') ||
        lower.contains('restricted');
    if (isDenied && context.mounted) {
      await showOpenSettingsDialog(
        context,
        title: 'Camera Permission Required',
        message:
            'Camera access was denied. Open App Settings to allow camera permission and continue.',
      );
      return true;
    }
    return false;
  }

  /// Displays a clear dialog guiding the user to OS App Settings.
  static Future<void> showOpenSettingsDialog(
    BuildContext context, {
    required String title,
    required String message,
  }) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.admin_panel_settings_outlined, size: 36),
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Not Now'),
          ),
          FilledButton.icon(
            onPressed: () async {
              Navigator.of(dialogContext).pop();
              await openAppSettings();
            },
            icon: const Icon(Icons.settings_outlined, size: 18),
            label: const Text('Open App Settings'),
          ),
        ],
      ),
    );
  }
}
