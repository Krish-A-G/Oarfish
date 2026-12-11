import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../../core/constants/app_constants.dart';
import '../models/cheat_code.dart';
import '../models/game.dart';
import '../models/save_backup.dart';
import '../models/save_slot.dart';
import '../storage/app_storage_manager.dart';

class AppDatabase {
  static final AppDatabase _instance = AppDatabase._internal();
  factory AppDatabase() => _instance;
  AppDatabase._internal();

  Database? _db;

  Future<Database> get database async {
    if (_db != null && _db!.isOpen) return _db!;
    _db = await _initDatabase();
    return _db!;
  }

  Future<void> initForTesting(Database customDb) async {
    _db = customDb;
    await _onCreate(customDb, AppConstants.databaseVersion);
  }

  Future<Database> _initDatabase() async {
    final storage = AppStorageManager();
    final dbPath = p.join(storage.baseDirectory.path, 'pokevault_v2.db');

    return await openDatabase(
      dbPath,
      version: AppConstants.databaseVersion,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
  }

  Future<void> _onCreate(Database db, int version) async {
    // 1. Games table (rom_path unique so identical ROMs in separate folders work independently)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS games (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        platform TEXT NOT NULL,
        rom_path TEXT NOT NULL,
        rom_hash TEXT NOT NULL,
        game_code TEXT,
        artwork_path TEXT,
        file_size INTEGER NOT NULL,
        created_at TEXT NOT NULL,
        last_played_at TEXT,
        is_in_library INTEGER NOT NULL DEFAULT 1,
        rom_display_name TEXT,
        folder_uri TEXT,
        parent_doc_id TEXT,
        relative_path TEXT,
        last_modified_ms INTEGER NOT NULL DEFAULT 0
      )
    ''');

    // 2. Dynamic Save Instances table (unlimited instances >= 1, stable numbering)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS save_slots (
        id TEXT PRIMARY KEY,
        game_id TEXT NOT NULL REFERENCES games(id) ON DELETE CASCADE,
        slot_number INTEGER NOT NULL CHECK(slot_number >= 1),
        battery_save_path TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        playtime_seconds INTEGER NOT NULL DEFAULT 0,
        is_occupied INTEGER NOT NULL DEFAULT 0,
        UNIQUE(game_id, slot_number)
      )
    ''');

