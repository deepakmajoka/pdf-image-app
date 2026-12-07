import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/history_db.dart';
import '../../../core/router/app_routes.dart';
import '../../../core/services/export_settings_provider.dart';
import '../../../core/services/file_save_service.dart';
import '../../../core/services/permission_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/theme_provider.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../reminders/presentation/expiry_reminder_dialog.dart';
import '../../reminders/services/expiry_reminder_service.dart';
import '../../tools/domain/tool_definition.dart';
import '../providers/history_provider.dart';

/// Home Dashboard with Search bar, Quick Actions, and Recent Offline Files.
class HomeDashboardScreen extends ConsumerStatefulWidget {
  const HomeDashboardScreen({super.key, required this.onBrowseAllTools});

  final VoidCallback onBrowseAllTools;

  @override
  ConsumerState<HomeDashboardScreen> createState() =>
      _HomeDashboardScreenState();
}

class _HomeDashboardScreenState extends ConsumerState<HomeDashboardScreen> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final themeMode = ref.watch(themeModeProvider);
    final exportSettings = ref.watch(exportSettingsProvider);
    final searchQuery = ref.watch(historySearchProvider);
    final activeFilter = ref.watch(historyFilterProvider);
    final historyAsync = ref.watch(historyListProvider);
    final remindersAsync = ref.watch(expiryRemindersListProvider);
    final remindersByHistoryId = <int, DocumentReminder>{
      for (final r in remindersAsync.value ?? const <DocumentReminder>[])
        r.historyId: r,
    };
    final totalBytesAsync = ref.watch(totalStorageBytesProvider);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: colorScheme.primary,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.construction_rounded,
                color: Colors.white,
                size: 20,
              ),
            ),
            const SizedBox(width: 10),
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'PDF Scanner',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  'Word, Editor & Offline Tools',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500),
                ),
              ],
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: exportSettings.autoSaveImagesToGallery
                ? 'Auto-Save Images to Phone Gallery: ON'
                : 'Auto-Save Images to Phone Gallery: OFF',
            onPressed: () async {
              final next = !exportSettings.autoSaveImagesToGallery;
              if (next) {
                final allowed =
                    await PermissionService.ensureGalleryWritePermission(
                      context,
                    );
                if (!allowed || !mounted) return;
              }
              await ref
                  .read(exportSettingsProvider.notifier)
                  .setAutoSaveImagesToGallery(next);
              if (!mounted) return;
              _showSnack(
                next
                    ? 'Auto-Save Images to Phone Gallery enabled.'
                    : 'Auto-Save Images to Phone Gallery disabled.',
              );
            },
            icon: Icon(
              exportSettings.autoSaveImagesToGallery
                  ? Icons.collections_rounded
                  : Icons.collections_outlined,
              color: exportSettings.autoSaveImagesToGallery
                  ? colorScheme.primary
                  : null,
            ),
          ),
          IconButton(
            tooltip: _themeTooltip(themeMode),
            onPressed: () =>
                ref.read(themeModeProvider.notifier).cycleThemeMode(),
            icon: Icon(_themeIcon(themeMode)),
          ),
          IconButton(
            tooltip: 'App Lock Settings',
            onPressed: () =>
                Navigator.of(context).pushNamed(AppRoutes.appLockSettings),
            icon: const Icon(Icons.lock_outline_rounded),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () => ref.read(historyListProvider.notifier).refresh(),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              // Search Bar
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: TextField(
                    controller: _searchController,
                    onChanged: (value) =>
                        ref.read(historySearchProvider.notifier).update(value),
                    decoration: InputDecoration(
                      hintText: 'Search recent files by name, type, or tool...',
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: searchQuery.isNotEmpty
                          ? IconButton(
                              tooltip: 'Clear search',
                              onPressed: () {
                                _searchController.clear();
                                ref
                                    .read(historySearchProvider.notifier)
                                    .clear();
                              },
                              icon: const Icon(Icons.close_rounded),
                            )
                          : null,
                    ),
                  ),
                ),
              ),

              // Quick Actions Header
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Quick Actions',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: widget.onBrowseAllTools,
                        icon: const Icon(Icons.grid_view_rounded, size: 17),
                        label: const Text('All Tools'),
                      ),
                    ],
                  ),
                ),
              ),

              // Quick Actions Grid
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                sliver: SliverGrid(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 145,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 1.08,
                  ),
                  delegate: SliverChildBuilderDelegate((context, index) {
                    final tool = ToolCatalog.quickActions[index];
                    return _QuickActionCard(tool: tool);
                  }, childCount: ToolCatalog.quickActions.length),
                ),
              ),

              // Recent Files Header & Filter Chips
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Recent Files',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          totalBytesAsync.when(
                            data: (bytes) => Text(
                              'Local storage: ${AppFormatters.formatBytes(bytes)}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurface.withValues(
                                  alpha: 0.65,
                                ),
                              ),
                            ),
                            loading: () => const SizedBox.shrink(),
                            error: (_, _) => const SizedBox.shrink(),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _FilterChipItem(
                              label: 'All',
                              value: 'all',
                              selectedValue: activeFilter,
                              onSelect: (val) => ref
                                  .read(historyFilterProvider.notifier)
                                  .select(val),
                            ),
                            const SizedBox(width: 8),
                            _FilterChipItem(
                              label: 'PDF',
                              value: 'pdf',
                              selectedValue: activeFilter,
                              onSelect: (val) => ref
                                  .read(historyFilterProvider.notifier)
                                  .select(val),
                            ),
                            const SizedBox(width: 8),
                            _FilterChipItem(
                              label: 'Images',
                              value: 'image',
                              selectedValue: activeFilter,
                              onSelect: (val) => ref
                                  .read(historyFilterProvider.notifier)
                                  .select(val),
                            ),
                            const SizedBox(width: 8),
                            _FilterChipItem(
                              label: 'Text',
                              value: 'txt',
                              selectedValue: activeFilter,
                              onSelect: (val) => ref
                                  .read(historyFilterProvider.notifier)
                                  .select(val),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                  ),
                ),
              ),

              // Recent Files List
              historyAsync.when(
                loading: () => const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 48),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                ),
                error: (error, _) => SliverToBoxAdapter(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'Unable to load local history: $error',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ),
                data: (records) {
                  if (records.isEmpty) {
                    final hasFilter =
                        searchQuery.isNotEmpty || activeFilter != 'all';
                    return SliverToBoxAdapter(
                      child: EmptyStateView(
                        icon: hasFilter
                            ? Icons.search_off_rounded
                            : Icons.folder_copy_outlined,
                        badgeIcon: hasFilter
                            ? Icons.filter_alt_off_rounded
                            : Icons.offline_bolt_rounded,
                        title: hasFilter
                            ? 'No matching files'
                            : 'No offline files generated yet',
                        subtitle: hasFilter
                            ? 'Try clearing your search query or switching the file type filter.'
                            : 'Files you scan, crop, convert, or sign are stored privately on your device and appear here.',
                        actionLabel: hasFilter
                            ? 'Clear Search & Filters'
                            : 'Explore Tools',
                        actionIcon: hasFilter
                            ? Icons.filter_alt_off_rounded
                            : Icons.apps_rounded,
                        onAction: hasFilter
                            ? () {
                                _searchController.clear();
                                ref
                                    .read(historySearchProvider.notifier)
                                    .clear();
                                ref
                                    .read(historyFilterProvider.notifier)
                                    .select('all');
                              }
                            : widget.onBrowseAllTools,
                      ),
                    );
                  }
                  return SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                    sliver: SliverList.separated(
                      itemCount: records.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final record = records[index];
                        final reminder = record.id != null
                            ? remindersByHistoryId[record.id!]
                            : null;
                        return _RecentFileTile(
                          record: record,
                          reminder: reminder,
                          onOpen: () => _handleOpen(record),
                          onShare: () => _handleShare(record),
                          onSaveToDevice: () => _handleSaveToDevice(record),
                          onSetReminder: () => _handleSetReminder(
                            record,
                            existing: reminder,
                          ),
                          onRename: () => _handleRename(record),
                          onDelete: () => _handleDelete(record),
                        );
                      },
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _handleOpen(HistoryRecord record) async {
    final service = ref.read(fileSaveServiceProvider);
    final result = await service.openFile(record);
    if (!mounted || result.success) return;
    if (result.isMissingFile) {
      await _promptRemoveMissingRecord(record);
      return;
    }
    _showSnack(result.message ?? 'Could not open file.');
  }

  Future<void> _handleShare(HistoryRecord record) async {
    final service = ref.read(fileSaveServiceProvider);
    final result = await service.shareFile(record);
    if (!mounted || result.success) return;
    if (result.isMissingFile) {
      await _promptRemoveMissingRecord(record);
      return;
    }
    _showSnack(result.message ?? 'Could not share file.');
  }

  Future<void> _handleSaveToDevice(HistoryRecord record) async {
    final file = File(record.filePath);
    if (!await file.exists()) {
      if (!mounted) return;
      await _promptRemoveMissingRecord(record);
      return;
    }
    final bytes = await file.readAsBytes();
    final service = ref.read(fileSaveServiceProvider);
    final ext = record.fileType.toLowerCase();
    final isImage = ext == 'jpg' || ext == 'jpeg' || ext == 'png' || ext == 'webp';

    if (isImage) {
      if (!mounted) return;
      final allowed = await PermissionService.ensureGalleryWritePermission(
        context,
      );
      if (!allowed || !mounted) return;
      final res = await service.saveImageToGallery(
        bytes: bytes,
        name: record.title,
      );
      if (!mounted) return;
      _showSnack(res.message ?? 'Saved to Photos Gallery.');
      return;
    }

    final res = await service.saveToDownloadsOrFiles(
      bytes: bytes,
      fileName: '${AppFormatters.sanitizeFileName(record.title)}.$ext',
    );
    if (!mounted) return;
    if (res.message != null) {
      _showSnack(res.message!);
    }
  }

  Future<void> _handleRename(HistoryRecord record) async {
    final controller = TextEditingController(text: record.title);
    final newTitle = await showDialog<String>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Rename File'),
          content: TextField(
            controller: controller,
            autofocus: true,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(
              labelText: 'File title',
              hintText: 'Enter a new file name',
            ),
            onSubmitted: (value) => Navigator.of(context).pop(value.trim()),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(context).pop(controller.text.trim()),
              child: const Text('Rename'),
            ),
          ],
        );
      },
    );
    controller.dispose();

    if (newTitle == null || newTitle.isEmpty || newTitle == record.title) {
      return;
    }

    await ref.read(historyListProvider.notifier).rename(record, newTitle);
    if (!mounted) return;
    _showSnack('Renamed to "$newTitle".');
  }

  Future<void> _handleDelete(HistoryRecord record) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Delete File?'),
          content: Text(
            'Remove "${record.title}" from device storage and history? This cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
              ),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );

    if (confirmed != true) return;
    if (record.id != null) {
      await ref
          .read(expiryReminderServiceProvider)
          .cancelNotificationsForHistory(record.id!);
      ref.invalidate(expiryRemindersListProvider);
    }
    await ref.read(historyListProvider.notifier).delete(record);
    if (!mounted) return;
    _showSnack('Deleted "${record.title}".');
  }

  Future<void> _promptRemoveMissingRecord(HistoryRecord record) async {
    final remove = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: Icon(
          Icons.find_in_page_outlined,
          color: Theme.of(dialogContext).colorScheme.error,
          size: 36,
        ),
        title: const Text('File Deleted Externally'),
        content: Text(
          '"${record.title}.${record.fileType}" is missing from device storage. Remove this entry from history?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Remove Entry'),
          ),
        ],
      ),
    );
    if (remove == true) {
      await ref.read(historyListProvider.notifier).delete(record);
      if (mounted) _showSnack('Removed missing file entry.');
    }
  }

  Future<void> _handleSetReminder(
    HistoryRecord record, {
    DocumentReminder? existing,
  }) async {
    final saved = await showSetExpiryReminderDialog(
      context,
      ref,
      record: record,
      existing: existing,
    );
    if (!mounted || !saved) return;
    _showSnack('Updated document expiry reminder for "${record.title}".');
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  IconData _themeIcon(ThemeMode mode) {
    return switch (mode) {
      ThemeMode.system => Icons.brightness_auto_rounded,
      ThemeMode.light => Icons.light_mode_rounded,
      ThemeMode.dark => Icons.dark_mode_rounded,
    };
  }

  String _themeTooltip(ThemeMode mode) {
    return switch (mode) {
      ThemeMode.system => 'Theme: System (tap to switch)',
      ThemeMode.light => 'Theme: Light (tap to switch)',
      ThemeMode.dark => 'Theme: Dark (tap to switch)',
    };
  }
}

