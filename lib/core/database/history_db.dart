import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// Represents a locally generated or processed document stored in SQLite.
class HistoryRecord {
  const HistoryRecord({
    this.id,
    required this.title,
    required this.filePath,
    required this.fileType,
    required this.sizeBytes,
    required this.toolName,
    required this.createdAt,
  });

  final int? id;
  final String title;
  final String filePath;
  final String fileType;
  final int sizeBytes;
  final String toolName;
  final DateTime createdAt;

  factory HistoryRecord.fromMap(Map<String, Object?> map) {
    return HistoryRecord(
      id: map['id'] as int?,
      title: map['title'] as String? ?? 'Untitled',
      filePath: map['filePath'] as String? ?? '',
      fileType: (map['fileType'] as String? ?? 'file').toLowerCase(),
      sizeBytes: map['sizeBytes'] as int? ?? 0,
      toolName: map['toolName'] as String? ?? 'DocForge',
      createdAt:
          DateTime.tryParse(map['createdAt'] as String? ?? '') ??
          DateTime.now(),
    );
  }

  Map<String, Object?> toMap() {
    return <String, Object?>{
      if (id != null) 'id': id,
      'title': title,
      'filePath': filePath,
      'fileType': fileType.toLowerCase(),
      'sizeBytes': sizeBytes,
      'toolName': toolName,
      'createdAt': createdAt.toIso8601String(),
    };
  }

