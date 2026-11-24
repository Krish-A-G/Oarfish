import 'dart:io';
import 'dart:typed_data';
import '../data/models/platform_type.dart';
import '../data/storage/app_storage_manager.dart';

class SaveStateInfo {
  final int slotNumber; // 1..5
  final String filePath;
  final bool exists;
  final int fileSizeBytes;
  final DateTime? modifiedTime;
  final PlatformType? platform;
  final bool isCompatible;

  const SaveStateInfo({
    required this.slotNumber,
    required this.filePath,
    required this.exists,
    this.fileSizeBytes = 0,
    this.modifiedTime,
    this.platform,
    this.isCompatible = true,
  });

  String get formattedSize {
    if (!exists || fileSizeBytes <= 0) return 'Empty';
    if (fileSizeBytes < 1024) return '$fileSizeBytes B';
    if (fileSizeBytes < 1024 * 1024) return '${(fileSizeBytes / 1024).toStringAsFixed(1)} KB';
    return '${(fileSizeBytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
}

class SaveStateService {
  static final SaveStateService _instance = SaveStateService._internal();
  factory SaveStateService() => _instance;
  SaveStateService._internal();

  final AppStorageManager _storage = AppStorageManager();

  /// Total number of supported emulator save state slots per game
  static const int maxStateSlots = 5;

  /// Retrieves metadata for a specific save state slot
  Future<SaveStateInfo> getSaveStateInfo({
    required String gameId,
    required int slotNumber,
    PlatformType? targetPlatform,
  }) async {
    final stateFile = _storage.getSaveStateFile(gameId, slotNumber);
    if (!await stateFile.exists()) {
      return SaveStateInfo(
        slotNumber: slotNumber,
        filePath: stateFile.path,
        exists: false,
      );
    }

    final length = await stateFile.length();
    final modified = await stateFile.lastModified();

    // Validate 12-byte PVSS header if present
    PlatformType? detectedPlatform;
    bool isCompatible = true;

    if (length >= 12) {
      try {
        final handle = await stateFile.open(mode: FileMode.read);
        final header = await handle.read(12);
        await handle.close();

        if (header.length == 12 &&
            header[0] == 0x50 && // P
            header[1] == 0x56 && // V
            header[2] == 0x53 && // S
            header[3] == 0x53) { // S
          final platInt = ByteData.sublistView(header).getUint32(4, Endian.little);
          detectedPlatform = platInt == 0 ? PlatformType.gba : PlatformType.nds;
          if (targetPlatform != null) {
            isCompatible = detectedPlatform == targetPlatform;
          }
        }
      } catch (_) {
        isCompatible = false;
      }
    }

    return SaveStateInfo(
      slotNumber: slotNumber,
      filePath: stateFile.path,
      exists: true,
      fileSizeBytes: length,
      modifiedTime: modified,
      platform: detectedPlatform,
      isCompatible: isCompatible,
    );
  }

  /// Lists metadata for all 5 save state slots for a game
  Future<List<SaveStateInfo>> listSaveStates({
    required String gameId,
    PlatformType? targetPlatform,
  }) async {
    final list = <SaveStateInfo>[];
    for (int i = 1; i <= maxStateSlots; i++) {
      final info = await getSaveStateInfo(
        gameId: gameId,
        slotNumber: i,
        targetPlatform: targetPlatform,
      );
      list.add(info);
    }
    return list;
  }

  /// Deletes a save state file
  Future<bool> deleteSaveState({
    required String gameId,
    required int slotNumber,
  }) async {
    final stateFile = _storage.getSaveStateFile(gameId, slotNumber);
    if (await stateFile.exists()) {
      await stateFile.delete();
      return true;
    }
    return false;
  }
}
