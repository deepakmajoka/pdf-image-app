import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../../../core/database/history_db.dart';

/// Supported quick document categories for expiry tracking.
abstract final class ExpiryCategories {
  static const List<String> all = <String>[
    'Driving License',
    'Insurance',
    'PUC Certificate',
    'Passport',
    'Visa',
    'Warranty / Guarantee',
    'Custom',
  ];
}

/// Pure scheduled timestamp pair (15 days before + 1 day before expiry).
class ExpirySchedulePlan {
  const ExpirySchedulePlan({
    required this.reminder15DaysAt,
    required this.reminder1DayAt,
  });

  final DateTime? reminder15DaysAt;
  final DateTime? reminder1DayAt;
}

/// Manages local SQLite expiry reminders & offline local notifications.
class ExpiryReminderService {
  ExpiryReminderService({
    required HistoryDb historyDb,
    FlutterLocalNotificationsPlugin? notificationsPlugin,
  }) : _historyDb = historyDb,
       _plugin = notificationsPlugin ?? FlutterLocalNotificationsPlugin();

  static const String _channelId = 'docforge_expiry_alerts';
  static const String _channelName = 'Document Expiry Reminders';
  static const String _channelDesc =
      'Offline alerts 15 days and 1 day before saved documents expire.';

  final HistoryDb _historyDb;
  final FlutterLocalNotificationsPlugin _plugin;
  bool _initialized = false;

  /// Deterministic notification ID for the 15-days-before alert.
  static int notificationId15Days(int historyId) =>
      (historyId.abs() % 100000000) * 10 + 1;

  /// Deterministic notification ID for the 1-day-before alert.
  static int notificationId1Day(int historyId) =>
      (historyId.abs() % 100000000) * 10 + 2;

  /// Calculates local trigger times 15 days and 1 day before [expiryDate] (9:00 AM).
  static ExpirySchedulePlan computeSchedules(
    DateTime expiryDate, {
    DateTime? now,
  }) {
    final reference = now ?? DateTime.now();
    final dayOnly = DateTime(expiryDate.year, expiryDate.month, expiryDate.day);

    final candidate15 = dayOnly
        .subtract(const Duration(days: 15))
        .add(const Duration(hours: 9));
    final candidate1 = dayOnly
        .subtract(const Duration(days: 1))
        .add(const Duration(hours: 9));

    return ExpirySchedulePlan(
      reminder15DaysAt: candidate15.isAfter(reference) ? candidate15 : null,
      reminder1DayAt: candidate1.isAfter(reference) ? candidate1 : null,
    );
  }

