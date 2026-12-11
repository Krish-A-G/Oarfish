import 'dart:io';
import 'dart:isolate';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import '../data/storage/app_storage_manager.dart';

enum SaveReadStatus {
  found,
  missing,
  permissionDenied,
  error,
}

class SaveReadResult {
  final SaveReadStatus status;
  final Uint8List? bytes;
  final String? error;

  const SaveReadResult({
    required this.status,
    this.bytes,
    this.error,
  });

  bool get isFound => status == SaveReadStatus.found && bytes != null;
  bool get isMissing => status == SaveReadStatus.missing;
  bool get isPermissionDenied => status == SaveReadStatus.permissionDenied;
  bool get isError => status == SaveReadStatus.error;
}

class FolderAccessResult {
  final bool isAccessible;
  final String? displayName;
  final String? rootDocId;
  final String? errorMessage;

  const FolderAccessResult({
    required this.isAccessible,
    this.displayName,
    this.rootDocId,
    this.errorMessage,
  });
}

class FolderFileEntry {
  final String docId;
  final String docUri;
  final String parentDocId;
  final String displayName;
  final String relativePath;
  final String relativeFolder;
  final int sizeBytes;
  final int lastModifiedMs;
  final bool isRom;

  const FolderFileEntry({
    required this.docId,
    required this.docUri,
    required this.parentDocId,
    required this.displayName,
    required this.relativePath,
    required this.relativeFolder,
    required this.sizeBytes,
    required this.lastModifiedMs,
    required this.isRom,
  });
}

typedef FolderPickerDelegate = Future<String?> Function();

/// Cross-platform folder & SAF document bridge:
/// - On Android `content://` tree URIs: executes via `com.example.pokevault/saf`
///   backed by Android Storage Access Framework (DocumentsContract & ContentResolver).
/// - On regular local directory paths (unit tests / desktop): uses chunked async `dart:io`.
class SafBridge {
  static const MethodChannel _channel = MethodChannel('com.example.pokevault/saf');

  static bool isContentUri(String? path) =>
      path != null && path.startsWith('content://');

