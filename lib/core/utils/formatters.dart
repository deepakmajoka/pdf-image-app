/// Formatting and filename utility helpers used across DocForge Offline.
abstract final class AppFormatters {
  /// Formats a byte count into a human-readable string (B, KB, MB, GB).
  static String formatBytes(int bytes) {
    if (bytes < 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    final kb = bytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
    final mb = kb / 1024;
    if (mb < 1024) return '${mb.toStringAsFixed(2)} MB';
    final gb = mb / 1024;
    return '${gb.toStringAsFixed(2)} GB';
  }

  /// Formats an ISO-8601 date string or [DateTime] concisely for list items.
  static String formatTimestamp(DateTime dateTime) {
    final now = DateTime.now();
    final diff = now.difference(dateTime);

    if (diff.inSeconds < 60 && !diff.isNegative) {
      return 'Just now';
    }
    if (diff.inMinutes < 60 && !diff.isNegative) {
      return '${diff.inMinutes}m ago';
    }
    if (diff.inHours < 24 && !diff.isNegative && now.day == dateTime.day) {
      return '${diff.inHours}h ago';
    }

    final months = <String>[
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final month = months[dateTime.month - 1];
    final hour = dateTime.hour.toString().padLeft(2, '0');
    final minute = dateTime.minute.toString().padLeft(2, '0');
    return '$month ${dateTime.day}, ${dateTime.year} • $hour:$minute';
  }

  /// Strips unsafe path characters from user-provided file titles.
  static String sanitizeFileName(String raw) {
    final cleaned = raw
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
        .replaceAll(RegExp(r'\s+'), '_');
    if (cleaned.isEmpty) {
      return 'docforge_${DateTime.now().millisecondsSinceEpoch}';
    }
    return cleaned;
  }
}
