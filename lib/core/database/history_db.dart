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

/// Offline SQLite helper storing metadata for every generated output file.
class HistoryDb {
  HistoryDb({String? customDbPath, DatabaseFactory? customFactory})
    : _customDbPath = customDbPath,
      _customFactory = customFactory;

  static const String tableName = 'history_files';
  static const String settingsTable = 'app_settings';
  static const String remindersTable = 'document_reminders';
  static const String _dbFileName = 'docforge_offline.db';
  static const int _dbVersion = 3;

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