  /// Lazily initializes timezone data and local notification plugin.
  Future<void> ensureInitialized() async {
    if (_initialized) return;
    tz_data.initializeTimeZones();
    try {
      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      const darwinInit = DarwinInitializationSettings(
        requestAlertPermission: true,
        requestBadgePermission: true,
        requestSoundPermission: true,
      );
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: androidInit,
          iOS: darwinInit,
        ),
      );
    } catch (_) {
      // Safe no-op in headless VM tests or unsupported targets.
    }
    _initialized = true;
  }

  /// Requests OS notification permission on Android 13+ / iOS when needed.
  Future<bool> requestPermissions() async {
    await ensureInitialized();
    try {
      if (!kIsWeb && Platform.isAndroid) {
        final androidImpl = _plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >();
        final granted = await androidImpl?.requestNotificationsPermission();
        return granted ?? true;
      }
      if (!kIsWeb && Platform.isIOS) {
        final iosImpl = _plugin
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >();
        final granted = await iosImpl?.requestPermissions(
          alert: true,
          badge: true,
          sound: true,
        );
        return granted ?? true;
      }
    } catch (_) {
      return true;
    }
    return true;
  }

  /// Attaches an expiry date in SQLite and schedules 15-day & 1-day alerts.
  Future<DocumentReminder> setExpiryReminder({
    required HistoryRecord record,
    required DateTime expiryDate,
    required String category,
    bool notify15Days = true,
    bool notify1Day = true,
  }) async {
    final historyId = record.id;
    if (historyId == null) {
      throw ArgumentError('Only saved SQLite history records can have reminders.');
    }

    await requestPermissions();

    final normalizedDate = DateTime(
      expiryDate.year,
      expiryDate.month,
      expiryDate.day,
    );
    final saved = await _historyDb.upsertReminder(
      DocumentReminder(
        historyId: historyId,
        documentTitle: record.title,
        category: category.trim().isEmpty ? 'Document' : category.trim(),
        expiryDate: normalizedDate,
        notify15Days: notify15Days,
        notify1Day: notify1Day,
        createdAt: DateTime.now(),
      ),
    );

    await cancelNotificationsForHistory(historyId);
    final plan = computeSchedules(normalizedDate);
    final formattedDate = _formatShortDate(normalizedDate);

    if (notify15Days && plan.reminder15DaysAt != null) {
      await _scheduleAt(
        id: notificationId15Days(historyId),
        when: plan.reminder15DaysAt!,
        title: '15 Days Left: ${saved.category}',
        body:
            '"${saved.documentTitle}" expires on $formattedDate. Renew or back up soon.',
        payload: 'expiry:$historyId',
      );
    }

    if (notify1Day && plan.reminder1DayAt != null) {
      await _scheduleAt(
        id: notificationId1Day(historyId),
        when: plan.reminder1DayAt!,
        title: 'Expires Tomorrow: ${saved.category}',
        body: '"${saved.documentTitle}" expires tomorrow ($formattedDate).',
        payload: 'expiry:$historyId',
      );
    }

    return saved;
  }

  /// Cancels notifications and removes the reminder row for [historyId].
  Future<void> removeReminder(int historyId) async {
    await cancelNotificationsForHistory(historyId);
    await _historyDb.deleteReminderByHistoryId(historyId);
  }

  /// Cancels scheduled 15-day and 1-day notifications for [historyId].
  Future<void> cancelNotificationsForHistory(int historyId) async {
    await ensureInitialized();
    try {
      await _plugin.cancel(id: notificationId15Days(historyId));
      await _plugin.cancel(id: notificationId1Day(historyId));
    } catch (_) {}
  }

  /// Sends an immediate preview alert so users can verify notifications offline.
  Future<void> showImmediateTestAlert(DocumentReminder reminder) async {
    await requestPermissions();
    try {
      await _plugin.show(
        id: notificationId1Day(reminder.historyId) + 5,
        title: 'Expiry Reminder Active: ${reminder.category}',
        body:
            '"${reminder.documentTitle}" expires ${_formatShortDate(reminder.expiryDate)}. Alerts set for 15d & 1d before.',
        notificationDetails: _buildNotificationDetails(),
      );
    } catch (_) {
      // Safe no-op in VM tests or unsupported targets.
    }
  }

  Future<List<DocumentReminder>> getAllReminders() {
    return _historyDb.getAllReminders();
  }

  Future<void> _scheduleAt({
    required int id,
    required DateTime when,
    required String title,
    required String body,
    required String payload,
  }) async {
    await ensureInitialized();
    try {
      final scheduledTz = tz.TZDateTime.fromMillisecondsSinceEpoch(
        tz.local,
        when.millisecondsSinceEpoch,
      );
      await _plugin.zonedSchedule(
        id: id,
        scheduledDate: scheduledTz,
        notificationDetails: _buildNotificationDetails(),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        title: title,
        body: body,
        payload: payload,
      );
    } catch (_) {
      // Safe no-op in headless VM tests or unsupported targets.
    }
  }

  NotificationDetails _buildNotificationDetails() {
    return const NotificationDetails(
      android: AndroidNotificationDetails(
        _channelId,
        _channelName,
        channelDescription: _channelDesc,
        importance: Importance.high,
        priority: Priority.high,
      ),
      iOS: DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      ),
    );
  }

  static String _formatShortDate(DateTime date) {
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

final expiryReminderServiceProvider = Provider<ExpiryReminderService>((ref) {
  final db = ref.watch(historyDbProvider);
  return ExpiryReminderService(historyDb: db);
});

final expiryRemindersListProvider = FutureProvider<List<DocumentReminder>>((
  ref,
) async {
  return ref.watch(expiryReminderServiceProvider).getAllReminders();
});
