import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import '../core/constants/app_constants.dart';
import '../data/database/app_database.dart';
import '../data/models/game.dart';
import '../data/storage/app_storage_manager.dart';
import 'metadata_service.dart';
import 'rom_artwork_service.dart';

enum RomImportStage {
  validatingFile,
  parsingMetadata,
  preparingStorage,
  seedingSlots,
  complete,
}

typedef RomImportProgressCallback = void Function(
  RomImportStage stage,
  String statusText,
  double? progress,
);

class RomImportService {
  static final RomImportService _instance = RomImportService._internal();
  factory RomImportService() => _instance;
  RomImportService._internal();

  final AppStorageManager _storage = AppStorageManager();
  final AppDatabase _db = AppDatabase();
  final RomMetadataService _metadataService = RomMetadataService();
  final RomArtworkService _artworkService = RomArtworkService();
  final Uuid _uuid = const Uuid();

  /// Imports a ROM from external file into isolated application library.
  /// Uses streaming chunked hashing and copying to keep peak RAM under 2 MB.
  /// Deduplicates by SHA-256 hash. If previously removed, restores to library.
  Future<Game> importRom(
    File sourceFile, {
    RomImportProgressCallback? onProgress,
  }) async {
    onProgress?.call(RomImportStage.validatingFile, 'Validating ROM file integrity...', null);
    if (!await sourceFile.exists()) {
      throw FileSystemException('Source ROM file does not exist', sourceFile.path);
    }

    final ext = p.extension(sourceFile.path).toLowerCase();
    if (!AppConstants.supportedRomExtensions.contains(ext)) {
      throw ArgumentError(
        'Unsupported file extension ($ext). Expected .gba or .nds',
      );
    }

    // 1. Extract metadata and stream-compute SHA-256 (0% -> 45% progress)
    onProgress?.call(RomImportStage.parsingMetadata, 'Computing SHA-256 & parsing ROM header...', 0.02);
    final meta = await _metadataService.parseRom(
      sourceFile,
      onHashProgress: (done, total) {
        if (total > 0) {
          onProgress?.call(
            RomImportStage.parsingMetadata,
            'Verifying ROM checksum...',
            (done / total) * 0.45,
          );
        }
      },
    );

    // 2. Check if this exact ROM is already in the database
    final existingGame = await _db.getGameByHash(meta.sha256Hash);
    if (existingGame != null) {
      final existingFile = File(existingGame.romPath);
      if (await existingFile.exists()) {
        final ensuredArtPath = await _artworkService.ensureArtworkForGame(existingGame);
        var restored = existingGame;
        if (ensuredArtPath != null && ensuredArtPath != existingGame.artworkPath) {
          restored = restored.copyWith(artworkPath: ensuredArtPath);
          await _db.updateGame(restored);
        }
        if (!restored.isInLibrary) {
          await _db.setGameInLibrary(restored.id, true);
          restored = restored.copyWith(isInLibrary: true);
        }
        onProgress?.call(RomImportStage.complete, 'Added to Library', 1.0);
        return restored;
      }
    }

    // 3. New game: generate game ID and ensure directories
    onProgress?.call(RomImportStage.preparingStorage, 'Copying ROM to isolated storage...', 0.48);
    final gameId = existingGame?.id ?? _uuid.v4();
    await _storage.ensureGameDirectories(gameId);

    // Stream-copy ROM atomically into app isolated storage: games/<gameId>/rom/game.<ext>
    final targetFile = _storage.getGameRomFile(gameId, ext);
    await _storage.atomicCopyFile(
      sourceFile,
      targetFile,
      onProgress: (copied, total) {
        if (total > 0) {
          onProgress?.call(
            RomImportStage.preparingStorage,
            'Copying ROM to storage...',
            0.48 + (copied / total) * 0.42,
          );
        }
      },
    );

    // 4. Generate offline artwork & persist Game record + 4 save slots
    onProgress?.call(RomImportStage.seedingSlots, 'Preparing artwork & save slots...', 0.92);
    var game = Game(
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

    final artPath = await _artworkService.ensureArtworkForGame(game);
    if (artPath != null) {
      game = game.copyWith(artworkPath: artPath);
    }

    await _db.insertGame(game);
    onProgress?.call(RomImportStage.complete, 'Registered in Library', 1.0);
    return game;
  }
}
