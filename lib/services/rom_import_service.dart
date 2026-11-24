import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import '../core/constants/app_constants.dart';
import '../data/database/app_database.dart';
import '../data/models/game.dart';
import '../data/storage/app_storage_manager.dart';
import 'metadata_service.dart';

enum RomImportStage {
  validatingFile,
  parsingMetadata,
  preparingStorage,
  seedingSlots,
  complete,
}

typedef RomImportProgressCallback = void Function(RomImportStage stage, String statusText);

class RomImportService {
  static final RomImportService _instance = RomImportService._internal();
  factory RomImportService() => _instance;
  RomImportService._internal();

  final AppStorageManager _storage = AppStorageManager();
  final AppDatabase _db = AppDatabase();
  final RomMetadataService _metadataService = RomMetadataService();
  final Uuid _uuid = const Uuid();

  /// Imports a ROM from external file into isolated application library.
  /// Deduplicates by SHA-256 hash. If previously removed, restores to library.
  Future<Game> importRom(
    File sourceFile, {
    RomImportProgressCallback? onProgress,
  }) async {
    onProgress?.call(RomImportStage.validatingFile, 'Validating ROM file integrity...');
    if (!await sourceFile.exists()) {
      throw FileSystemException('Source ROM file does not exist', sourceFile.path);
    }

    final ext = p.extension(sourceFile.path).toLowerCase();
    if (!AppConstants.supportedRomExtensions.contains(ext)) {
      throw ArgumentError(
        'Unsupported file extension ($ext). Expected .gba or .nds',
      );
    }

    // 1. Extract metadata and compute SHA-256
    onProgress?.call(RomImportStage.parsingMetadata, 'Extracting metadata & computing SHA-256 hash...');
    final meta = await _metadataService.parseRom(sourceFile);

    // 2. Check if this exact ROM is already in the database
    final existingGame = await _db.getGameByHash(meta.sha256Hash);
    if (existingGame != null) {
      final existingFile = File(existingGame.romPath);
      if (await existingFile.exists()) {
        // If it was removed from library, restore it
        if (!existingGame.isInLibrary) {
          await _db.setGameInLibrary(existingGame.id, true);
          onProgress?.call(RomImportStage.complete, 'Restored to Library!');
          return existingGame.copyWith(isInLibrary: true);
        }
        onProgress?.call(RomImportStage.complete, 'Already in Library!');
        return existingGame;
      }
    }

    // 3. New game: generate game ID and ensure directories
    onProgress?.call(RomImportStage.preparingStorage, 'Copying ROM to isolated storage...');
    final gameId = existingGame?.id ?? _uuid.v4();
    await _storage.ensureGameDirectories(gameId);

    // Copy ROM atomically into app isolated storage: games/<gameId>/rom/game.<ext>
    final targetFile = _storage.getGameRomFile(gameId, ext);
    await _storage.atomicCopyFile(sourceFile, targetFile);

    // 4. Create and persist Game record (insertGame also auto-seeds the 4 save_slots)
    onProgress?.call(RomImportStage.seedingSlots, 'Initializing 4 independent save instances...');
    final game = Game(
      id: gameId,
      title: meta.title,
      romPath: targetFile.path,
      platform: meta.platform,
      romHash: meta.sha256Hash,
      gameCode: meta.gameCode,
      artworkPath: null,
      fileSize: meta.fileSize,
      createdAt: DateTime.now(),
      lastPlayedAt: null,
      isInLibrary: true,
    );

    await _db.insertGame(game);
    onProgress?.call(RomImportStage.complete, 'Import Complete!');
    return game;
  }
}
