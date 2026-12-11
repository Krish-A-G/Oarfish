import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import '../data/database/app_database.dart';
import '../data/models/game.dart';
import '../data/models/save_slot.dart';
import '../data/storage/app_storage_manager.dart';
import '../data/storage/save_naming.dart';
import 'metadata_service.dart';
import 'rom_artwork_service.dart';
import 'saf_bridge.dart';
import 'settings_service.dart';

typedef FolderScanProgressCallback = void Function(
  int scannedCount,
  int totalCount,
  String currentFileName,
);

class FolderScanResult {
  final FolderAccessResult access;
  final List<Game> games;
  final int addedCount;
  final int updatedCount;
  final int skippedUnchangedCount;
  final int removedCount;
  final int discoveredSaveFilesCount;
  final Duration elapsed;

  const FolderScanResult({
    required this.access,
    required this.games,
    this.addedCount = 0,
    this.updatedCount = 0,
    this.skippedUnchangedCount = 0,
    this.removedCount = 0,
    this.discoveredSaveFilesCount = 0,
    this.elapsed = Duration.zero,
  });

  bool get isAccessible => access.isAccessible;
  String? get errorMessage => access.errorMessage;
}

class InstanceRefreshResult {
  final List<SaveSlot> instances;
  final int newlyDiscoveredCount;
  final int updatedCount;
  final List<String> ambiguousWarnings;

  const InstanceRefreshResult({
    required this.instances,
    required this.newlyDiscoveredCount,
    required this.updatedCount,
    this.ambiguousWarnings = const [],
  });
}

/// Manages folder-based ROM discovery, lightweight header-only metadata extraction,
/// zero-copy SAF/local artwork caching, and reconstruction/discovery of dynamic
/// `<RomStem> <N>I.<sav|dsv>` battery save instances alongside ROMs.
class RomFolderService {
  static final RomFolderService _instance = RomFolderService._internal();
  factory RomFolderService() => _instance;
  RomFolderService._internal();

  final AppDatabase _db = AppDatabase();
  final AppStorageManager _storage = AppStorageManager();
  final RomMetadataService _metadataService = RomMetadataService();
  final RomArtworkService _artworkService = RomArtworkService();
  final SettingsService _settings = SettingsService();
  final Uuid _uuid = const Uuid();

  /// Computes a deterministic, collision-resistant game ID scoped to
  /// (folderUri, relativePath) so:
  /// - Reinstalls or re-selecting the same folder reconstructs identical game IDs.
  /// - Duplicate ROM filenames in separate subfolders remain strictly isolated.
  static String computeGameId(String folderUri, String relativePath) {
    final normalizedRel = relativePath.replaceAll('\\', '/');
    final digest = sha256.convert(
      utf8.encode('oarfish_rom::$folderUri::$normalizedRel'),
    );
    return digest.toString();
  }

