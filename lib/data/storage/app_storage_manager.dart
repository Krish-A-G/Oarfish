import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../core/constants/app_constants.dart';

class AppStorageManager {
  static final AppStorageManager _instance = AppStorageManager._internal();
  factory AppStorageManager() => _instance;
  AppStorageManager._internal();

  Directory? _baseDir;

  Future<void> initialize({Directory? customBaseDir}) async {
    if (customBaseDir != null) {
      _baseDir = customBaseDir;
    } else {
      _baseDir = await getApplicationDocumentsDirectory();
    }
    await _ensureBaseDirectories();
  }

  Directory get baseDirectory {
    if (_baseDir == null) {
      throw StateError('AppStorageManager must be initialized before accessing directories.');
    }
    return _baseDir!;
  }

  Directory get gamesRootDirectory =>
      Directory(p.join(baseDirectory.path, 'games'));

  Directory get artworkRootDirectory =>
      Directory(p.join(baseDirectory.path, 'artwork'));

  Directory getGameDirectory(String gameId) =>
      Directory(p.join(gamesRootDirectory.path, gameId));

  Directory getGameRomDirectory(String gameId) =>
      Directory(p.join(getGameDirectory(gameId).path, 'rom'));

  File getGameRomFile(String gameId, String extension) {
    final ext = extension.startsWith('.') ? extension : '.$extension';
    return File(p.join(getGameRomDirectory(gameId).path, 'game$ext'));
  }

  Directory getGameSavesDirectory(String gameId) =>
      Directory(p.join(getGameDirectory(gameId).path, 'saves'));

  Directory getGameStateDirectory(String gameId) =>
      Directory(p.join(getGameDirectory(gameId).path, 'states'));

  File getSaveSlotFile(String gameId, int slotNumber) {
    _validateSlotNumber(slotNumber);
    return File(p.join(getGameSavesDirectory(gameId).path, 'slot_$slotNumber.sav'));
  }

  File getSaveStateFile(String gameId, int stateSlotNumber) {
    if (stateSlotNumber < 1 || stateSlotNumber > 5) {
      throw ArgumentError('State slot number must be between 1 and 5. Received: $stateSlotNumber');
    }
    return File(p.join(getGameStateDirectory(gameId).path, 'state_$stateSlotNumber.pvs'));
  }

  File getSessionCheckpointFile(String gameId, int slotNumber) {
    _validateSlotNumber(slotNumber);
    return File(p.join(getGameSavesDirectory(gameId).path, 'session_checkpoint_$slotNumber.bak'));
  }

  Directory getSaveSlotBackupDirectory(String gameId, int slotNumber) {
    _validateSlotNumber(slotNumber);
    return Directory(p.join(getGameDirectory(gameId).path, 'backups', 'slot_$slotNumber'));
  }

  void _validateSlotNumber(int slotNumber) {
    if (slotNumber < 1 || slotNumber > AppConstants.maxInstances) {
      throw ArgumentError('Slot number must be between 1 and ${AppConstants.maxInstances}. Received: $slotNumber');
    }
  }

  Future<void> _ensureBaseDirectories() async {
    await gamesRootDirectory.create(recursive: true);
    await artworkRootDirectory.create(recursive: true);
  }

  /// Prepares directories for a new game and its 4 save slots
  Future<void> ensureGameDirectories(String gameId) async {
    await getGameRomDirectory(gameId).create(recursive: true);
    await getGameSavesDirectory(gameId).create(recursive: true);
    await getGameStateDirectory(gameId).create(recursive: true);
    for (int slot = 1; slot <= AppConstants.maxInstances; slot++) {
      await getSaveSlotBackupDirectory(gameId, slot).create(recursive: true);
    }
  }

  /// Calculates SHA-256 hash of a file
  Future<String> computeSha256(File file) async {
    if (!await file.exists()) {
      throw FileSystemException('File does not exist for SHA-256 computation', file.path);
    }
    final bytes = await file.readAsBytes();
    return computeBytesSha256(bytes);
  }

  /// Calculates SHA-256 hash of in-memory bytes
  String computeBytesSha256(Uint8List bytes) {
    return sha256.convert(bytes).toString();
  }

  /// Atomically writes bytes to disk using a temporary file and atomic rename
  Future<File> atomicWriteBytes(File targetFile, Uint8List bytes) async {
    final parentDir = targetFile.parent;
    if (!await parentDir.exists()) {
      await parentDir.create(recursive: true);
    }

    final tempFile = File('${targetFile.path}.tmp_${DateTime.now().microsecondsSinceEpoch}');
    final raf = await tempFile.open(mode: FileMode.write);
    try {
      await raf.writeFrom(bytes);
      await raf.flush();
    } finally {
      await raf.close();
    }

    // Atomic rename
    return await tempFile.rename(targetFile.path);
  }

  /// Atomically copies a file using a temp file and rename
  Future<File> atomicCopyFile(File sourceFile, File targetFile) async {
    if (!await sourceFile.exists()) {
      throw FileSystemException('Source file does not exist', sourceFile.path);
    }
    final bytes = await sourceFile.readAsBytes();
    return await atomicWriteBytes(targetFile, bytes);
  }

  /// Safely deletes a file if it exists
  Future<bool> safeDeleteFile(File file) async {
    if (await file.exists()) {
      await file.delete();
      return true;
    }
    return false;
  }

  /// Permanently deletes all files belonging to a game (ROM, saves, backups)
  Future<void> deleteGameFiles(String gameId) async {
    final gameDir = getGameDirectory(gameId);
    if (await gameDir.exists()) {
      await gameDir.delete(recursive: true);
    }
  }
}
