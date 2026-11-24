import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/database/app_database.dart';
import '../../../data/models/save_backup.dart';
import '../../../data/models/save_slot.dart';
import '../../../services/backup_service.dart';
import '../../../widgets/confirm_dialog.dart';

class BackupHistorySheet extends StatefulWidget {
  final SaveSlot slot;

  const BackupHistorySheet({super.key, required this.slot});

  static Future<void> show(BuildContext context, SaveSlot slot) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppTheme.radiusLarge)),
        side: BorderSide(color: AppTheme.cardBorder),
      ),
      builder: (ctx) => BackupHistorySheet(slot: slot),
    );
  }

  @override
  State<BackupHistorySheet> createState() => _BackupHistorySheetState();
}

class _BackupHistorySheetState extends State<BackupHistorySheet> {
  final AppDatabase _db = AppDatabase();
  final BackupService _backupService = BackupService();
  List<SaveBackup> _backups = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadBackups();
  }

  Future<void> _loadBackups() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    final backups = await _db.getBackupsForSlot(widget.slot.id);
    if (!mounted) return;
    setState(() {
      _backups = backups;
      _isLoading = false;
    });
  }

  Future<void> _createManualBackup() async {
    await _backupService.createBackup(
      slotId: widget.slot.id,
      backupType: BackupType.manual,
    );
    await _loadBackups();
  }

  Future<void> _restoreBackup(SaveBackup backup) async {
    final confirmed = await ConfirmDialog.show(
      context,
      title: 'Restore Save Backup',
      message:
          'Are you sure you want to restore this checkpoint? Your current active save will be safely snapshotted before restoring.',
      confirmLabel: 'Restore',
    );

    if (confirmed) {
      await _backupService.restoreBackup(
        backupToRestore: backup,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Save successfully restored from backup!'),
            backgroundColor: AppTheme.successGreen,
          ),
        );
        Navigator.of(context).pop();
      }
    }
  }

  Future<void> _exportBackup(SaveBackup backup) async {
    try {
      final src = File(backup.backupPath);
      if (!await src.exists()) return;
      final bytes = await src.readAsBytes();
      final uri = await FilePicker.saveFile(
        dialogTitle: 'Export Backup File',
        fileName: 'Slot${widget.slot.slotNumber}_${DateFormat('yyyyMMdd_HHmm').format(backup.createdAt)}.sav',
        bytes: bytes,
      );
      if (uri != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Exported backup successfully!'),
            backgroundColor: AppTheme.successGreen,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Export failed: $e'), backgroundColor: AppTheme.errorRed),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.72,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.history_rounded, color: AppTheme.primaryOrange, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Backup History • Slot ${widget.slot.slotNumber}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.add_circle_outline, color: AppTheme.primaryOrange, size: 20),
                  tooltip: 'Create Manual Checkpoint',
                  onPressed: _createManualBackup,
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Rolling automatic checkpoints safeguard against corruption or accidental loss.',
              style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator(color: AppTheme.primaryOrange))
                  : _backups.isEmpty
                      ? const Center(
                          child: Text(
                            'No backups created yet for this slot.',
                            style: TextStyle(color: AppTheme.textMuted, fontSize: 13),
                          ),
                        )
                      : ListView.separated(
                          itemCount: _backups.length,
                          separatorBuilder: (ctx, i) => const Divider(),
                          itemBuilder: (ctx, i) {
                            final b = _backups[i];
                            final time = DateFormat('MMM d, yyyy • h:mm a').format(b.createdAt);
                            final kb = (b.fileSize / 1024).toStringAsFixed(1);

                            return ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: Container(
                                padding: const EdgeInsets.all(7),
                                decoration: BoxDecoration(
                                  color: AppTheme.surfaceVariant,
                                  borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                                ),
                                child: const Icon(Icons.save_outlined, color: AppTheme.primaryOrange, size: 18),
                              ),
                              title: Text(
                                b.backupType.label,
                                style: const TextStyle(
                                  color: AppTheme.textPrimary,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                ),
                              ),
                              subtitle: Text(
                                '$time • $kb KB\nSHA: ${b.sha256Hash.substring(0, 10)}...',
                                style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
                              ),
                              isThreeLine: true,
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    icon: const Icon(Icons.file_download_outlined, color: AppTheme.textSecondary, size: 18),
                                    tooltip: 'Export',
                                    onPressed: () => _exportBackup(b),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.restore_rounded, color: AppTheme.primaryOrange, size: 18),
                                    tooltip: 'Restore to Active Slot',
                                    onPressed: () => _restoreBackup(b),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
