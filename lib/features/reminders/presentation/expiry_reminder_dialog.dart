import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/history_db.dart';
import '../services/expiry_reminder_service.dart';

/// Opens a reusable Material 3 dialog to attach, update, or remove a document
/// expiry reminder (scheduling offline alerts 15 days and 1 day before expiry).
Future<bool> showSetExpiryReminderDialog(
  BuildContext context,
  WidgetRef ref, {
  required HistoryRecord record,
  DocumentReminder? existing,
}) async {
  DateTime selectedDate =
      existing?.expiryDate ?? DateTime.now().add(const Duration(days: 30));
  String selectedCategory = existing?.category ?? ExpiryCategories.all.first;
  bool notify15Days = existing?.notify15Days ?? true;
  bool notify1Day = existing?.notify1Day ?? true;

  final action = await showDialog<String>(
    context: context,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (context, setDialogState) {
          final formatted =
              '${selectedDate.day.toString().padLeft(2, '0')}/'
              '${selectedDate.month.toString().padLeft(2, '0')}/'
              '${selectedDate.year}';

          return AlertDialog(
            title: const Text('Document Expiry Reminder'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    record.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: ExpiryCategories.all.contains(selectedCategory)
                        ? selectedCategory
                        : ExpiryCategories.all.last,
                    decoration: const InputDecoration(
                      labelText: 'Document Category',
                      isDense: true,
                    ),
                    items: [
                      for (final cat in ExpiryCategories.all)
                        DropdownMenuItem(value: cat, child: Text(cat)),
                    ],
                    onChanged: (v) {
                      if (v != null) setDialogState(() => selectedCategory = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: selectedDate,
                        firstDate: DateTime.now().subtract(
                          const Duration(days: 365),
                        ),
                        lastDate: DateTime.now().add(
                          const Duration(days: 365 * 20),
                        ),
                      );
                      if (picked != null) {
                        setDialogState(() => selectedDate = picked);
                      }
                    },
                    icon: const Icon(Icons.event_rounded),
                    label: Text('Expiry Date: $formatted'),
                  ),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Notify 15 days before expiry'),
                    value: notify15Days,
                    onChanged: (v) =>
                        setDialogState(() => notify15Days = v ?? true),
                  ),
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Notify 1 day before expiry'),
                    value: notify1Day,
                    onChanged: (v) =>
                        setDialogState(() => notify1Day = v ?? true),
                  ),
                ],
              ),
            ),
            actions: [
              if (existing != null)
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop('remove'),
                  child: Text(
                    'Remove',
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ),
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop('cancel'),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop('save'),
                child: const Text('Save Reminder'),
              ),
            ],
          );
        },
      );
    },
  );

  if (action == null || action == 'cancel' || record.id == null) {
    return false;
  }

  final service = ref.read(expiryReminderServiceProvider);
  if (action == 'remove') {
    await service.removeReminder(record.id!);
    ref.invalidate(expiryRemindersListProvider);
    return true;
  }

  if (action == 'save') {
    await service.setExpiryReminder(
      record: record,
      expiryDate: selectedDate,
      category: selectedCategory,
      notify15Days: notify15Days,
      notify1Day: notify1Day,
    );
    ref.invalidate(expiryRemindersListProvider);
    return true;
  }

  return false;
}
