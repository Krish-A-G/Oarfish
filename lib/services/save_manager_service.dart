import 'dart:io';
import 'dart:typed_data';
import '../data/database/app_database.dart';
import '../data/models/platform_type.dart';
import '../data/models/save_backup.dart';
import '../data/storage/app_storage_manager.dart';
import 'backup_service.dart';

class SaveValidationResult {
  final bool isValid;
  final String? errorMessage;
  final int byteLength;

  const SaveValidationResult({
    required this.isValid,
    this.errorMessage,
    required this.byteLength,
  });
}

class SaveManagerService {
  static final SaveManagerService _instance = SaveManagerService._internal();
  factory SaveManagerService() => _instance;
  SaveManagerService._internal();

  final AppStorageManager _storage = AppStorageManager();
  final BackupService _backupService = BackupService();
  final AppDatabase _db = AppDatabase();

  /// Inspects and validates a standard .sav battery save file for GBA or NDS
  Future<SaveValidationResult> validateSaveFile(File saveFile, PlatformType platform) async {
    if (!await saveFile.exists()) {
      return const SaveValidationResult(
        isValid: false,
        errorMessage: 'Save file does not exist on disk.',
        byteLength: 0,
      );
    }

    final length = await saveFile.length();
    if (length == 0) {
      return const SaveValidationResult(
        isValid: false,
        errorMessage: 'Save file is empty (0 bytes).',
        byteLength: 0,
      );
    }

    if (platform == PlatformType.gba) {
      // Standard Pokemon GBA save size is 128KB (131,072 bytes)
      const validSizes = [512, 8192, 32768, 65536, 131072];
      if (!validSizes.contains(length)) {
        return SaveValidationResult(
          isValid: false,
          errorMessage: 'Invalid GBA save size ($length bytes). Standard Pokemon GBA saves are exactly 128KB (131,072 bytes).',
          byteLength: length,
        );
      }
      return SaveValidationResult(
        isValid: true,
        byteLength: length,
      );
    } else {
      // Standard Pokemon NDS save size is 512KB (524,288 bytes)
      // DeSmuME / Lemuroid .dsv saves include a 32-byte footer (524,320 bytes)
      const validNdsSizes = [
        512, 8192, 65536, 131072, 262144, 524288, 1048576,
        524320, // 512KB + 32-byte DeSmuME/Lemuroid footer
      ];
      if (!validNdsSizes.contains(length) && (length % 512 != 0)) {
        return SaveValidationResult(
          isValid: false,
          errorMessage: 'Unrecognized NDS save size ($length bytes). Standard Pokemon NDS saves are 512KB (524,288 bytes).',
          byteLength: length,
        );
      }

      return SaveValidationResult(
        isValid: true,
        byteLength: length,
      );
    }
  }

  /// Imports an external .sav file into a game's save slot with safety backup
  Future<bool> importSaveIntoSlot({
    required String gameId,
    required int slotNumber,
    required File sourceSaveFile,
    required PlatformType platform,
  }) async {
    // 1. Validate
    final validation = await validateSaveFile(sourceSaveFile, platform);
    if (!validation.isValid) {
      throw ArgumentError(validation.errorMessage ?? 'Invalid save file');
    }

    final slot = await _db.getSaveSlot(gameId, slotNumber);
    if (slot == null) {
      throw StateError('Slot $slotNumber for game $gameId not found');
    }

    final currentSaveFile = File(slot.batterySavePath);

    // 2. Pre-import backup of existing save if occupied
    if (slot.isOccupied && await currentSaveFile.exists() && await currentSaveFile.length() > 0) {
      await _backupService.createBackup(
        slotId: slot.id,
        backupType: BackupType.preImport,
      );
    }

    // 3. Atomically copy save file to slot location (stripping DeSmuME footer if present)
    if (platform == PlatformType.nds) {
      final bytes = await sourceSaveFile.readAsBytes();
      final hasFooter = hasDesmumeFooter(bytes);
      if (hasFooter && bytes.length >= 32) {
        // Strip the 32-byte DeSmuME footer to convert .dsv to raw 524,288-byte (.sav)
        final strippedBytes = bytes.sublist(0, bytes.length - 32);
        await _storage.atomicWriteBytes(currentSaveFile, strippedBytes);
      } else {
        await _storage.atomicCopyFile(sourceSaveFile, currentSaveFile);
      }
    } else {
      await _storage.atomicCopyFile(sourceSaveFile, currentSaveFile);
    }

    // 4. Update database slot record
    await _db.updateSaveSlot(slot.copyWith(
      isOccupied: true,
      updatedAt: DateTime.now(),
    ));

    return true;
  }

  /// Flushes in-memory battery save bytes directly from emulator to disk atomically
  Future<void> flushBatterySave({
    required String savePath,
    required Uint8List saveBytes,
  }) async {
    final saveFile = File(savePath);
    await _storage.atomicWriteBytes(saveFile, saveBytes);
  }

  /// Exports current slot save to an external destination file
  Future<File> exportSave({
    required String savePath,
    required String destinationFilePath,
  }) async {
    final currentSaveFile = File(savePath);
    if (!await currentSaveFile.exists()) {
      throw FileSystemException('No save file exists at $savePath to export');
    }

    final destFile = File(destinationFilePath);
    return await _storage.atomicCopyFile(currentSaveFile, destFile);
  }

  /// Checks if save bytes contain DeSmuME / Lemuroid metadata footer
  bool hasDesmumeFooter(List<int> bytes) {
    if (bytes.length < 32) return false;
    if (bytes.length == 524320) return true;
    // DeSmuME footer ends with ASCII "|-DESMUME SAVE-|" in the final 16 bytes:
    // 0x7C, 0x2D, 0x44, 0x45, 0x53, 0x4D, 0x55, 0x4D, 0x45, 0x20, 0x53, 0x41, 0x56, 0x45, 0x2D, 0x7C
    const magic = [0x7C, 0x2D, 0x44, 0x45, 0x53, 0x4D, 0x55, 0x4D, 0x45, 0x20, 0x53, 0x41, 0x56, 0x45, 0x2D, 0x7C];
    if (bytes.length < magic.length) return false;
    final offset = bytes.length - magic.length;
    for (int i = 0; i < magic.length; i++) {
      if (bytes[offset + i] != magic[i]) return false;
    }
    return true;
  }
}
