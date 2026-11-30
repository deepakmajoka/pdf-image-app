import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/history_db.dart';
import '../../../core/services/file_save_service.dart';

/// Search query state for filtering recent files on the Home Dashboard.
class HistorySearchNotifier extends Notifier<String> {
  @override
  String build() => '';

  void update(String value) => state = value;

  void clear() => state = '';
}

final historySearchProvider = NotifierProvider<HistorySearchNotifier, String>(
  HistorySearchNotifier.new,
);

/// Active file type filter ('all', 'pdf', 'image', 'txt').
class HistoryFilterNotifier extends Notifier<String> {
  @override
  String build() => 'all';

  void select(String filter) => state = filter;
}

final historyFilterProvider = NotifierProvider<HistoryFilterNotifier, String>(
  HistoryFilterNotifier.new,
);

/// Reactive list of local history files filtered by search query & file type.
class HistoryListNotifier extends AsyncNotifier<List<HistoryRecord>> {
  @override
  Future<List<HistoryRecord>> build() async {
    final db = ref.watch(historyDbProvider);
    final query = ref.watch(historySearchProvider);
    final filter = ref.watch(historyFilterProvider);
    return db.getAllRecords(query: query, fileType: filter);
  }

  Future<void> refresh() async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(() async {
      final db = ref.read(historyDbProvider);
      final query = ref.read(historySearchProvider);
      final filter = ref.read(historyFilterProvider);
      return db.getAllRecords(query: query, fileType: filter);
    });
    ref.invalidate(totalStorageBytesProvider);
  }

  Future<void> rename(HistoryRecord record, String newTitle) async {
    final fileService = ref.read(fileSaveServiceProvider);
    await fileService.renameRecord(record, newTitle);
    await refresh();
  }

  Future<void> delete(HistoryRecord record) async {
    final fileService = ref.read(fileSaveServiceProvider);
    await fileService.deleteRecord(record);
    await refresh();
  }
}

final historyListProvider =
    AsyncNotifierProvider<HistoryListNotifier, List<HistoryRecord>>(
      HistoryListNotifier.new,
    );

/// Total local storage bytes used across all logged offline outputs.
final totalStorageBytesProvider = FutureProvider<int>((ref) async {
  final db = ref.watch(historyDbProvider);
  return db.getTotalSizeBytes();
});
