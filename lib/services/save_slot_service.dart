import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import '../data/database/app_database.dart';
import '../data/models/game.dart';
import '../data/models/save_backup.dart';
import '../data/models/save_slot.dart';
import '../data/storage/app_storage_manager.dart';
import 'backup_service.dart';
import 'saf_bridge.dart';
import 'save_manager_service.dart';

class SaveSlotService extends ChangeNotifier {
  static final SaveSlotService _instance = SaveSlotService._internal();
  factory SaveSlotService() => _instance;
  SaveSlotService._internal();

  final AppDatabase _db = AppDatabase();
  final AppStorageManager _storage = AppStorageManager();
  final BackupService _backupService = BackupService();
  final SaveManagerService _saveManager = SaveManagerService();
  final Uuid _uuid = const Uuid();

  /// Gets all dynamic instances for a given game ordered by instance number.
  Future<List<SaveSlot>> getSlotsForGame(String gameId) async {
    return await _db.getSaveSlotsForGame(gameId);
  }

  /// Creates a new save instance with a stable, permanently increasing instance number
  /// (`maxExisting + 1`, or `1` if none exist) mapped to `<RomStem> <N>I.<sav|dsv>`.
  /// Never renumbers existing instances and never copies another instance's save data.
  Future<SaveSlot> addInstance(Game game) async {
    final existing = await _db.getSaveSlotsForGame(game.id);
    var nextNumber = existing.isEmpty
        ? 1
        : existing.map((s) => s.slotNumber).reduce(max) + 1;

    // Never collide with an existing untracked file on disk if user added one manually.
    var resolvedPath = _storage.resolveInstanceSavePath(game, nextNumber);
    while (await SafBridge.saveExistsAndNonEmpty(resolvedPath)) {
      nextNumber++;
      resolvedPath = _storage.resolveInstanceSavePath(game, nextNumber);
    }

    final now = DateTime.now();
    final slot = SaveSlot(
      id: _uuid.v4(),
      gameId: game.id,
      slotNumber: nextNumber,
      batterySavePath: resolvedPath,
      createdAt: now,
      updatedAt: now,
      isOccupied: false,
    );

    await _db.insertSaveSlot(slot);
    notifyListeners();
    return slot;
  }

  /// Touches [instanceNumber]'s `updatedAt` timestamp so it becomes the active/latest instance.
  Future<void> setActiveInstance(String gameId, int instanceNumber) async {
    final slot = await _db.getSaveSlot(gameId, instanceNumber);
    if (slot == null) return;
    await _db.updateSaveSlot(slot.copyWith(updatedAt: DateTime.now()));
    notifyListeners();
  }

  /// Permanently deletes an instance record (and optionally its alongside `.sav`/`.dsv` file)
  /// without renumbering any remaining instances.
  Future<void> deleteInstance({
    required Game game,
    required int instanceNumber,
    bool deleteSaveFile = true,
  }) async {
    final slot = await _db.getSaveSlot(game.id, instanceNumber);
    if (slot == null) return;

    if (deleteSaveFile) {
      if (await SafBridge.saveExistsAndNonEmpty(slot.batterySavePath)) {
        try {
          await _backupService.createBackup(
            slotId: slot.id,
            backupType: BackupType.resetSafety,
          );
        } catch (_) {}
      }
      final delRes = await SafBridge.deleteSaveFile(slot.batterySavePath);
      if (!delRes.ok) {
        throw FileSystemException(
          delRes.error ?? 'Failed to delete save file ${slot.saveFileDisplayName}',
          slot.batterySavePath,
        );
      }
    }

    final coreDir = _storage.getIsolatedSaveDir(game.id, instanceNumber);
    if (await coreDir.exists()) {
      await coreDir.delete(recursive: true);
    }

    await _db.deleteSaveSlotById(slot.id);
    notifyListeners();
  }

