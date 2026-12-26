import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'location_model.dart';

/// Persistent local SQLite queue for offline GPS coordinates on the Transmitter.
///
/// Pending records are never silently deleted and survive app restarts.
class LocalLocationDatabase {
  LocalLocationDatabase({Future<Database> Function()? databaseOpener})
      : _databaseOpener = databaseOpener;

  final Future<Database> Function()? _databaseOpener;
  Database? _db;

  Future<Database> get database async {
    if (_db != null && _db!.isOpen) return _db!;
    if (_databaseOpener != null) {
      _db = await _databaseOpener();
      return _db!;
    }
    final dir = await getDatabasesPath();
    final dbPath = p.join(dir, 'echolink_locations.db');
    _db = await openDatabase(
      dbPath,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE location_queue (
            id TEXT PRIMARY KEY,
            pair_id TEXT NOT NULL,
            transmitter_user_id TEXT NOT NULL,
            latitude REAL NOT NULL,
            longitude REAL NOT NULL,
            accuracy REAL NOT NULL,
            recorded_at TEXT NOT NULL,
            sync_status TEXT NOT NULL
          )
        ''');
        await db.execute('''
          CREATE INDEX idx_location_queue_pending
            ON location_queue (pair_id, sync_status, recorded_at ASC)
        ''');
      },
    );
    return _db!;
  }

  /// Inserts [record] idempotently (`ConflictAlgorithm.ignore`). Returns `true`
  /// if inserted, `false` if duplicate or invalid.
  Future<bool> insertIfNew(LocationRecord record) async {
    if (!record.isValid) return false;
    final db = await database;
    final rowId = await db.insert(
      'location_queue',
      record.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    return rowId != 0;
  }

  Future<List<LocationRecord>> getPendingBatch({
    required String pairId,
    int limit = 50,
  }) async {
    final db = await database;
    final rows = await db.query(
      'location_queue',
      where: 'pair_id = ? AND sync_status = ?',
      whereArgs: [pairId, LocationSyncStatus.pending.name],
      orderBy: 'recorded_at ASC',
      limit: limit,
    );
    return rows.map(LocationRecord.fromDbMap).toList(growable: false);
  }

  Future<void> markSynced(List<String> ids) async {
    if (ids.isEmpty) return;
    final db = await database;
    final placeholders = List.filled(ids.length, '?').join(',');
    await db.rawDelete(
      'DELETE FROM location_queue WHERE id IN ($placeholders) OR sync_status = ?',
      [...ids, LocationSyncStatus.synced.name],
    );
  }

  Future<int> countPending(String pairId) async {
    final db = await database;
    final res = await db.rawQuery(
      'SELECT COUNT(*) AS cnt FROM location_queue WHERE pair_id = ? AND sync_status = ?',
      [pairId, LocationSyncStatus.pending.name],
    );
    return Sqflite.firstIntValue(res) ?? 0;
  }

  /// Explicit user-triggered deletion of local pair location records.
  Future<void> deletePairRecords(String pairId) async {
    final db = await database;
    await db.delete(
      'location_queue',
      where: 'pair_id = ?',
      whereArgs: [pairId],
    );
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }
}
