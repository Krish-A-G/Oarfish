import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import '../core/constants/app_constants.dart';
import '../data/database/app_database.dart';
import '../data/models/save_backup.dart';
import '../data/storage/app_storage_manager.dart';
import 'saf_bridge.dart';

class BackupService {
  static final BackupService _instance = BackupService._internal();
  factory BackupService() => _instance;
  BackupService._internal();

  final AppStorageManager _storage = AppStorageManager();
  final AppDatabase _db = AppDatabase();
  final Uuid _uuid = const Uuid();

  /// Creates a backup of the current battery save for a specific instance
  Future<SaveBackup?> createBackup({
    required String slotId,
    required BackupType backupType,
  }) async {
    final slot = await _db.getSaveSlotById(slotId);
    if (slot == null) return null;

    final saveBytes = await SafBridge.readSaveBytes(slot.batterySavePath);
    if (saveBytes == null || saveBytes.isEmpty) return null;

    final fileSize = saveBytes.length;
    final sha256Hash = sha256.convert(saveBytes).toString();

    // Prevent redundant consecutive duplicates
    final existingBackups = await _db.getBackupsForSlot(slotId);
    if (existingBackups.isNotEmpty && existingBackups.first.sha256Hash == sha256Hash) {
      return existingBackups.first;
    }

    final timestampStr = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
    final ext = p.extension(slot.batterySavePath).toLowerCase() == '.dsv' ? '.dsv' : '.sav';
    final backupFileName = 'backup_${backupType.name}_$timestampStr$ext';
    final backupDir = _storage.getSaveSlotBackupDirectory(slot.gameId, slot.slotNumber);
    final targetBackupFile = File(p.join(backupDir.path, backupFileName));

    // Atomically write snapshot bytes to internal backups directory
    await _storage.atomicWriteBytes(targetBackupFile, saveBytes);

    final backup = SaveBackup(
      id: _uuid.v4(),
      slotId: slotId,
      backupPath: targetBackupFile.path,
      backupType: backupType,
      fileSize: fileSize,
      sha256Hash: sha256Hash,
      createdAt: DateTime.now(),
    );

    await _db.insertSaveBackup(backup);

    // Enforce retention policy
    await _enforceRetentionPolicy(slotId);

    return backup;
  }

  /// Restores a selected backup as the active battery save for the slot
  Future<bool> restoreBackup({
    required SaveBackup backupToRestore,
  }) async {
    final backupFile = File(backupToRestore.backupPath);
    if (!await backupFile.exists()) {
      throw FileSystemException('Backup file not found on disk', backupToRestore.backupPath);
    }

    // Verify integrity before restoring
    final currentHash = await _storage.computeSha256(backupFile);
    if (currentHash != backupToRestore.sha256Hash) {
      throw StateError('Backup file failed integrity verification (SHA-256 mismatch). Restore aborted.');
    }

    final slot = await _db.getSaveSlotById(backupToRestore.slotId);
    if (slot == null) {
      throw StateError('Slot ${backupToRestore.slotId} not found in database.');
    }

    // Create safety snapshot of current save if it exists and has content
    if (await SafBridge.saveExistsAndNonEmpty(slot.batterySavePath)) {
      await createBackup(slotId: slot.id, backupType: BackupType.manual);
    }

    // Atomically write backup bytes back to the instance save destination (SAF or local)
    final backupBytes = await backupFile.readAsBytes();
    final writeRes = await SafBridge.writeSaveBytesAtomic(slot.batterySavePath, backupBytes);
    if (!writeRes.ok) {
      throw FileSystemException(
        writeRes.error ?? 'Failed to restore backup into ${slot.batterySavePath}',
        slot.batterySavePath,
      );
    }

    // Update slot updated_at and ensure marked occupied
    await _db.updateSaveSlot(slot.copyWith(
      isOccupied: true,
      updatedAt: DateTime.now(),
    ));

    return true;
  }

  /// Deletes a specific backup record and file
  Future<void> deleteBackup(SaveBackup backup) async {
    final file = File(backup.backupPath);
    await _storage.safeDeleteFile(file);
    await _db.deleteBackup(backup.id);
  }

  /// Retains only the most recent N backups, pruning older ones
  Future<void> _enforceRetentionPolicy(String slotId) async {
    final backups = await _db.getBackupsForSlot(slotId);
    if (backups.length > AppConstants.maxBackupsPerInstance) {
      final excess = backups.sublist(AppConstants.maxBackupsPerInstance);
      for (final oldBackup in excess) {
        await deleteBackup(oldBackup);
      }
    }
  }
}
