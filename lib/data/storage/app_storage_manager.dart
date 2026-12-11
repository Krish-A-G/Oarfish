import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/game.dart';
import 'save_naming.dart';

class SafSaveTarget {
  final String treeUri;
  final String parentDocId;
  final String fileName;

  const SafSaveTarget({
    required this.treeUri,
    required this.parentDocId,
    required this.fileName,
  });
}

class AppStorageManager {
  static const String safSavePrefix = 'safsave::';

  static final AppStorageManager _instance = AppStorageManager._internal();
  factory AppStorageManager() => _instance;
  AppStorageManager._internal();

  Directory? _baseDir;

  static bool isSafSaveRef(String? path) =>
      path != null && path.startsWith(safSavePrefix);

  static String encodeSafSaveRef({
    required String treeUri,
    required String parentDocId,
    required String fileName,
  }) {
    return '$safSavePrefix${Uri.encodeComponent(treeUri)}::${Uri.encodeComponent(parentDocId)}::${Uri.encodeComponent(fileName)}';
  }

  static SafSaveTarget? parseSafSaveRef(String? ref) {
    if (!isSafSaveRef(ref)) return null;
    final body = ref!.substring(safSavePrefix.length);
    final parts = body.split('::');
    if (parts.length != 3) return null;
    return SafSaveTarget(
      treeUri: Uri.decodeComponent(parts[0]),
      parentDocId: Uri.decodeComponent(parts[1]),
      fileName: Uri.decodeComponent(parts[2]),
    );
  }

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

  Directory getIsolatedSaveDir(String gameId, int instanceNumber) {
    _validateSlotNumber(instanceNumber);
    return Directory(p.join(getGameSavesDirectory(gameId).path, 'slot_${instanceNumber}_core'));
  }

  Directory getGameStateDirectory(String gameId) =>
      Directory(p.join(getGameDirectory(gameId).path, 'states'));

  File getGameArtworkFile(String gameId) =>
      File(p.join(artworkRootDirectory.path, '$gameId.png'));

  File getSaveSlotFile(String gameId, int instanceNumber) {
    _validateSlotNumber(instanceNumber);
    return File(p.join(getGameSavesDirectory(gameId).path, 'slot_$instanceNumber.sav'));
  }

  /// Resolves the authoritative battery save destination alongside the ROM file:
  /// - SAF ROM: returns `safsave::<treeUri>::<parentDocId>::<RomStem> <N>I.<sav|dsv>`
  /// - Local folder ROM: returns `<romParentDir>/<RomStem> <N>I.<sav|dsv>`
  /// - Synthetic test entry with empty romPath: falls back to isolated test dir.
  String resolveInstanceSavePath(
    Game game,
    int instanceNumber, {
    String? overrideExtension,
  }) {
    _validateSlotNumber(instanceNumber);
    final fileName = RomSaveNaming.buildInstanceSaveFileName(
      romFilename: game.effectiveRomFileName,
      instanceNumber: instanceNumber,
      platform: game.platform,
      overrideExtension: overrideExtension,
    );

    if (game.isSafUri && game.folderUri != null && game.parentDocId != null) {
      return encodeSafSaveRef(
        treeUri: game.folderUri!,
        parentDocId: game.parentDocId!,
        fileName: fileName,
      );
    }

    if (game.romPath.isNotEmpty && !game.romPath.startsWith('content://')) {
      return p.join(p.dirname(game.romPath), fileName);
    }

    return getSaveSlotFile(game.id, instanceNumber).path;
  }

  File getSaveStateFile(String gameId, int stateSlotNumber) {
    if (stateSlotNumber < 1 || stateSlotNumber > 5) {
      throw ArgumentError('State slot number must be between 1 and 5. Received: $stateSlotNumber');
    }
    return File(p.join(getGameStateDirectory(gameId).path, 'state_$stateSlotNumber.pvs'));
  }

  File getSessionCheckpointFile(String gameId, int instanceNumber) {
    _validateSlotNumber(instanceNumber);
    return File(p.join(getGameSavesDirectory(gameId).path, 'session_checkpoint_$instanceNumber.bak'));
  }

  Directory getSaveSlotBackupDirectory(String gameId, int instanceNumber) {
    _validateSlotNumber(instanceNumber);
    return Directory(p.join(getGameDirectory(gameId).path, 'backups', 'slot_$instanceNumber'));
  }

  void _validateSlotNumber(int instanceNumber) {
    if (instanceNumber < 1) {
      throw ArgumentError('Instance number must be >= 1. Received: $instanceNumber');
    }
  }

  Future<void> _ensureBaseDirectories() async {
    await gamesRootDirectory.create(recursive: true);
    await artworkRootDirectory.create(recursive: true);
  }

  /// Prepares internal cache/state/backup directories for a game (without copying ROMs).
  Future<void> ensureGameDirectories(
    String gameId, {
    Iterable<int> instanceNumbers = const [1],
  }) async {
    await getGameSavesDirectory(gameId).create(recursive: true);
    await getGameStateDirectory(gameId).create(recursive: true);
    for (final num in instanceNumbers) {
      if (num >= 1) {
        await getSaveSlotBackupDirectory(gameId, num).create(recursive: true);
      }
    }
  }