  /// Starts a fresh playthrough in an empty instance.
  /// Never silently deletes an existing non-empty save unless [overwriteExisting] is true.
  Future<SaveSlot> startNewGame({
    required Game game,
    required int slotNumber,
    bool overwriteExisting = false,
  }) async {
    final slot = await _db.getSaveSlot(game.id, slotNumber);
    if (slot == null) throw StateError('Instance $slotNumber not found for game ${game.id}');

    // Never silently destroy an externally placed/existing save on disk!
    if (await SafBridge.saveExistsAndNonEmpty(slot.batterySavePath)) {
      if (!overwriteExisting) {
        await _db.updateSaveSlot(slot.copyWith(isOccupied: true, updatedAt: DateTime.now()));
        notifyListeners();
        throw StateError(
          'Existing save file found (${slot.saveFileDisplayName}). Use Continue to load your save.',
        );
      }
      await _backupService.createBackup(
        slotId: slot.id,
        backupType: BackupType.preImport,
      );
      final delRes = await SafBridge.deleteSaveFile(slot.batterySavePath);
      if (!delRes.ok) {
        throw FileSystemException(
          delRes.error ?? 'Unable to clear previous save file ${slot.saveFileDisplayName}',
          slot.batterySavePath,
        );
      }
    }

    final coreDir = _storage.getIsolatedSaveDir(game.id, slotNumber);
    if (await coreDir.exists()) {
      await coreDir.delete(recursive: true);
    }

    final updatedSlot = slot.copyWith(
      isOccupied: false,
      playtimeSeconds: 0,
      updatedAt: DateTime.now(),
    );

    await _db.updateSaveSlot(updatedSlot);
    await setActiveInstance(game.id, slotNumber);
    return updatedSlot;
  }

  /// Option B: Import Existing Save into a Slot
  /// Validates .sav, takes safety backup if occupied, atomically copies to slot save path.
  Future<SaveSlot> importSave({
    required Game game,
    required int slotNumber,
    required File saveFile,
  }) async {
    await _saveManager.importSaveIntoSlot(
      gameId: game.id,
      slotNumber: slotNumber,
      sourceSaveFile: saveFile,
      platform: game.platform,
    );

    final updatedSlot = await _db.getSaveSlot(game.id, slotNumber);
    notifyListeners();
    return updatedSlot!;
  }

  /// Exports slot save to external path
  Future<File> exportSave({
    required SaveSlot slot,
    required String destinationFilePath,
  }) async {
    return await _saveManager.exportSave(
      savePath: slot.batterySavePath,
      destinationFilePath: destinationFilePath,
    );
  }

  /// Resets an instance back to empty state. Creates a safety backup first if occupied.
  Future<void> resetSlot({
    required String gameId,
    required int slotNumber,
  }) async {
    final slot = await _db.getSaveSlot(gameId, slotNumber);
    if (slot == null) return;

    if (await SafBridge.saveExistsAndNonEmpty(slot.batterySavePath)) {
      await _backupService.createBackup(
        slotId: slot.id,
        backupType: BackupType.resetSafety,
      );
      final delRes = await SafBridge.deleteSaveFile(slot.batterySavePath);
      if (!delRes.ok) {
        throw FileSystemException(
          delRes.error ?? 'Failed to delete save file for Instance $slotNumber',
          slot.batterySavePath,
        );
      }
    }

    final coreDir = _storage.getIsolatedSaveDir(gameId, slotNumber);
    if (await coreDir.exists()) {
      await coreDir.delete(recursive: true);
    }

    await _db.resetSaveSlot(gameId, slotNumber);
    notifyListeners();
  }

  /// Records playtime increment for a slot and game
  Future<void> recordPlaytime({
    required String gameId,
    required int slotNumber,
    required int additionalSeconds,
  }) async {
    final slot = await _db.getSaveSlot(gameId, slotNumber);
    if (slot == null) return;

    final updated = slot.copyWith(
      playtimeSeconds: slot.playtimeSeconds + additionalSeconds,
      updatedAt: DateTime.now(),
    );
    await _db.updateSaveSlot(updated);

    final game = await _db.getGameById(gameId);
    if (game != null) {
      await _db.updateGame(game.copyWith(lastPlayedAt: DateTime.now()));
    }

    notifyListeners();
  }
}