  HistoryRecord copyWith({
    int? id,
    String? title,
    String? filePath,
    String? fileType,
    int? sizeBytes,
    String? toolName,
    DateTime? createdAt,
  }) {
    return HistoryRecord(
      id: id ?? this.id,
      title: title ?? this.title,
      filePath: filePath ?? this.filePath,
      fileType: fileType ?? this.fileType,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      toolName: toolName ?? this.toolName,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}

/// Offline document expiry reminder attached to a saved [HistoryRecord].
class DocumentReminder {
  const DocumentReminder({
    this.id,
    required this.historyId,
    required this.documentTitle,
    required this.category,
    required this.expiryDate,
    this.notify15Days = true,
    this.notify1Day = true,
    required this.createdAt,
  });

  final int? id;
  final int historyId;
  final String documentTitle;
  final String category;
  final DateTime expiryDate;
  final bool notify15Days;
  final bool notify1Day;
  final DateTime createdAt;

  factory DocumentReminder.fromMap(Map<String, Object?> map) {
    return DocumentReminder(
      id: map['id'] as int?,
      historyId: map['historyId'] as int? ?? 0,
      documentTitle: map['documentTitle'] as String? ?? 'Document',
      category: map['category'] as String? ?? 'Custom',
      expiryDate:
          DateTime.tryParse(map['expiryDate'] as String? ?? '') ??
          DateTime.now(),
      notify15Days: (map['notify15Days'] as int? ?? 1) == 1,
      notify1Day: (map['notify1Day'] as int? ?? 1) == 1,
      createdAt:
          DateTime.tryParse(map['createdAt'] as String? ?? '') ??
          DateTime.now(),
    );
  }

  Map<String, Object?> toMap() {
    return <String, Object?>{
      if (id != null) 'id': id,
      'historyId': historyId,
      'documentTitle': documentTitle,
      'category': category,
      'expiryDate': expiryDate.toIso8601String(),
      'notify15Days': notify15Days ? 1 : 0,
      'notify1Day': notify1Day ? 1 : 0,
      'createdAt': createdAt.toIso8601String(),
    };
  }

  DocumentReminder copyWith({
    int? id,
    int? historyId,
    String? documentTitle,
    String? category,
    DateTime? expiryDate,
    bool? notify15Days,
    bool? notify1Day,
    DateTime? createdAt,
  }) {
    return DocumentReminder(
      id: id ?? this.id,
      historyId: historyId ?? this.historyId,
      documentTitle: documentTitle ?? this.documentTitle,
      category: category ?? this.category,
      expiryDate: expiryDate ?? this.expiryDate,
      notify15Days: notify15Days ?? this.notify15Days,
      notify1Day: notify1Day ?? this.notify1Day,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}

/// Offline receipt / expense record persisted in SQLite `expenses`.
class ExpenseRecord {
  const ExpenseRecord({
    this.id,
    required this.merchantName,
    required this.date,
    required this.category,
    required this.totalAmount,
    this.receiptPath = '',
  });

  final int? id;
  final String merchantName;
  final DateTime date;
  final String category;
  final double totalAmount;
  final String receiptPath;

  factory ExpenseRecord.fromMap(Map<String, Object?> map) {
    final rawAmount = map['totalAmount'];
    return ExpenseRecord(
      id: map['id'] as int?,
      merchantName: map['merchantName'] as String? ?? 'Unknown Merchant',
      date:
          DateTime.tryParse(map['date'] as String? ?? '') ?? DateTime.now(),
      category: map['category'] as String? ?? 'Other',
      totalAmount: rawAmount is num ? rawAmount.toDouble() : 0.0,
      receiptPath: map['receiptPath'] as String? ?? '',
    );
  }

  Map<String, Object?> toMap() {
    return <String, Object?>{
      if (id != null) 'id': id,
      'merchantName': merchantName,
      'date': date.toIso8601String(),
      'category': category,
      'totalAmount': totalAmount,
      'receiptPath': receiptPath,
    };
  }

  ExpenseRecord copyWith({
    int? id,
    String? merchantName,
    DateTime? date,
    String? category,
    double? totalAmount,
    String? receiptPath,
  }) {
    return ExpenseRecord(
      id: id ?? this.id,
      merchantName: merchantName ?? this.merchantName,
      date: date ?? this.date,
      category: category ?? this.category,
      totalAmount: totalAmount ?? this.totalAmount,
      receiptPath: receiptPath ?? this.receiptPath,
    );
  }
}

/// Offline SQLite helper storing metadata for every generated output file.
class HistoryDb {
  HistoryDb({String? customDbPath, DatabaseFactory? customFactory})
    : _customDbPath = customDbPath,
      _customFactory = customFactory;

  static const String tableName = 'history_files';
  static const String settingsTable = 'app_settings';
  static const String remindersTable = 'document_reminders';
  static const String expensesTable = 'expenses';
  static const String _dbFileName = 'docforge_offline.db';
  static const int _dbVersion = 4;

  final String? _customDbPath;
  final DatabaseFactory? _customFactory;
  Database? _db;
  Future<Database>? _openingFuture;

  Future<Database> get database async {
    if (_db != null && _db!.isOpen) {
      return _db!;
    }
    _openingFuture ??= _openDatabase();
    _db = await _openingFuture!;
    return _db!;
  }

  Future<Database> _openDatabase() async {
    final factory = _customFactory ?? databaseFactory;
    final dbPath =
        _customDbPath ?? p.join(await getDatabasesPath(), _dbFileName);

    return factory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: _dbVersion,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE $tableName (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              title TEXT NOT NULL,
              filePath TEXT NOT NULL,
              fileType TEXT NOT NULL,
              sizeBytes INTEGER NOT NULL,
              toolName TEXT NOT NULL,
              createdAt TEXT NOT NULL
            )
          ''');
          await db.execute(
            'CREATE INDEX idx_history_created_at ON $tableName (createdAt DESC)',
          );
          await db.execute('''
            CREATE TABLE IF NOT EXISTS $settingsTable (
              key TEXT PRIMARY KEY,
              value TEXT NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE IF NOT EXISTS $remindersTable (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              historyId INTEGER NOT NULL UNIQUE,
              documentTitle TEXT NOT NULL,
              category TEXT NOT NULL,
              expiryDate TEXT NOT NULL,
              notify15Days INTEGER NOT NULL DEFAULT 1,
              notify1Day INTEGER NOT NULL DEFAULT 1,
              createdAt TEXT NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE IF NOT EXISTS $expensesTable (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              merchantName TEXT NOT NULL,
              date TEXT NOT NULL,
              category TEXT NOT NULL,
              totalAmount REAL NOT NULL,
              receiptPath TEXT NOT NULL DEFAULT ''
            )
          ''');
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 2) {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS $settingsTable (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
              )
            ''');
          }
          if (oldVersion < 3) {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS $remindersTable (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                historyId INTEGER NOT NULL UNIQUE,
                documentTitle TEXT NOT NULL,
                category TEXT NOT NULL,
                expiryDate TEXT NOT NULL,
                notify15Days INTEGER NOT NULL DEFAULT 1,
                notify1Day INTEGER NOT NULL DEFAULT 1,
                createdAt TEXT NOT NULL
              )
            ''');
          }
          if (oldVersion < 4) {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS $expensesTable (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                merchantName TEXT NOT NULL,
                date TEXT NOT NULL,
                category TEXT NOT NULL,
                totalAmount REAL NOT NULL,
                receiptPath TEXT NOT NULL DEFAULT ''
              )
            ''');
          }
        },
        onOpen: (db) async {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS $settingsTable (
              key TEXT PRIMARY KEY,
              value TEXT NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE IF NOT EXISTS $remindersTable (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              historyId INTEGER NOT NULL UNIQUE,
              documentTitle TEXT NOT NULL,
              category TEXT NOT NULL,
              expiryDate TEXT NOT NULL,
              notify15Days INTEGER NOT NULL DEFAULT 1,
              notify1Day INTEGER NOT NULL DEFAULT 1,
              createdAt TEXT NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE IF NOT EXISTS $expensesTable (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              merchantName TEXT NOT NULL,
              date TEXT NOT NULL,
              category TEXT NOT NULL,
              totalAmount REAL NOT NULL,
              receiptPath TEXT NOT NULL DEFAULT ''
            )
          ''');
        },
      ),
    );
  }

  /// Reads a string setting from local SQLite `app_settings`.
  Future<String?> getSetting(String key) async {
    final db = await database;
    final rows = await db.query(
      settingsTable,
      columns: const ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  /// Inserts or updates a string setting in local SQLite `app_settings`.
  Future<void> setSetting(String key, String value) async {
    final db = await database;
    await db.insert(
      settingsTable,
      <String, Object?>{'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Inserts a new record and returns it populated with the generated [id].
  Future<HistoryRecord> insertRecord(HistoryRecord record) async {
    final db = await database;
    final id = await db.insert(
      tableName,
      record.toMap()..remove('id'),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return record.copyWith(id: id);
  }

  /// Fetches recent records, optionally filtered by search [query] or [fileType].
  Future<List<HistoryRecord>> getAllRecords({
    String? query,
    String? fileType,
  }) async {
    final db = await database;
    final whereClauses = <String>[];
    final whereArgs = <Object?>[];

    final trimmedQuery = query?.trim() ?? '';
    if (trimmedQuery.isNotEmpty) {
      whereClauses.add(
        '(LOWER(title) LIKE ? OR LOWER(toolName) LIKE ? OR LOWER(fileType) LIKE ?)',
      );
      final pattern = '%${trimmedQuery.toLowerCase()}%';
      whereArgs.addAll([pattern, pattern, pattern]);
    }

    final normalizedType = fileType?.trim().toLowerCase() ?? '';
    if (normalizedType.isNotEmpty && normalizedType != 'all') {
      if (normalizedType == 'image') {
        whereClauses.add("LOWER(fileType) IN ('jpg', 'jpeg', 'png', 'webp')");
      } else {
        whereClauses.add('LOWER(fileType) = ?');
        whereArgs.add(normalizedType);
      }
    }

    final rows = await db.query(
      tableName,
      where: whereClauses.isEmpty ? null : whereClauses.join(' AND '),
      whereArgs: whereArgs.isEmpty ? null : whereArgs,
      orderBy: 'createdAt DESC, id DESC',
    );
    return rows.map(HistoryRecord.fromMap).toList(growable: false);
  }

  /// Updates a record's [title] and optionally its [filePath].
  Future<int> updateRecordTitle(
    int id, {
    required String title,
    String? filePath,
  }) async {
    final db = await database;
    final values = <String, Object?>{'title': title};
    if (filePath != null) {
      values['filePath'] = filePath;
    }
    return db.update(tableName, values, where: 'id = ?', whereArgs: [id]);
  }

  /// Deletes a single record by [id] (and any attached expiry reminder).
  Future<int> deleteRecord(int id) async {
    final db = await database;
    await db.delete(remindersTable, where: 'historyId = ?', whereArgs: [id]);
    return db.delete(tableName, where: 'id = ?', whereArgs: [id]);
  }

  /// Inserts or updates a [DocumentReminder] keyed by [DocumentReminder.historyId].
  Future<DocumentReminder> upsertReminder(DocumentReminder reminder) async {
    final db = await database;
    final map = reminder.toMap()..remove('id');
    await db.insert(
      remindersTable,
      map,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    final saved = await getReminderForHistory(reminder.historyId);
    return saved ?? reminder;
  }

  /// Fetches the reminder attached to [historyId], if present.
  Future<DocumentReminder?> getReminderForHistory(int historyId) async {
    final db = await database;
    final rows = await db.query(
      remindersTable,
      where: 'historyId = ?',
      whereArgs: [historyId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return DocumentReminder.fromMap(rows.first);
  }

  /// Returns all document expiry reminders ordered by nearest expiry date.
  Future<List<DocumentReminder>> getAllReminders() async {
    final db = await database;
    final rows = await db.query(
      remindersTable,
      orderBy: 'expiryDate ASC, id DESC',
    );
    return rows.map(DocumentReminder.fromMap).toList(growable: false);
  }

  /// Removes a reminder attached to [historyId].
  Future<int> deleteReminderByHistoryId(int historyId) async {
    final db = await database;
    return db.delete(
      remindersTable,
      where: 'historyId = ?',
      whereArgs: [historyId],
    );
  }

  /// Inserts a new scanned receipt / expense record in SQLite `expenses`.
  Future<ExpenseRecord> insertExpense(ExpenseRecord expense) async {
    final db = await database;
    final id = await db.insert(
      expensesTable,
      expense.toMap()..remove('id'),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return expense.copyWith(id: id);
  }

  /// Updates an existing expense record.
  Future<int> updateExpense(ExpenseRecord expense) async {
    if (expense.id == null) return 0;
    final db = await database;
    return db.update(
      expensesTable,
      expense.toMap()..remove('id'),
      where: 'id = ?',
      whereArgs: [expense.id],
    );
  }

  /// Returns all expense records ordered newest first.
  Future<List<ExpenseRecord>> getAllExpenses() async {
    final db = await database;
    final rows = await db.query(
      expensesTable,
      orderBy: 'date DESC, id DESC',
    );
    return rows.map(ExpenseRecord.fromMap).toList(growable: false);
  }

  /// Returns all expense records falling inside [yearMonth].
  Future<List<ExpenseRecord>> getExpensesForMonth(DateTime yearMonth) async {
    final all = await getAllExpenses();
    return all
        .where(
          (e) =>
              e.date.year == yearMonth.year && e.date.month == yearMonth.month,
        )
        .toList(growable: false);
  }

  /// Deletes an expense record by [id].
  Future<int> deleteExpense(int id) async {
    final db = await database;
    return db.delete(expensesTable, where: 'id = ?', whereArgs: [id]);
  }

  /// Exports all SQLite tables (`history_files`, `app_settings`,
  /// `document_reminders`, `expenses`) as a portable JSON-serializable snapshot.
  Future<Map<String, List<Map<String, Object?>>>> exportAllTables() async {
    final db = await database;
    final historyRows = await db.query(tableName, orderBy: 'id ASC');
    final settingRows = await db.query(settingsTable);
    final reminderRows = await db.query(remindersTable, orderBy: 'id ASC');
    final expenseRows = await db.query(expensesTable, orderBy: 'id ASC');

    return <String, List<Map<String, Object?>>>{
      tableName: historyRows
          .map((r) => Map<String, Object?>.from(r))
          .toList(growable: false),
      settingsTable: settingRows
          .map((r) => Map<String, Object?>.from(r))
          .toList(growable: false),
      remindersTable: reminderRows
          .map((r) => Map<String, Object?>.from(r))
          .toList(growable: false),
      expensesTable: expenseRows
          .map((r) => Map<String, Object?>.from(r))
          .toList(growable: false),
    };
  }

  /// Replaces all SQLite tables from a restored backup snapshot inside a
  /// single transaction, re-mapping file paths to [remappedDocsDir].
  Future<void> restoreAllTables(
    Map<String, dynamic> snapshot, {
    required String remappedDocsDir,
  }) async {
    final db = await database;

    String remapPath(String oldPath) {
      if (oldPath.trim().isEmpty) return '';
      final normalized = oldPath.replaceAll('\\', '/');
      const markerOutputs = 'DocForgeOutputs/';
      const markerSigs = 'DocForgeSignatures/';
      final idxOut = normalized.indexOf(markerOutputs);
      if (idxOut != -1) {
        final tail = normalized.substring(idxOut).split('/');
        return p.joinAll(<String>[remappedDocsDir, ...tail]);
      }
      final idxSig = normalized.indexOf(markerSigs);
      if (idxSig != -1) {
        final tail = normalized.substring(idxSig).split('/');
        return p.joinAll(<String>[remappedDocsDir, ...tail]);
      }
      return p.join(remappedDocsDir, 'DocForgeOutputs', p.basename(normalized));
    }

    await db.transaction((txn) async {
      await txn.delete(remindersTable);
      await txn.delete(tableName);
      await txn.delete(settingsTable);
      await txn.delete(expensesTable);

      final historyList =
          (snapshot[tableName] as List<dynamic>? ?? const <dynamic>[])
              .cast<Map<String, dynamic>>();
      for (final row in historyList) {
        final copy = Map<String, Object?>.from(row);
        copy['filePath'] = remapPath((copy['filePath'] as String?) ?? '');
        await txn.insert(
          tableName,
          copy,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      final settingsList =
          (snapshot[settingsTable] as List<dynamic>? ?? const <dynamic>[])
              .cast<Map<String, dynamic>>();
      for (final row in settingsList) {
        await txn.insert(
          settingsTable,
          Map<String, Object?>.from(row),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      final remindersList =
          (snapshot[remindersTable] as List<dynamic>? ?? const <dynamic>[])
              .cast<Map<String, dynamic>>();
      for (final row in remindersList) {
        await txn.insert(
          remindersTable,
          Map<String, Object?>.from(row),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      final expensesList =
          (snapshot[expensesTable] as List<dynamic>? ?? const <dynamic>[])
              .cast<Map<String, dynamic>>();
      for (final row in expensesList) {
        final copy = Map<String, Object?>.from(row);
        final rawReceipt = (copy['receiptPath'] as String?) ?? '';
        copy['receiptPath'] = rawReceipt.isEmpty ? '' : remapPath(rawReceipt);
        await txn.insert(
          expensesTable,
          copy,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  /// Returns the sum of all logged file sizes in bytes.
  Future<int> getTotalSizeBytes() async {
    final db = await database;
    final result = await db.rawQuery(
      'SELECT COALESCE(SUM(sizeBytes), 0) AS total FROM $tableName',
    );
    if (result.isEmpty) return 0;
    return (result.first['total'] as int?) ?? 0;
  }

  /// Closes the underlying SQLite connection.
  Future<void> close() async {
    if (_db != null && _db!.isOpen) {
      await _db!.close();
    }
    _db = null;
    _openingFuture = null;
  }
}

final historyDbProvider = Provider<HistoryDb>((ref) {
  final db = HistoryDb();
  ref.onDispose(db.close);
  return db;
});
