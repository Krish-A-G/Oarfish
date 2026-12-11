import 'dart:io';
import 'package:flutter/foundation.dart';
import '../data/database/app_database.dart';
import '../data/models/platform_type.dart';
import '../data/models/save_backup.dart';
import '../data/storage/app_storage_manager.dart';
import 'backup_service.dart';
import 'emulator_service.dart';
import 'saf_bridge.dart';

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

  /// Inspects and validates a standard .sav/.dsv battery save file for GBA or NDS
  Future<SaveValidationResult> validateSaveFile(File saveFile, PlatformType platform) async {
    if (!await saveFile.exists()) {
      return const SaveValidationResult(
        isValid: false,
        errorMessage: 'Save file does not exist on disk.',
        byteLength: 0,
      );
    }

    final length = await saveFile.length();
    return validateSaveLength(length, platform);
  }

  /// Inspects and validates raw battery save bytes for GBA or NDS.
  SaveValidationResult validateSaveBytes(List<int> bytes, PlatformType platform) {
    return validateSaveLength(bytes.length, platform);
  }

  SaveValidationResult validateSaveLength(int length, PlatformType platform) {
    if (length == 0) {
      return const SaveValidationResult(
        isValid: false,
        errorMessage: 'Save file is empty (0 bytes).',
        byteLength: 0,
      );
    }

    if (platform == PlatformType.gba) {
      // Standard GBA save sizes (SRAM/EEPROM/Flash64K/Flash128K), plus optional 16-byte RTC state footer
      const validSizes = [
        512, 528,
        8192, 8208,
        32768, 32784,
        65536, 65552,
        131072, 131088,
      ];
      if (!validSizes.contains(length)) {
        return SaveValidationResult(
          isValid: false,
          errorMessage:
              'Invalid GBA save size ($length bytes). Standard Pokemon GBA saves are 128KB (131,072 bytes).',
          byteLength: length,
        );
      }
      return SaveValidationResult(
        isValid: true,
        byteLength: length,
      );
    } else {
      // Standard Pokemon NDS save size is 512KB (524,288 bytes)
      // DeSmuME / Lemuroid .dsv saves may include a 32-byte or 512-byte footer.
      const validNdsSizes = [
        512, 8192, 65536, 131072, 262144, 524288, 1048576,
        524320, // 512KB + 32-byte DeSmuME/Lemuroid footer
        524800, // 512KB + 512-byte DeSmuME footer
      ];
      if (!validNdsSizes.contains(length) && (length % 512 != 0)) {
        return SaveValidationResult(
          isValid: false,
          errorMessage:
              'Unrecognized NDS save size ($length bytes). Standard Pokemon NDS saves are 512KB (524,288 bytes).',
          byteLength: length,
        );
      }

      return SaveValidationResult(
        isValid: true,
        byteLength: length,
      );
    }
  }

  /// Imports an external .sav or .dsv file into a game's save instance with safety backup.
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
      throw StateError('Instance $slotNumber for game $gameId not found');
    }

    if (EmulatorService().isSlotRunning(gameId, slotNumber)) {
      throw StateError(
        'Cannot overwrite Instance $slotNumber while it is running. Exit the game first.',
      );
    }

    final game = await _db.getGameById(gameId);
    final authoritativePath = game != null
        ? _storage.resolveInstanceSavePath(game, slotNumber)
        : slot.batterySavePath;

    // 2. Pre-import backup of existing save if occupied
    if (await SafBridge.saveExistsAndNonEmpty(authoritativePath)) {
      await _backupService.createBackup(
        slotId: slot.id,
        backupType: BackupType.preImport,
      );
    }

    // 3. Read source bytes, normalize format footers (DeSmuME 32B/512B or GBA 16B RTC),
    //    then write atomically directly alongside the ROM in the selected folder.
    var bytes = await sourceSaveFile.readAsBytes();
    if (platform == PlatformType.nds) {
      bytes = stripDesmumeFooter(bytes);
    } else {
      bytes = stripOptionalGbaRtcFooter(bytes);
    }

    final writeRes = await SafBridge.writeSaveBytesAtomic(authoritativePath, bytes);
    if (!writeRes.ok) {
      throw FileSystemException(
        writeRes.error ?? 'Failed to write imported save to $authoritativePath',
        authoritativePath,
      );
    }

    // 4. Read back destination and verify byte-for-byte integrity before claiming success
    final verified = await SafBridge.readSaveBytes(authoritativePath);
    if (verified == null || verified.length != bytes.length || !listEquals(verified, bytes)) {
      throw FileSystemException(
        'Save write verification failed at $authoritativePath (byte mismatch after write).',
        authoritativePath,
      );
    }

    debugPrint(
      '[Oarfish Import] Verified import: gameId=$gameId instance=$slotNumber dest=$authoritativePath bytes=${verified.length}',
    );

    // 5. Clear stale core scratch dir and update authoritative database instance record
    final coreDir = _storage.getIsolatedSaveDir(gameId, slotNumber);
    if (await coreDir.exists()) {
      await coreDir.delete(recursive: true);
    }

    await _db.updateSaveSlot(slot.copyWith(
      batterySavePath: authoritativePath,
      isOccupied: true,
      updatedAt: DateTime.now(),
    ));

    return true;
  }

  /// Flushes in-memory battery save bytes directly from emulator to disk atomically.
  Future<void> flushBatterySave({
    required String savePath,
    required Uint8List saveBytes,
  }) async {
    final writeRes = await SafBridge.writeSaveBytesAtomic(savePath, saveBytes);
    if (!writeRes.ok) {
      throw FileSystemException(
        writeRes.error ?? 'Failed to flush battery save to $savePath',
        savePath,
      );
    }
  }

  /// Exports current instance save to an external destination file.
  Future<File> exportSave({
    required String savePath,
    required String destinationFilePath,
  }) async {
    final bytes = await SafBridge.readSaveBytes(savePath);
    if (bytes == null || bytes.isEmpty) {
      throw FileSystemException('No save file exists at $savePath to export');
    }

    final destFile = File(destinationFilePath);
    return await _storage.atomicWriteBytes(destFile, bytes);
  }

  /// Checks if save bytes contain a DeSmuME / Lemuroid metadata footer (32B or 512B).
  bool hasDesmumeFooter(List<int> bytes) {
    return desmumeFooterLength(bytes) > 0;
  }

  int desmumeFooterLength(List<int> bytes) {
    const magic16 = [
      0x7C, 0x2D, 0x44, 0x45, 0x53, 0x4D, 0x55, 0x4D,
      0x45, 0x20, 0x53, 0x41, 0x56, 0x45, 0x2D, 0x7C,
    ];
    if (bytes.length >= 524800 && bytes.length > 512) {
      final tailOffset = bytes.length - magic16.length;
      var matchesTail = true;
      for (int i = 0; i < magic16.length; i++) {
        if (bytes[tailOffset + i] != magic16[i]) {
          matchesTail = false;
          break;
        }
      }
      if (matchesTail) {
        return (bytes.length % 524288 == 512) ? 512 : 32;
      }
    }
    if (bytes.length == 524320) return 32;
    if (bytes.length == 524800) return 512;
    if (bytes.length >= magic16.length + 32) {
      final offset = bytes.length - magic16.length;
      for (int i = 0; i < magic16.length; i++) {
        if (bytes[offset + i] != magic16[i]) return 0;
      }
      return 32;
    }
    return 0;
  }

  Uint8List stripDesmumeFooter(Uint8List bytes) {
    final footerLen = desmumeFooterLength(bytes);
    if (footerLen > 0 && bytes.length > footerLen) {
      return Uint8List.sublistView(bytes, 0, bytes.length - footerLen);
    }
    return bytes;
  }

  /// Strips optional 16-byte RTC clock trailer from GBA Flash/SRAM saves if present.
  Uint8List stripOptionalGbaRtcFooter(Uint8List bytes) {
    const standardBases = [512, 8192, 32768, 65536, 131072];
    for (final base in standardBases) {
      if (bytes.length == base + 16) {
        return Uint8List.sublistView(bytes, 0, base);
      }
    }
    return bytes;
  }
}