class _QuickActionCard extends StatelessWidget {
  const _QuickActionCard({required this.tool});

  final ToolDefinition tool;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).pushNamed(tool.route),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: tool.accentColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(tool.icon, color: tool.accentColor, size: 22),
              ),
              const SizedBox(height: 10),
              Text(
                tool.shortTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterChipItem extends StatelessWidget {
  const _FilterChipItem({
    required this.label,
    required this.value,
    required this.selectedValue,
    required this.onSelect,
  });

  final String label;
  final String value;
  final String selectedValue;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return FilterChip(
      label: Text(label),
      selected: value == selectedValue,
      onSelected: (_) => onSelect(value),
      visualDensity: VisualDensity.compact,
    );
  }
}

class _RecentFileTile extends StatelessWidget {
  const _RecentFileTile({
    required this.record,
    this.reminder,
    required this.onOpen,
    required this.onShare,
    required this.onSaveToDevice,
    required this.onSetReminder,
    required this.onRename,
    required this.onDelete,
  });

  final HistoryRecord record;
  final DocumentReminder? reminder;
  final VoidCallback onOpen;
  final VoidCallback onShare;
  final VoidCallback onSaveToDevice;
  final VoidCallback onSetReminder;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final badgeColor = _fileTypeColor(record.fileType);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.13),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(_fileTypeIcon(record.fileType), size: 20, color: badgeColor),
                    Text(
                      record.fileType.toUpperCase(),
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        color: badgeColor,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      record.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${record.toolName} • ${AppFormatters.formatBytes(record.sizeBytes)} • ${AppFormatters.formatTimestamp(record.createdAt)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.65),
                      ),
                    ),
                    if (reminder != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        '⏰ ${reminder!.category} expires ${reminder!.expiryDate.day.toString().padLeft(2, '0')}/${reminder!.expiryDate.month.toString().padLeft(2, '0')}/${reminder!.expiryDate.year}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: AppColors.securityAmber,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Share',
                onPressed: onShare,
                icon: const Icon(Icons.share_outlined, size: 20),
              ),
              PopupMenuButton<String>(
                tooltip: 'More actions',
                onSelected: (action) {
                  switch (action) {
                    case 'open':
                      onOpen();
                    case 'share':
                      onShare();
                    case 'save_device':
                      onSaveToDevice();
                    case 'reminder':
                      onSetReminder();
                    case 'rename':
                      onRename();
                    case 'delete':
                      onDelete();
                  }
                },
                itemBuilder: (context) {
                  final ext = record.fileType.toLowerCase();
                  final isImage =
                      ext == 'jpg' ||
                      ext == 'jpeg' ||
                      ext == 'png' ||
                      ext == 'webp';
                  return [
                    const PopupMenuItem(
                      value: 'open',
                      child: ListTile(
                        leading: Icon(Icons.open_in_new_rounded),
                        title: Text('Open'),
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'share',
                      child: ListTile(
                        leading: Icon(Icons.share_outlined),
                        title: Text('Share'),
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                      ),
                    ),
                    PopupMenuItem(
                      value: 'save_device',
                      child: ListTile(
                        leading: Icon(
                          isImage
                              ? Icons.photo_library_outlined
                              : Icons.download_rounded,
                        ),
                        title: Text(
                          isImage ? 'Save to Photos' : 'Save to Downloads',
                        ),
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'reminder',
                      child: ListTile(
                        leading: Icon(Icons.alarm_add_rounded),
                        title: Text('Set Expiry Reminder'),
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'rename',
                      child: ListTile(
                        leading: Icon(Icons.edit_outlined),
                        title: Text('Rename'),
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'delete',
                      child: ListTile(
                        leading: Icon(Icons.delete_outline_rounded),
                        title: Text('Delete'),
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                      ),
                    ),
                  ];
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Color _fileTypeColor(String type) {
    return switch (type.toLowerCase()) {
      'pdf' => AppColors.pdfRed,
      'jpg' || 'jpeg' || 'png' || 'webp' => AppColors.imageBlue,
      'txt' || 'md' || 'csv' => AppColors.tealAccent,
      _ => AppColors.indigoPrimary,
    };
  }

  IconData _fileTypeIcon(String type) {
    return switch (type.toLowerCase()) {
      'pdf' => Icons.picture_as_pdf_rounded,
      'jpg' || 'jpeg' || 'png' || 'webp' => Icons.image_rounded,
      'txt' || 'md' || 'csv' => Icons.description_rounded,
      _ => Icons.insert_drive_file_rounded,
    };
  }
}
