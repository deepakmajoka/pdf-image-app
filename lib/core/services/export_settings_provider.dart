import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/history_db.dart';

/// Persisted global preferences for public Phone Gallery / Downloads export.
class ExportSettings {
  const ExportSettings({
    this.autoSaveImagesToGallery = false,
    this.autoOfferDownloadsExport = false,
  });

  /// Automatically mirror generated JPG/PNG outputs to Phone Photos Gallery (`gal`).
  final bool autoSaveImagesToGallery;

  /// Show quick Save-to-Downloads / Share prompt alongside internal history logs.
  final bool autoOfferDownloadsExport;

  ExportSettings copyWith({
    bool? autoSaveImagesToGallery,
    bool? autoOfferDownloadsExport,
  }) {
    return ExportSettings(
      autoSaveImagesToGallery:
          autoSaveImagesToGallery ?? this.autoSaveImagesToGallery,
      autoOfferDownloadsExport:
          autoOfferDownloadsExport ?? this.autoOfferDownloadsExport,
    );
  }
}

class ExportSettingsNotifier extends Notifier<ExportSettings> {
  static const String _galleryKey = 'export_auto_gallery';
  static const String _downloadsKey = 'export_auto_downloads';

  @override
  ExportSettings build() {
    _load();
    return const ExportSettings();
  }

  Future<void> _load() async {
    try {
      final db = ref.read(historyDbProvider);
      final g = await db.getSetting(_galleryKey);
      final d = await db.getSetting(_downloadsKey);
      state = ExportSettings(
        autoSaveImagesToGallery: g == 'true',
        autoOfferDownloadsExport: d == 'true',
      );
    } catch (_) {
      // Safe fallback in headless tests without SQLite initialized.
    }
  }

  Future<void> setAutoSaveImagesToGallery(bool enabled) async {
    state = state.copyWith(autoSaveImagesToGallery: enabled);
    try {
      await ref
          .read(historyDbProvider)
          .setSetting(_galleryKey, enabled ? 'true' : 'false');
    } catch (_) {}
  }

  Future<void> setAutoOfferDownloadsExport(bool enabled) async {
    state = state.copyWith(autoOfferDownloadsExport: enabled);
    try {
      await ref
          .read(historyDbProvider)
          .setSetting(_downloadsKey, enabled ? 'true' : 'false');
    } catch (_) {}
  }
}

final exportSettingsProvider =
    NotifierProvider<ExportSettingsNotifier, ExportSettings>(
      ExportSettingsNotifier.new,
    );