    // 3. Save Backups table
    await db.execute('''
      CREATE TABLE IF NOT EXISTS save_backups (
        id TEXT PRIMARY KEY,
        slot_id TEXT NOT NULL REFERENCES save_slots(id) ON DELETE CASCADE,
        backup_path TEXT NOT NULL,
        backup_type TEXT NOT NULL,
        file_size INTEGER NOT NULL,
        sha256_hash TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');

    // 4. Cheats table
    await db.execute('''
      CREATE TABLE IF NOT EXISTS cheats (
        id TEXT PRIMARY KEY,
        game_hash TEXT NOT NULL,
        name TEXT NOT NULL,
        code TEXT NOT NULL,
        type TEXT NOT NULL,
        is_enabled INTEGER NOT NULL DEFAULT 1
      )
    ''');
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await _onCreate(db, newVersion);
    }
    if (oldVersion < 3) {
      // Rebuild games (drop UNIQUE constraint on rom_hash, add folder metadata columns)
      // and save_slots (remove CHECK slot_number <= 4 cap) while preserving all existing data.
      await db.execute('PRAGMA foreign_keys = OFF');
      await db.transaction((txn) async {
        await txn.execute('''
          CREATE TABLE IF NOT EXISTS games_v3 (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            platform TEXT NOT NULL,
            rom_path TEXT NOT NULL,
            rom_hash TEXT NOT NULL,
            game_code TEXT,
            artwork_path TEXT,
            file_size INTEGER NOT NULL,
            created_at TEXT NOT NULL,
            last_played_at TEXT,
            is_in_library INTEGER NOT NULL DEFAULT 1,
            rom_display_name TEXT,
            folder_uri TEXT,
            parent_doc_id TEXT,
            relative_path TEXT,
            last_modified_ms INTEGER NOT NULL DEFAULT 0
          )
        ''');
        await txn.execute('''
          INSERT OR IGNORE INTO games_v3 (
            id, title, platform, rom_path, rom_hash, game_code, artwork_path,
            file_size, created_at, last_played_at, is_in_library
          )
          SELECT id, title, platform, rom_path, rom_hash, game_code, artwork_path,
                 file_size, created_at, last_played_at, is_in_library
          FROM games
        ''');
        await txn.execute('DROP TABLE games');
        await txn.execute('ALTER TABLE games_v3 RENAME TO games');

        await txn.execute('''
          CREATE TABLE IF NOT EXISTS save_slots_v3 (
            id TEXT PRIMARY KEY,
            game_id TEXT NOT NULL REFERENCES games(id) ON DELETE CASCADE,
            slot_number INTEGER NOT NULL CHECK(slot_number >= 1),
            battery_save_path TEXT NOT NULL,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            playtime_seconds INTEGER NOT NULL DEFAULT 0,
            is_occupied INTEGER NOT NULL DEFAULT 0,
            UNIQUE(game_id, slot_number)
          )
        ''');
        await txn.execute('''
          INSERT OR IGNORE INTO save_slots_v3 (
            id, game_id, slot_number, battery_save_path, created_at, updated_at,
            playtime_seconds, is_occupied
          )
          SELECT id, game_id, slot_number, battery_save_path, created_at, updated_at,
                 playtime_seconds, is_occupied
          FROM save_slots
        ''');
        await txn.execute('DROP TABLE save_slots');
        await txn.execute('ALTER TABLE save_slots_v3 RENAME TO save_slots');
      });
      await db.execute('PRAGMA foreign_keys = ON');
    }
  }

  // ==================== GAMES CRUD ====================

  /// Inserts a new game into the database and seeds either discovered instances
  /// or exactly 1 default initial instance (never fixed 4 empty slots).
  Future<int> insertGame(
    Game game, {
    bool seedInitialInstance = true,
    List<SaveSlot>? initialInstances,
  }) async {
    final db = await database;
    final storage = AppStorageManager();
    final instanceNums = initialInstances != null && initialInstances.isNotEmpty
        ? initialInstances.map((e) => e.slotNumber)
        : const [1];
    await storage.ensureGameDirectories(game.id, instanceNumbers: instanceNums);

    return await db.transaction<int>((txn) async {
      final res = await txn.insert(
        'games',
        game.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      if (initialInstances != null && initialInstances.isNotEmpty) {
        for (final slot in initialInstances) {
          await txn.insert(
            'save_slots',
            slot.toMap(),
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
      } else if (seedInitialInstance) {
        final nowStr = DateTime.now().toIso8601String();
        final savePath = storage.resolveInstanceSavePath(game, 1);
        await txn.insert(
          'save_slots',
          {
            'id': '${game.id}_slot_1',
            'game_id': game.id,
            'slot_number': 1,
            'battery_save_path': savePath,
            'created_at': nowStr,
            'updated_at': nowStr,
            'playtime_seconds': 0,
            'is_occupied': 0,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      return res;
    });
  }

  /// Returns all games currently visible in the user's Library
  Future<List<Game>> getLibraryGames() async {
    final db = await database;
    final maps = await db.query(
      'games',
      where: 'is_in_library = 1',
      orderBy: 'title ASC',
    );
    return maps.map((m) => Game.fromMap(m)).toList();
  }

  /// Returns recently played games ordered by last_played_at
  Future<List<Game>> getRecentGames({int limit = 5}) async {
    final db = await database;
    final maps = await db.query(
      'games',
      where: 'is_in_library = 1 AND last_played_at IS NOT NULL',
      orderBy: 'last_played_at DESC',
      limit: limit,
    );
    return maps.map((m) => Game.fromMap(m)).toList();
  }

  /// Returns all games in database (including removed ones)
  Future<List<Game>> getAllGames() async {
    final db = await database;
    final maps = await db.query('games', orderBy: 'title ASC');
    return maps.map((m) => Game.fromMap(m)).toList();
  }

  Future<Game?> getGameById(String id) async {
    final db = await database;
    final maps = await db.query('games', where: 'id = ?', whereArgs: [id], limit: 1);
    if (maps.isEmpty) return null;
    return Game.fromMap(maps.first);
  }

  Future<Game?> getGameByHash(String romHash) async {
    final db = await database;
    final maps = await db.query('games', where: 'rom_hash = ?', whereArgs: [romHash], limit: 1);
    if (maps.isEmpty) return null;
    return Game.fromMap(maps.first);
  }

  Future<Game?> getGameByRomPath(String romPath) async {
    final db = await database;
    final maps = await db.query('games', where: 'rom_path = ?', whereArgs: [romPath], limit: 1);
    if (maps.isEmpty) return null;
    return Game.fromMap(maps.first);
  }

  Future<List<Game>> getGamesInFolder(String folderUri) async {
    final db = await database;
    final maps = await db.query('games', where: 'folder_uri = ?', whereArgs: [folderUri]);
    return maps.map((m) => Game.fromMap(m)).toList();
  }

  Future<int> updateGame(Game game) async {
    final db = await database;
    return await db.update('games', game.toMap(), where: 'id = ?', whereArgs: [game.id]);
  }

  /// Option A: Remove game from Library without deleting save data
  Future<int> setGameInLibrary(String gameId, bool inLibrary) async {
    final db = await database;
    return await db.update(
      'games',
      {'is_in_library': inLibrary ? 1 : 0},
      where: 'id = ?',
      whereArgs: [gameId],
    );
  }

  /// Option B: Permanently delete game, save slots, and backups
  Future<int> deleteGamePermanent(String gameId) async {
    final db = await database;
    // Foreign keys cascade delete save_slots and save_backups
    return await db.delete('games', where: 'id = ?', whereArgs: [gameId]);
  }

  /// Alias for deleteGamePermanent
  Future<int> deleteGame(String gameId) => deleteGamePermanent(gameId);

  // ==================== SAVE SLOTS CRUD ====================

  /// Returns all 4 save slots for a game
  Future<List<SaveSlot>> getSaveSlotsForGame(String gameId) async {
    final db = await database;
    final maps = await db.query(
      'save_slots',
      where: 'game_id = ?',
      whereArgs: [gameId],
      orderBy: 'slot_number ASC',
    );
    return maps.map((m) => SaveSlot.fromMap(m)).toList();
  }

  /// Returns occupied slot counts for all games in a single batched query
  Future<Map<String, int>> getOccupiedSlotCounts() async {
    final db = await database;
    final rows = await db.rawQuery(
      'SELECT game_id, COUNT(*) AS cnt FROM save_slots WHERE is_occupied = 1 GROUP BY game_id',
    );
    final counts = <String, int>{};
    for (final row in rows) {
      final gameId = row['game_id'] as String?;
      final count = (row['cnt'] as num?)?.toInt() ?? 0;
      if (gameId != null) {
        counts[gameId] = count;
      }
    }
    return counts;
  }

  /// Gets a specific save slot for a game
  Future<SaveSlot?> getSaveSlot(String gameId, int slotNumber) async {
    final db = await database;
    final maps = await db.query(
      'save_slots',
      where: 'game_id = ? AND slot_number = ?',
      whereArgs: [gameId, slotNumber],
      limit: 1,
    );
    if (maps.isEmpty) return null;
    return SaveSlot.fromMap(maps.first);
  }

  Future<SaveSlot?> getSaveSlotById(String slotId) async {
    final db = await database;
    final maps = await db.query('save_slots', where: 'id = ?', whereArgs: [slotId], limit: 1);
    if (maps.isEmpty) return null;
    return SaveSlot.fromMap(maps.first);
  }

  Future<int> insertSaveSlot(SaveSlot slot) async {
    final db = await database;
    return await db.insert(
      'save_slots',
      slot.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<int> updateSaveSlot(SaveSlot slot) async {
    final db = await database;
    return await db.update(
      'save_slots',
      slot.toMap(),
      where: 'id = ?',
      whereArgs: [slot.id],
    );
  }

  Future<int> deleteSaveSlotById(String slotId) async {
    final db = await database;
    return await db.delete('save_slots', where: 'id = ?', whereArgs: [slotId]);
  }

  /// Resets a specific slot back to empty state without affecting other slots
  Future<int> resetSaveSlot(String gameId, int slotNumber) async {
    final db = await database;
    final game = await getGameById(gameId);
    final storage = AppStorageManager();
    final savePath = game != null
        ? storage.resolveInstanceSavePath(game, slotNumber)
        : storage.getSaveSlotFile(gameId, slotNumber).path;
    final nowStr = DateTime.now().toIso8601String();

    return await db.update(
      'save_slots',
      {
        'battery_save_path': savePath,
        'updated_at': nowStr,
        'playtime_seconds': 0,
        'is_occupied': 0,
      },
      where: 'game_id = ? AND slot_number = ?',
      whereArgs: [gameId, slotNumber],
    );
  }

  // ==================== SAVE BACKUPS CRUD ====================

  Future<int> insertSaveBackup(SaveBackup backup) async {
    final db = await database;
    return await db.insert('save_backups', backup.toMap());
  }

  Future<List<SaveBackup>> getBackupsForSlot(String slotId) async {
    final db = await database;
    final maps = await db.query(
      'save_backups',
      where: 'slot_id = ?',
      whereArgs: [slotId],
      orderBy: 'created_at DESC',
    );
    return maps.map((m) => SaveBackup.fromMap(m)).toList();
  }

  Future<int> deleteBackup(String id) async {
    final db = await database;
    return await db.delete('save_backups', where: 'id = ?', whereArgs: [id]);
  }

  // ==================== CHEATS CRUD ====================

  Future<int> insertCheat(CheatCode cheat) async {
    final db = await database;
    return await db.insert('cheats', cheat.toMap());
  }

  Future<List<CheatCode>> getCheatsForGame(String gameHash) async {
    final db = await database;
    final maps = await db.query(
      'cheats',
      where: 'game_hash = ?',
      whereArgs: [gameHash],
      orderBy: 'name ASC',
    );
    return maps.map((m) => CheatCode.fromMap(m)).toList();
  }

  Future<int> updateCheat(CheatCode cheat) async {
    final db = await database;
    return await db.update('cheats', cheat.toMap(), where: 'id = ?', whereArgs: [cheat.id]);
  }

  Future<int> deleteCheat(String id) async {
    final db = await database;
    return await db.delete('cheats', where: 'id = ?', whereArgs: [id]);
  }
}
