import 'dart:io';
import 'package:flutter/foundation.dart';
import '../data/database/app_database.dart';
import '../data/models/game.dart';
import '../data/models/save_backup.dart';
import '../data/models/save_slot.dart';
import '../data/storage/app_storage_manager.dart';
import 'backup_service.dart';
import 'save_manager_service.dart';

class SaveSlotService extends ChangeNotifier {
  static final SaveSlotService _instance = SaveSlotService._internal();
  factory SaveSlotService() => _instance;
  SaveSlotService._internal();

  final AppDatabase _db = AppDatabase();
  final AppStorageManager _storage = AppStorageManager();
  final BackupService _backupService = BackupService();
  final SaveManagerService _saveManager = SaveManagerService();

  /// Gets all 4 slots for a given game
  Future<List<SaveSlot>> getSlotsForGame(String gameId) async {
    return await _db.getSaveSlotsForGame(gameId);
  }

  /// Option A: Start New Game in a Slot
  /// Ensures an initialized empty/fresh environment, clears old save if present (with safety backup),
  /// and marks the slot occupied.
  Future<SaveSlot> startNewGame({
    required Game game,
    required int slotNumber,
  }) async {
    final slot = await _db.getSaveSlot(game.id, slotNumber);
    if (slot == null) throw StateError('Slot $slotNumber not found for game ${game.id}');

    final saveFile = File(slot.batterySavePath);

    // If slot previously had an active save, back it up safely
    if (slot.isOccupied && saveFile.existsSync() && saveFile.lengthSync() > 0) {
      await _backupService.createBackup(
        slotId: slot.id,
        backupType: BackupType.preImport,
      );
      await _storage.safeDeleteFile(saveFile);
    }

    // Write a clean zero-byte or fresh initialized save file
    final updatedSlot = slot.copyWith(
      isOccupied: true,
      playtimeSeconds: 0,
      updatedAt: DateTime.now(),
    );

    await _db.updateSaveSlot(updatedSlot);
    notifyListeners();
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

  /// Resets a slot back to empty state. Creates a safety backup first if occupied.
  Future<void> resetSlot({
    required String gameId,
    required int slotNumber,
  }) async {
    final slot = await _db.getSaveSlot(gameId, slotNumber);
    if (slot == null) return;

    final saveFile = File(slot.batterySavePath);
    if (slot.isOccupied && saveFile.existsSync() && saveFile.lengthSync() > 0) {
      await _backupService.createBackup(
        slotId: slot.id,
        backupType: BackupType.resetSafety,
      );
      await _storage.safeDeleteFile(saveFile);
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