  /// Scans the selected ROM folder (SAF URI or local filesystem directory),
  /// discovers `.gba` and `.nds` files without loading whole ROMs into RAM,
  /// incrementally skips unchanged entries, and discovers any `<RomStem> <N>I.<ext>`
  /// save files located alongside each ROM.
  Future<FolderScanResult> scanLibrary({
    String? folderUri,
    bool? includeSubfolders,
    bool forceRescan = false,
    FolderScanProgressCallback? onProgress,
  }) async {
    final stopwatch = Stopwatch()..start();
    final targetUri = (folderUri ?? _settings.romFolderUri)?.trim() ?? '';
    final scanSubfolders = includeSubfolders ?? _settings.includeSubfolders;

    final access = await SafBridge.checkFolderAccess(targetUri);
    if (!access.isAccessible) {
      final existing = await _db.getLibraryGames();
      stopwatch.stop();
      return FolderScanResult(
        access: access,
        games: existing,
        elapsed: stopwatch.elapsed,
      );
    }

    final allEntries = await SafBridge.scanFolder(
      targetUri,
      includeSubfolders: scanSubfolders,
    );

    final romEntries = allEntries.where((e) => e.isRom).toList()
      ..sort((a, b) => a.relativePath.compareTo(b.relativePath));

    final nonRomByParent = <String, List<FolderFileEntry>>{};
    for (final entry in allEntries) {
      if (!entry.isRom) {
        nonRomByParent
            .putIfAbsent(entry.parentDocId, () => <FolderFileEntry>[])
            .add(entry);
      }
    }

    final existingGames = await _db.getAllGames();
    final existingById = {for (final g in existingGames) g.id: g};
    final existingByRomPath = {for (final g in existingGames) g.romPath: g};

    final seenGameIds = <String>{};
    int addedCount = 0;
    int updatedCount = 0;
    int skippedCount = 0;
    int discoveredSaves = 0;

    for (var i = 0; i < romEntries.length; i++) {
      final entry = romEntries[i];
      onProgress?.call(i + 1, romEntries.length, entry.displayName);

      final deterministicId = computeGameId(targetUri, entry.relativePath);
      final existing =
          existingById[deterministicId] ?? existingByRomPath[entry.docUri];
      final siblingFiles =
          nonRomByParent[entry.parentDocId] ?? const <FolderFileEntry>[];

      final isUnchanged = !forceRescan &&
          existing != null &&
          existing.id == deterministicId &&
          existing.folderUri == targetUri &&
          existing.romPath == entry.docUri &&
          existing.fileSize == entry.sizeBytes &&
          existing.lastModifiedMs == entry.lastModifiedMs &&
          existing.parentDocId == entry.parentDocId &&
          existing.romDisplayName == entry.displayName &&
          existing.artworkPath != null &&
          await File(existing.artworkPath!).exists();

      Game resolvedGame;
      if (isUnchanged) {
        resolvedGame = existing;
        if (!resolvedGame.isInLibrary) {
          resolvedGame = resolvedGame.copyWith(isInLibrary: true);
          await _db.updateGame(resolvedGame);
          updatedCount++;
        } else {
          skippedCount++;
        }
      } else {
        final meta = await _metadataService.parseFromReader(
          romDisplayName: entry.displayName,
          fileSize: entry.sizeBytes,
          readRange: (offset, length) =>
              SafBridge.readRange(entry.docUri, offset, length),
        );

        await _storage.ensureGameDirectories(deterministicId);
        final now = DateTime.now();

        final draftGame = Game(
          id: deterministicId,
          title: meta.title,
          platform: meta.platform,
          romPath: entry.docUri,
          romHash: meta.sha256Hash,
          gameCode: meta.gameCode,
          fileSize: meta.fileSize,
          createdAt: existing?.createdAt ?? now,
          lastPlayedAt: existing?.lastPlayedAt,
          isInLibrary: true,
          artworkPath: existing?.artworkPath,
          romDisplayName: entry.displayName,
          folderUri: targetUri,
          parentDocId: entry.parentDocId,
          relativePath: entry.relativePath,
          lastModifiedMs: entry.lastModifiedMs,
        );

        final artworkPath = await _artworkService.ensureArtworkForGame(
          draftGame,
          readRange: (offset, length) =>
              SafBridge.readRange(entry.docUri, offset, length),
        );

        resolvedGame = draftGame.copyWith(
          artworkPath: artworkPath ?? existing?.artworkPath,
        );

        if (existing == null) {
          await _db.insertGame(resolvedGame);
          addedCount++;
        } else {
          await _db.updateGame(resolvedGame);
          updatedCount++;
        }
      }

      seenGameIds.add(resolvedGame.id);

      final syncStats = await _syncInstancesWithSiblings(
        resolvedGame,
        siblingFiles,
        createDefaultIfEmpty: true,
      );
      discoveredSaves += syncStats.newlyDiscoveredCount;
    }

    // Hide games that are no longer present in the selected ROM folder or
    // came from another folder, preserving their metadata/settings if restored later.
    int removedCount = 0;
    for (final game in existingGames) {
      if (game.isInLibrary && !seenGameIds.contains(game.id)) {
        await _db.setGameInLibrary(game.id, false);
        removedCount++;
      }
    }

    final libraryGames = await _db.getLibraryGames();
    stopwatch.stop();
    return FolderScanResult(
      access: access,
      games: libraryGames,
      addedCount: addedCount,
      updatedCount: updatedCount,
      skippedUnchangedCount: skippedCount,
      removedCount: removedCount,
      discoveredSaveFilesCount: discoveredSaves,
      elapsed: stopwatch.elapsed,
    );
  }

  /// Scans ONLY the directory containing [game]'s ROM file to discover newly added,
  /// externally placed, or deleted `<RomStem> <N>I.<ext>` battery save files.
  /// Preserves all existing instance numbers (never renumbers) and never overwrites
  /// or copies saves across instances.
  Future<InstanceRefreshResult> refreshInstancesForGame(Game game) async {
    final parentId = game.parentDocId?.isNotEmpty == true
        ? game.parentDocId!
        : (game.isSafUri ? '' : p.dirname(game.romPath));
    final folderUri = game.folderUri?.isNotEmpty == true
        ? game.folderUri!
        : (game.isSafUri ? '' : p.dirname(game.romPath));

    if (parentId.isEmpty || folderUri.isEmpty) {
      final current = await _db.getSaveSlotsForGame(game.id);
      return InstanceRefreshResult(
        instances: current,
        newlyDiscoveredCount: 0,
        updatedCount: 0,
      );
    }

    final siblingFiles = await SafBridge.scanSaveFilesInParent(
      folderUri: folderUri,
      parentDocId: parentId,
    );

    return _syncInstancesWithSiblings(
      game,
      siblingFiles,
      createDefaultIfEmpty: true,
    );
  }