  static Future<String?> pickRomFolder({FolderPickerDelegate? overrideDelegate}) async {
    if (overrideDelegate != null) {
      return await overrideDelegate();
    }
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('pickRomFolder');
    } on PlatformException catch (e) {
      throw StateError(e.message ?? 'Failed to open Android folder picker.');
    }
  }

  static Future<FolderAccessResult> checkFolderAccess(String folderUri) async {
    if (folderUri.isEmpty) {
      return const FolderAccessResult(
        isAccessible: false,
        errorMessage: 'No ROM folder selected.',
      );
    }

    if (isContentUri(folderUri)) {
      try {
        final res = await _channel.invokeMapMethod<String, dynamic>(
          'checkFolderAccess',
          {'treeUri': folderUri},
        );
        if (res != null && res['accessible'] == true) {
          return FolderAccessResult(
            isAccessible: true,
            displayName: res['displayName'] as String?,
            rootDocId: res['rootDocId'] as String?,
          );
        }
        return FolderAccessResult(
          isAccessible: false,
          errorMessage: (res?['error'] as String?) ??
              'Selected ROM folder is inaccessible or permission was revoked.',
        );
      } on MissingPluginException {
        return FolderAccessResult(
          isAccessible: false,
          errorMessage: Platform.isAndroid
              ? 'Native SAF plugin unavailable.'
              : 'SAF URI is only supported on Android.',
        );
      } catch (e) {
        return FolderAccessResult(
          isAccessible: false,
          errorMessage: 'Failed checking ROM folder access: $e',
        );
      }
    }

    final dir = Directory(folderUri);
    try {
      if (!await dir.exists()) {
        return FolderAccessResult(
          isAccessible: false,
          errorMessage: 'ROM folder does not exist: $folderUri',
        );
      }
      // Verify directory listing permission
      await dir.list(followLinks: false).take(1).toList();
      return FolderAccessResult(
        isAccessible: true,
        displayName: p.basename(folderUri),
        rootDocId: folderUri,
      );
    } catch (e) {
      return FolderAccessResult(
        isAccessible: false,
        errorMessage: 'Cannot access ROM folder: $e',
      );
    }
  }

  static Future<List<FolderFileEntry>> scanFolder(
    String folderUri, {
    bool includeSubfolders = true,
  }) async {
    if (isContentUri(folderUri)) {
      final rawList = await _channel.invokeListMethod<dynamic>(
        'scanFolder',
        {
          'treeUri': folderUri,
          'includeSubfolders': includeSubfolders,
        },
      );
      if (rawList == null) return const [];
      return rawList.whereType<Map>().map((raw) {
        final m = Map<String, dynamic>.from(raw);
        return FolderFileEntry(
          docId: m['docId'] as String? ?? '',
          docUri: m['docUri'] as String? ?? '',
          parentDocId: m['parentDocId'] as String? ?? '',
          displayName: m['displayName'] as String? ?? '',
          relativePath: m['relativePath'] as String? ?? '',
          relativeFolder: m['relativeFolder'] as String? ?? '',
          sizeBytes: (m['sizeBytes'] as num?)?.toInt() ?? 0,
          lastModifiedMs: (m['lastModifiedMs'] as num?)?.toInt() ?? 0,
          isRom: m['isRom'] == true,
        );
      }).toList();
    }

    // Local filesystem folder: run off UI thread inside a background isolate
    return await Isolate.run(() => _scanLocalDirectorySync(folderUri, includeSubfolders));
  }

  static List<FolderFileEntry> _scanLocalDirectorySync(
    String rootPath,
    bool includeSubfolders,
  ) {
    final rootDir = Directory(rootPath);
    if (!rootDir.existsSync()) return const [];

    final entries = <FolderFileEntry>[];
    final stack = <Directory>[rootDir];
    final visited = <String>{};

    while (stack.isNotEmpty) {
      final current = stack.removeLast();
      final canonical = current.path;
      if (!visited.add(canonical)) continue;

      List<FileSystemEntity> children;
      try {
        children = current.listSync(followLinks: false);
      } catch (_) {
        continue;
      }

      for (final entity in children) {
        final name = p.basename(entity.path);
        if (name.startsWith('.')) continue;

        if (entity is Directory) {
          if (includeSubfolders) {
            stack.add(entity);
          }
          continue;
        }

        if (entity is File) {
          final lower = name.toLowerCase();
          final isRom = lower.endsWith('.gba') || lower.endsWith('.nds');
          final isSave = lower.endsWith('.sav') || lower.endsWith('.dsv');
          if (!isRom && !isSave) continue;

          int size = 0;
          int mtimeMs = 0;
          try {
            final stat = entity.statSync();
            size = stat.size;
            mtimeMs = stat.modified.millisecondsSinceEpoch;
          } catch (_) {}

          final relPath = p.relative(entity.path, from: rootPath).replaceAll('\\', '/');
          final relDir = p.dirname(relPath) == '.' ? '' : p.dirname(relPath);
          final parent = p.dirname(entity.path);
          entries.add(FolderFileEntry(
            docId: entity.path,
            docUri: entity.path,
            parentDocId: parent,
            displayName: name,
            relativePath: relPath,
            relativeFolder: relDir,
            sizeBytes: size,
            lastModifiedMs: mtimeMs,
            isRom: isRom,
          ));
        }
      }
    }
    return entries;
  }

  static Future<List<FolderFileEntry>> scanSaveFilesInParent({
    required String folderUri,
    required String parentDocId,
  }) async {
    if (isContentUri(folderUri)) {
      final rawList = await _channel.invokeListMethod<dynamic>(
        'scanSaveFilesInParent',
        {
          'treeUri': folderUri,
          'parentDocId': parentDocId,
        },
      );
      if (rawList == null) return const [];
      return rawList.whereType<Map>().map((raw) {
        final m = Map<String, dynamic>.from(raw);
        final name = m['displayName'] as String? ?? '';
        return FolderFileEntry(
          docId: m['docId'] as String? ?? '',
          docUri: m['docUri'] as String? ?? '',
          parentDocId: m['parentDocId'] as String? ?? parentDocId,
          displayName: name,
          relativePath: name,
          relativeFolder: '',
          sizeBytes: (m['sizeBytes'] as num?)?.toInt() ?? 0,
          lastModifiedMs: (m['lastModifiedMs'] as num?)?.toInt() ?? 0,
          isRom: false,
        );
      }).toList();
    }

    final parentDir = Directory(parentDocId);
    if (!await parentDir.exists()) return const [];
    final results = <FolderFileEntry>[];
    await for (final entity in parentDir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (name.startsWith('.')) continue;
      final lower = name.toLowerCase();
      if (!lower.endsWith('.sav') && !lower.endsWith('.dsv')) continue;
      final stat = await entity.stat();
      results.add(FolderFileEntry(
        docId: entity.path,
        docUri: entity.path,
        parentDocId: parentDocId,
        displayName: name,
        relativePath: name,
        relativeFolder: '',
        sizeBytes: stat.size,
        lastModifiedMs: stat.modified.millisecondsSinceEpoch,
        isRom: false,
      ));
    }
    return results;
  }

  static Future<Uint8List?> readRange(
    String docUriOrPath,
    int offset,
    int length,
  ) async {
    if (isContentUri(docUriOrPath)) {
      return await _channel.invokeMethod<Uint8List>('readBytes', {
        'docUri': docUriOrPath,
        'offset': offset,
        'length': length,
      });
    }

    final file = File(docUriOrPath);
    if (!await file.exists()) return null;
    if (length <= 0) {
      if (offset <= 0) return await file.readAsBytes();
      final totalLen = await file.length();
      if (offset >= totalLen) return Uint8List(0);
    }

    final raf = await file.open(mode: FileMode.read);
    try {
      final totalLen = await raf.length();
      if (offset >= totalLen) return Uint8List(0);
      await raf.setPosition(offset);
      final toRead = length <= 0 ? (totalLen - offset) : length;
      return await raf.read(toRead);
    } finally {
      await raf.close();
    }
  }

  /// Distinguishes cleanly between a valid save (`found`), an absent save on
  /// accessible storage (`missing` — expected for brand-new games), a revoked
  /// SAF grant (`permissionDenied`), and storage provider/I/O failures (`error`).
  static Future<SaveReadResult> readSaveResult(String savePathOrRef) async {
    if (savePathOrRef.isEmpty) {
      return const SaveReadResult(
        status: SaveReadStatus.missing,
      );
    }

    if (AppStorageManager.isSafSaveRef(savePathOrRef)) {
      try {
        final raw = await _channel.invokeMapMethod<String, dynamic>(
          'readSafSaveWithStatus',
          {'safRef': savePathOrRef},
        );
        if (raw != null) {
          final statusStr = raw['status'] as String? ?? 'error';
          final err = raw['error'] as String?;
          switch (statusStr) {
            case 'found':
              final bytes = raw['bytes'] as Uint8List?;
              if (bytes != null) {
                return SaveReadResult(status: SaveReadStatus.found, bytes: bytes);
              }
              return const SaveReadResult(
                status: SaveReadStatus.error,
                error: 'SAF save payload missing from provider response.',
              );
            case 'missing':
              return const SaveReadResult(status: SaveReadStatus.missing);
            case 'permissionDenied':
              return SaveReadResult(
                status: SaveReadStatus.permissionDenied,
                error: err ?? 'ROM folder permission was revoked. Please reselect your ROM folder.',
              );
            case 'error':
            default:
              return SaveReadResult(
                status: SaveReadStatus.error,
                error: err ?? 'Failed reading SAF save file.',
              );
          }
        }
      } on MissingPluginException {
        // Fallback when running under unit test mocks that only stub readSafSave
      } on PlatformException catch (e) {
        final msg = e.message ?? 'SAF read error';
        if (msg.toLowerCase().contains('permission') || msg.toLowerCase().contains('revoked')) {
          return SaveReadResult(status: SaveReadStatus.permissionDenied, error: msg);
        }
        return SaveReadResult(status: SaveReadStatus.error, error: msg);
      }

      // Legacy MethodChannel fallback
      try {
        final bytes = await _channel.invokeMethod<Uint8List>(
          'readSafSave',
          {'safRef': savePathOrRef},
        );
        if (bytes == null) {
          return const SaveReadResult(status: SaveReadStatus.missing);
        }
        return SaveReadResult(status: SaveReadStatus.found, bytes: bytes);
      } catch (e) {
        return SaveReadResult(status: SaveReadStatus.error, error: '$e');
      }
    }

    try {
      final file = File(savePathOrRef);
      if (!await file.exists()) {
        return const SaveReadResult(status: SaveReadStatus.missing);
      }
      final bytes = await file.readAsBytes();
      return SaveReadResult(status: SaveReadStatus.found, bytes: bytes);
    } on FileSystemException catch (e) {
      return SaveReadResult(status: SaveReadStatus.error, error: e.message);
    } catch (e) {
      return SaveReadResult(status: SaveReadStatus.error, error: '$e');
    }
  }

  static Future<Uint8List?> readSaveBytes(String savePathOrRef) async {
    final res = await readSaveResult(savePathOrRef);
    return res.isFound ? res.bytes : null;
  }

  static Future<bool> saveExistsAndNonEmpty(String savePathOrRef) async {
    if (savePathOrRef.isEmpty) return false;
    if (AppStorageManager.isSafSaveRef(savePathOrRef)) {
      final bytes = await readSaveBytes(savePathOrRef);
      return bytes != null && bytes.isNotEmpty;
    }
    final file = File(savePathOrRef);
    return await file.exists() && await file.length() > 0;
  }

  static Future<({bool ok, String? error})> writeSaveBytesAtomic(
    String savePathOrRef,
    Uint8List bytes,
  ) async {
    if (bytes.isEmpty) {
      return (ok: false, error: 'Refusing to write empty (0-byte) save.');
    }
    if (AppStorageManager.isSafSaveRef(savePathOrRef)) {
      try {
        final res = await _channel.invokeMapMethod<String, dynamic>(
          'writeSafSave',
          {'safRef': savePathOrRef, 'bytes': bytes},
        );
        final ok = res?['ok'] == true;
        final err = res?['error'] as String?;
        return (ok: ok, error: ok ? null : (err ?? 'SAF write failed.'));
      } catch (e) {
        return (ok: false, error: 'SAF write error: $e');
      }
    }

    try {
      await AppStorageManager().atomicWriteBytes(File(savePathOrRef), bytes);
      return (ok: true, error: null);
    } catch (e) {
      return (ok: false, error: e.toString());
    }
  }

  static Future<({bool ok, String? error})> deleteSaveFile(String savePathOrRef) async {
    if (savePathOrRef.isEmpty) return (ok: true, error: null);
    if (AppStorageManager.isSafSaveRef(savePathOrRef)) {
      try {
        final res = await _channel.invokeMapMethod<String, dynamic>(
          'deleteSafSave',
          {'safRef': savePathOrRef},
        );
        final ok = res?['ok'] == true;
        final err = res?['error'] as String?;
        return (ok: ok, error: ok ? null : (err ?? 'Failed deleting SAF save file.'));
      } catch (e) {
        return (ok: false, error: 'Failed deleting SAF save: $e');
      }
    }
    try {
      await AppStorageManager().safeDeleteFile(File(savePathOrRef));
      return (ok: true, error: null);
    } catch (e) {
      return (ok: false, error: e.toString());
    }
  }
}
