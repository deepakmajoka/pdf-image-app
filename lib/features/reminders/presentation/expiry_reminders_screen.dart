import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/history_db.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../home/providers/history_provider.dart';
import '../services/expiry_reminder_service.dart';
import 'expiry_reminder_dialog.dart';

/// Offline Document Expiry Reminders screen: attach expiry dates to SQLite files
/// and manage local 15-day & 1-day advance notification alerts.
class ExpiryRemindersScreen extends ConsumerWidget {
  const ExpiryRemindersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final remindersAsync = ref.watch(expiryRemindersListProvider);
    final historyAsync = ref.watch(historyListProvider);

    return Scaffold(
      bottomNavigationBar: const AdBannerFooter(),
      appBar: AppBar(title: const Text('Document Expiry Reminders')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _pickSavedFileAndAttach(context, ref),
        icon: const Icon(Icons.add_alarm_rounded),
        label: const Text('Add Reminder'),
      ),
      body: remindersAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(child: Text('Error loading reminders: $err')),
        data: (reminders) {
          if (reminders.isEmpty) {
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 300),
                  child: Card(
                    child: EmptyStateView(
                      icon: Icons.event_available_rounded,
                      badgeIcon: Icons.notifications_active_rounded,
                      accentColor: AppColors.securityAmber,
                      title: 'Never Miss a Document Renewal',
                      subtitle:
                          'Attach an expiry date (Driving License, Insurance, PUC, Passport) to any saved file. Offline local alerts fire 15 days and 1 day before expiry.',
                      actionLabel: 'Attach to Saved File',
                      actionIcon: Icons.add_alarm_rounded,
                      onAction: () => _pickSavedFileAndAttach(context, ref),
                    ),
                  ),
                ),
              ],
            );
          }

          final records = historyAsync.value ?? const <HistoryRecord>[];
          final recordMap = <int, HistoryRecord>{
            for (final r in records)
              if (r.id != null) r.id!: r,
          };

          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
            itemCount: reminders.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final reminder = reminders[index];
              final now = DateTime.now();
              final today = DateTime(now.year, now.month, now.day);
              final daysLeft = reminder.expiryDate.difference(today).inDays;

              final Color statusColor;
              final String statusLabel;
              if (daysLeft < 0) {
                statusColor = scheme.error;
                statusLabel = 'Expired ${daysLeft.abs()}d ago';
              } else if (daysLeft == 0) {
                statusColor = scheme.error;
                statusLabel = 'Expires Today';
              } else if (daysLeft <= 15) {
                statusColor = AppColors.securityAmber;
                statusLabel = '$daysLeft day(s) left';
              } else {
                statusColor = AppColors.scannerEmerald;
                statusLabel = '$daysLeft days left';
              }

              final linkedRecord = recordMap[reminder.historyId];

              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              color: statusColor.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(11),
                            ),
                            child: Icon(
                              Icons.notifications_active_rounded,
                              color: statusColor,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  reminder.documentTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  '${reminder.category} • Expires ${_formatDate(reminder.expiryDate)}',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                          Chip(
                            visualDensity: VisualDensity.compact,
                            backgroundColor: statusColor.withValues(
                              alpha: 0.14,
                            ),
                            label: Text(
                              statusLabel,
                              style: TextStyle(
                                color: statusColor,
                                fontWeight: FontWeight.w700,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Text(
                            'Alerts: ${reminder.notify15Days ? "15d " : ""}${reminder.notify1Day ? "1d before" : ""}',
                            style: theme.textTheme.labelSmall,
                          ),
                          const Spacer(),
                          TextButton(
                            onPressed: () async {
                              await ref
                                  .read(expiryReminderServiceProvider)
                                  .showImmediateTestAlert(reminder);
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Test notification sent.'),
                                ),
                              );
                            },
                            child: const Text('Test Alert'),
                          ),
                          if (linkedRecord != null)
                            TextButton(
                              onPressed: () => showSetExpiryReminderDialog(
                                context,
                                ref,
                                record: linkedRecord,
                                existing: reminder,
                              ),
                              child: const Text('Edit'),
                            ),
                          IconButton(
                            tooltip: 'Delete Reminder',
                            onPressed: () async {
                              await ref
                                  .read(expiryReminderServiceProvider)
                                  .removeReminder(reminder.historyId);
                              ref.invalidate(expiryRemindersListProvider);
                            },
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              color: scheme.error,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  Future<void> _pickSavedFileAndAttach(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final records = await ref.read(historyDbProvider).getAllRecords();
    if (!context.mounted) return;

    if (records.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Save or scan a document first so an expiry reminder can be attached.',
          ),
        ),
      );
      return;
    }

    final chosen = await showModalBottomSheet<HistoryRecord>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          itemCount: records.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final rec = records[index];
            return ListTile(
              leading: CircleAvatar(
                child: Text(rec.fileType.toUpperCase()),
              ),
              title: Text(rec.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(rec.toolName),
              onTap: () => Navigator.of(sheetContext).pop(rec),
            );
          },
        );
      },
    );

    if (chosen == null || !context.mounted || chosen.id == null) return;
    final existing = await ref
        .read(historyDbProvider)
        .getReminderForHistory(chosen.id!);
    if (!context.mounted) return;
    await showSetExpiryReminderDialog(
      context,
      ref,
      record: chosen,
      existing: existing,
    );
  }

  static String _formatDate(DateTime date) {
    const months = <String>[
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
    return '${date.day.toString().padLeft(2, '0')} ${months[date.month - 1]} ${date.year}';
  }
}