  Future<InstanceRefreshResult> _syncInstancesWithSiblings(
    Game game,
    List<FolderFileEntry> siblingFiles, {
    bool createDefaultIfEmpty = true,
  }) async {
    final preferredExt = RomSaveNaming.preferredSaveExtension(game.platform);
    final matchedByNumber = <int, ({FolderFileEntry entry, String ext})>{};
    final candidatesByNumber = <int, List<FolderFileEntry>>{};

    for (final file in siblingFiles) {
      final parsed = RomSaveNaming.parseInstanceSaveFileName(
        romFilename: game.effectiveRomFileName,
        candidateFilename: file.displayName,
        platform: game.platform,
      );
      if (parsed == null) continue;

      candidatesByNumber.putIfAbsent(parsed.instanceNumber, () => []).add(file);

      final existingMatch = matchedByNumber[parsed.instanceNumber];
      if (existingMatch == null ||
          (existingMatch.ext != preferredExt && parsed.extension == preferredExt)) {
        matchedByNumber[parsed.instanceNumber] =
            (entry: file, ext: parsed.extension);
      }
    }

    final ambiguousWarnings = <String>[];
    for (final entry in candidatesByNumber.entries) {
      if (entry.value.length > 1) {
        final chosen = matchedByNumber[entry.key]?.entry.displayName ?? '';
        final names = entry.value.map((e) => e.displayName).join(', ');
        ambiguousWarnings.add(
          'Instance ${entry.key} has multiple save files ($names). Selected "$chosen".',
        );
      }
    }

    var currentSlots = await _db.getSaveSlotsForGame(game.id);
    final byNumber = {for (final s in currentSlots) s.slotNumber: s};
    int newlyDiscovered = 0;
    int updated = 0;

    // 1. Add any externally discovered `<RomStem> <N>I.<ext>` files not yet tracked in DB.
    final discoveredNumbers = matchedByNumber.keys.toList()..sort();
    for (final instanceNum in discoveredNumbers) {
      final match = matchedByNumber[instanceNum]!;
      final resolvedPath = _storage.resolveInstanceSavePath(
        game,
        instanceNum,
        overrideExtension: match.ext,
      );
      final hasBytes = match.entry.sizeBytes > 0;
      final timestamp = match.entry.lastModifiedMs > 0
          ? DateTime.fromMillisecondsSinceEpoch(match.entry.lastModifiedMs)
          : DateTime.now();
      final existingSlot = byNumber[instanceNum];

      if (existingSlot == null) {
        final slot = SaveSlot(
          id: _uuid.v4(),
          gameId: game.id,
          slotNumber: instanceNum,
          batterySavePath: resolvedPath,
          createdAt: timestamp,
          updatedAt: timestamp,
          isOccupied: hasBytes,
        );
        await _db.insertSaveSlot(slot);
        byNumber[instanceNum] = slot;
        currentSlots = [...currentSlots, slot];
        newlyDiscovered++;
      } else {
        final needsPathFix = existingSlot.batterySavePath != resolvedPath;
        final needsOccFix = existingSlot.isOccupied != hasBytes;
        if (needsPathFix || needsOccFix) {
          final updatedSlot = existingSlot.copyWith(
            batterySavePath: resolvedPath,
            isOccupied: hasBytes,
            updatedAt: timestamp,
          );
          await _db.updateSaveSlot(updatedSlot);
          byNumber[instanceNum] = updatedSlot;
          updated++;
        }
      }
    }

    // 2. Refresh occupancy for existing DB instances whose save file was deleted externally.
    for (final slot in currentSlots) {
      if (!matchedByNumber.containsKey(slot.slotNumber) && slot.isOccupied) {
        final actuallyExists =
            await SafBridge.saveExistsAndNonEmpty(slot.batterySavePath);
        if (!actuallyExists) {
          await _db.updateSaveSlot(
            slot.copyWith(isOccupied: false, updatedAt: DateTime.now()),
          );
          updated++;
        }
      } else if (!matchedByNumber.containsKey(slot.slotNumber)) {
        final existingAlreadyPresent =
            await SafBridge.saveExistsAndNonEmpty(slot.batterySavePath);
        if (!existingAlreadyPresent) {
          final canonicalPath =
              _storage.resolveInstanceSavePath(game, slot.slotNumber);
          if (slot.batterySavePath != canonicalPath) {
            final existsAtCanonical =
                await SafBridge.saveExistsAndNonEmpty(canonicalPath);
            await _db.updateSaveSlot(
              slot.copyWith(
                batterySavePath: canonicalPath,
                isOccupied: existsAtCanonical,
                updatedAt: DateTime.now(),
              ),
            );
            updated++;
          }
        }
      }
    }

    // 3. Ensure every game starts with Instance 1 if none exist yet.
    var finalSlots = await _db.getSaveSlotsForGame(game.id);
    if (finalSlots.isEmpty && createDefaultIfEmpty) {
      final path = _storage.resolveInstanceSavePath(game, 1);
      final exists = await SafBridge.saveExistsAndNonEmpty(path);
      final now = DateTime.now();
      final initialSlot = SaveSlot(
        id: _uuid.v4(),
        gameId: game.id,
        slotNumber: 1,
        batterySavePath: path,
        createdAt: now,
        updatedAt: now,
        isOccupied: exists,
      );
      await _db.insertSaveSlot(initialSlot);
      finalSlots = [initialSlot];
      newlyDiscovered++;
    }

    return InstanceRefreshResult(
      instances: finalSlots,
      newlyDiscoveredCount: max(0, newlyDiscovered),
      updatedCount: updated,
      ambiguousWarnings: ambiguousWarnings,
    );
  }
}