  /// Calculates SHA-256 hash of a file using streaming chunked I/O (minimal RAM).
  Future<String> computeSha256(
    File file, {
    void Function(int bytesProcessed, int totalBytes)? onProgress,
  }) async {
    if (!await file.exists()) {
      throw FileSystemException('File does not exist for SHA-256 computation', file.path);
    }

    final totalBytes = await file.length();
    late Digest finalDigest;
    final output = _SingleDigestSink((digest) => finalDigest = digest);
    final input = sha256.startChunkedConversion(output);

    int processed = 0;
    await for (final chunk in file.openRead()) {
      input.add(chunk);
      processed += chunk.length;
      onProgress?.call(processed, totalBytes);
    }
    input.close();
    return finalDigest.toString();
  }

  /// Calculates SHA-256 hash of in-memory bytes
  String computeBytesSha256(Uint8List bytes) {
    return sha256.convert(bytes).toString();
  }

  /// Atomically writes bytes to disk using a temporary file, flush, and atomic rename.
  /// Guards against overwriting valid files with 0-byte payloads unless [allowEmpty] is true.
  Future<File> atomicWriteBytes(
    File targetFile,
    Uint8List bytes, {
    bool allowEmpty = false,
  }) async {
    if (!allowEmpty && bytes.isEmpty) {
      throw ArgumentError('Refusing to overwrite ${targetFile.path} with 0 bytes.');
    }

    final parentDir = targetFile.parent;
    if (!parentDir.existsSync()) {
      parentDir.createSync(recursive: true);
    }

    final tempFile = File('${targetFile.path}.tmp_${DateTime.now().microsecondsSinceEpoch}');
    try {
      await tempFile.writeAsBytes(bytes, flush: true);
    } catch (e) {
      await safeDeleteFile(tempFile);
      rethrow;
    }

    // Verify temporary file size before replacing target
    final writtenLen = tempFile.lengthSync();
    if (writtenLen != bytes.length) {
      await safeDeleteFile(tempFile);
      throw FileSystemException(
        'Atomic write byte count mismatch ($writtenLen != ${bytes.length})',
        targetFile.path,
      );
    }

    // Atomic rename
    return await tempFile.rename(targetFile.path);
  }

  /// Atomically copies a file using a temp file and rename.
  /// Streams in chunks for large files (> 4 MB) to eliminate ROM RAM spikes,
  /// and executes in a single atomic flush for small saves (<= 4 MB).
  Future<File> atomicCopyFile(
    File sourceFile,
    File targetFile, {
    bool allowEmpty = false,
    void Function(int bytesCopied, int totalBytes)? onProgress,
  }) async {
    if (!sourceFile.existsSync()) {
      throw FileSystemException('Source file does not exist', sourceFile.path);
    }

    final totalBytes = sourceFile.lengthSync();
    if (!allowEmpty && totalBytes == 0) {
      throw FileSystemException('Refusing to copy empty (0-byte) source file', sourceFile.path);
    }

    if (totalBytes <= 4 * 1024 * 1024) {
      final bytes = await sourceFile.readAsBytes();
      onProgress?.call(totalBytes, totalBytes);
      return await atomicWriteBytes(targetFile, bytes, allowEmpty: allowEmpty);
    }

    final parentDir = targetFile.parent;
    if (!await parentDir.exists()) {
      await parentDir.create(recursive: true);
    }

    final tempFile = File('${targetFile.path}.tmp_${DateTime.now().microsecondsSinceEpoch}');
    final raf = await tempFile.open(mode: FileMode.write);
    int copiedBytes = 0;

    try {
      await for (final chunk in sourceFile.openRead()) {
        await raf.writeFrom(chunk);
        copiedBytes += chunk.length;
        onProgress?.call(copiedBytes, totalBytes);
      }
      await raf.flush();
    } catch (e) {
      await raf.close();
      await safeDeleteFile(tempFile);
      rethrow;
    }
    await raf.close();

    final tempLen = await tempFile.length();
    if (tempLen != totalBytes) {
      await safeDeleteFile(tempFile);
      throw FileSystemException(
        'Atomic copy incomplete ($tempLen != $totalBytes bytes)',
        targetFile.path,
      );
    }

    return await tempFile.rename(targetFile.path);
  }

  /// Cleans up orphaned temp files from interrupted writes while preserving valid targets.
  Future<int> recoverInterruptedWrites(Directory dir) async {
    if (!dir.existsSync()) return 0;
    int cleaned = 0;
    for (final entity in dir.listSync(followLinks: false)) {
      if (entity is File) {
        final name = p.basename(entity.path);
        if (name.endsWith('.oarfish_tmp') ||
            (name.contains('.tmp') &&
                (name.contains('.sav') ||
                    name.contains('.dsv') ||
                    name.contains('.pvs') ||
                    name.contains('game.')))) {
          try {
            entity.deleteSync();
            cleaned++;
          } catch (_) {}
        }
      }
    }
    return cleaned;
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
    final artFile = getGameArtworkFile(gameId);
    await safeDeleteFile(artFile);
  }
}

class _SingleDigestSink implements Sink<Digest> {
  final void Function(Digest) onDone;
  Digest? _digest;

  _SingleDigestSink(this.onDone);

  @override
  void add(Digest data) {
    _digest = data;
  }

  @override
  void close() {
    if (_digest != null) {
      onDone(_digest!);
    }
  }
}
