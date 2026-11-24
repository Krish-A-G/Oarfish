import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_theme.dart';
import '../../data/database/app_database.dart';
import '../../data/models/game.dart';
import '../../data/models/save_slot.dart';
import '../../data/storage/app_storage_manager.dart';
import '../../services/save_export_service.dart';
import '../../services/save_slot_service.dart';
import '../../widgets/confirm_dialog.dart';
import '../../widgets/platform_badge.dart';
import '../../widgets/pressable_scale.dart';
import '../emulator/emulator_screen.dart';
import '../instances/dialogs/backup_history_sheet.dart';
import '../settings/game_settings_screen.dart';

class GameDetailsScreen extends StatefulWidget {
  final Game game;

  const GameDetailsScreen({super.key, required this.game});

  @override
  State<GameDetailsScreen> createState() => _GameDetailsScreenState();
}

class _GameDetailsScreenState extends State<GameDetailsScreen> {
  final SaveSlotService _slotService = SaveSlotService();
  final AppDatabase _db = AppDatabase();
  final AppStorageManager _storage = AppStorageManager();

  List<SaveSlot> _slots = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadSlots();
  }

  Future<void> _loadSlots() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    final slots = await _slotService.getSlotsForGame(widget.game.id);
    if (!mounted) return;
    setState(() {
      _slots = slots;
      _isLoading = false;
    });
  }

  int get _totalPlaytimeSeconds {
    return _slots.fold(0, (sum, s) => sum + s.playtimeSeconds);
  }

  String get _formattedTotalPlaytime {
    final hours = _totalPlaytimeSeconds ~/ 3600;
    final minutes = (_totalPlaytimeSeconds % 3600) ~/ 60;
    if (hours > 0) return '${hours}h ${minutes.toString().padLeft(2, '0')}m';
    return '${minutes}m';
  }

  Future<void> _launchSlot(SaveSlot slot) async {
    await Navigator.of(context).push(
      AppMotion.createPageRoute(
        page: EmulatorScreen(game: widget.game, slot: slot),
      ),
    );
    _loadSlots();
  }

  Future<void> _startNewGameInSlot(int slotNumber) async {
    final slot = await _slotService.startNewGame(
      game: widget.game,
      slotNumber: slotNumber,
    );
    if (mounted) {
      _launchSlot(slot);
    }
  }

  Future<void> _importSaveIntoSlot(int slotNumber) async {
    try {
      final files = await FilePicker.pickFiles(
        dialogTitle: 'Select .sav Battery Save for Slot $slotNumber',
        type: FileType.custom,
        allowedExtensions: ['sav'],
      );

      if (files.isNotEmpty && files.first.path != null) {
        final file = File(files.first.path!);
        final updatedSlot = await _slotService.importSave(
          game: widget.game,
          slotNumber: slotNumber,
          saveFile: file,
        );

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Imported Slot $slotNumber'),
              backgroundColor: AppTheme.successGreen,
            ),
          );
          _launchSlot(updatedSlot);
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to import save: $e'),
            backgroundColor: AppTheme.errorRed,
          ),
        );
      }
    }
  }

  Future<void> _exportSaveSlot(SaveSlot slot) async {
    final result = await SaveExportService().exportSaveSlot(
      game: widget.game,
      slot: slot,
    );

    if (!mounted) return;

    if (result.isSuccess) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Exported ${result.fileName}'),
          backgroundColor: AppTheme.successGreen,
        ),
      );
    } else if (result.isCancelled) {
      // User cancelled picker
    } else if (result.isFailure) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result.errorMessage ?? 'Failed to export save file.'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
    }
  }

  Future<void> _confirmResetSlot(SaveSlot slot) async {
    final confirmed = await ConfirmDialog.show(
      context,
      title: 'Delete Slot ${slot.slotNumber}?',
      message:
          'Delete save data for Slot ${slot.slotNumber}? A safety backup will be preserved in Backup History before deleting.',
      confirmLabel: 'Delete',
      isDestructive: true,
    );

    if (confirmed) {
      await _slotService.resetSlot(
        gameId: widget.game.id,
        slotNumber: slot.slotNumber,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Slot ${slot.slotNumber} deleted (backup saved)'),
            backgroundColor: AppTheme.primaryOrange,
          ),
        );
        _loadSlots();
      }
    }
  }

  Future<void> _confirmRemoveFromLibrary() async {
    final confirmed = await ConfirmDialog.show(
      context,
      title: 'Remove from Library',
      message:
          'Remove "${widget.game.title}" from your library? Your ROM file, save slots, and backups will be preserved.',
      confirmLabel: 'Remove',
    );

    if (confirmed) {
      await _db.setGameInLibrary(widget.game.id, false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Removed "${widget.game.title}" from library'),
            backgroundColor: AppTheme.primaryOrange,
          ),
        );
        Navigator.of(context).pop(true);
      }
    }
  }

  Future<void> _confirmDeleteEverything() async {
    final confirmed = await ConfirmDialog.show(
      context,
      title: 'Delete Game & All Saves?',
      message:
          'Permanently delete "${widget.game.title}", all 4 save slots, and backups? This action cannot be undone.',
      confirmLabel: 'Delete Everything',
      isDestructive: true,
    );

    if (confirmed) {
      await _storage.deleteGameFiles(widget.game.id);
      await _db.deleteGamePermanent(widget.game.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Deleted "${widget.game.title}"'),
            backgroundColor: AppTheme.errorRed,
          ),
        );
        Navigator.of(context).pop(true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        title: Text(
          widget.game.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
        ),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert, color: AppTheme.textSecondary),
            color: AppTheme.surfaceElevated,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
              side: const BorderSide(color: AppTheme.cardBorder),
            ),
            onSelected: (val) {
              if (val == 'settings') {
                Navigator.of(context).push(
                  AppMotion.createPageRoute(
                    page: GameSettingsScreen(game: widget.game),
                  ),
                );
              } else if (val == 'remove') {
                _confirmRemoveFromLibrary();
              } else if (val == 'delete') {
                _confirmDeleteEverything();
              }
            },
            itemBuilder: (ctx) => [
              const PopupMenuItem(
                value: 'settings',
                child: Row(
                  children: [
                    Icon(Icons.tune_rounded, color: AppTheme.textPrimary, size: 18),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text('Game Settings', style: TextStyle(color: AppTheme.textPrimary, fontSize: 13)),
                    ),
                  ],
                ),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem(
                value: 'remove',
                child: Row(
                  children: [
                    Icon(Icons.visibility_off_outlined, color: AppTheme.textPrimary, size: 18),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text('Remove from Library', style: TextStyle(color: AppTheme.textPrimary, fontSize: 13)),
                    ),
                  ],
                ),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem(
                value: 'delete',
                child: Row(
                  children: [
                    Icon(Icons.delete_forever_outlined, color: AppTheme.errorRed, size: 18),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text('Delete Everything', style: TextStyle(color: AppTheme.errorRed, fontSize: 13)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator(color: AppTheme.primaryOrange))
          : SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 1. Simplified Game Information Card
                  _buildGameInfoCard(),

                  const SizedBox(height: 16),

                  // 2. Save Slots Section Header
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Flexible(
                        child: Text(
                          'SAVE SLOTS',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: AppTheme.textMuted,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.2,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${_slots.where((s) => s.isOccupied).length}/4 Active',
                        style: const TextStyle(
                          color: AppTheme.textMuted,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  // 3. Compact Save Slots (4 Slots)
                  ..._slots.map((slot) => _buildSlotCard(slot)),
                ],
              ),
            ),
    );
  }

  Widget _buildGameInfoCard() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
        border: Border.all(color: AppTheme.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Platform Badge + Cleanly Wrapping Game Title
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PlatformBadge(platform: widget.game.platform),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.game.title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.textPrimary,
                    height: 1.25,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Metadata Items: File Size, Game Code (if available), Total Playtime
          Wrap(
            spacing: 14,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _buildMetaItem(
                icon: Icons.sd_storage_outlined,
                text: '${(widget.game.fileSize / (1024 * 1024)).toStringAsFixed(1)} MB',
              ),
              if (widget.game.gameCode != null && widget.game.gameCode!.isNotEmpty)
                _buildMetaItem(
                  icon: Icons.qr_code_2_outlined,
                  text: widget.game.gameCode!,
                ),
              _buildMetaItem(
                icon: Icons.schedule_rounded,
                text: _formattedTotalPlaytime,
                textColor: AppTheme.primaryOrange,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMetaItem({
    required IconData icon,
    required String text,
    Color? textColor,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: AppTheme.textMuted),
        const SizedBox(width: 4),
        Text(
          text,
          style: TextStyle(
            color: textColor ?? AppTheme.textSecondary,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Widget _buildSlotCard(SaveSlot slot) {
    return slot.isOccupied ? _buildOccupiedSlot(slot) : _buildEmptySlot(slot);
  }

  Widget _buildOccupiedSlot(SaveSlot slot) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
        border: Border.all(color: AppTheme.cardBorderActive, width: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top Row: Slot Badge, Active Badge, Playtime
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: AppTheme.primaryOrange.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(
                    color: AppTheme.primaryOrange.withValues(alpha: 0.4),
                    width: 0.8,
                  ),
                ),
                child: Text(
                  'SLOT ${slot.slotNumber}',
                  style: const TextStyle(
                    color: AppTheme.primaryOrange,
                    fontWeight: FontWeight.bold,
                    fontSize: 10,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: AppTheme.successGreen.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Text(
                  'ACTIVE',
                  style: TextStyle(
                    color: AppTheme.successGreen,
                    fontWeight: FontWeight.bold,
                    fontSize: 9.5,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.schedule_rounded, size: 12, color: AppTheme.textMuted),
                      const SizedBox(width: 3),
                      Flexible(
                        child: Text(
                          slot.formattedPlaytime,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppTheme.textSecondary,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Primary Continue Action Button
          PressableScale(
            onTap: () => _launchSlot(slot),
            pressedScale: 0.985,
            child: SizedBox(
              width: double.infinity,
              height: 36,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryOrange,
                  foregroundColor: Colors.black,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                  ),
                ),
                onPressed: () => _launchSlot(slot),
                icon: const Icon(Icons.play_arrow_rounded, size: 18),
                label: const Text(
                  'Continue',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),

          // Compact Secondary Actions: Export, Import, Backups, Delete
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _buildSlotAction(
                icon: Icons.file_upload_outlined,
                label: 'Export',
                onTap: () => _exportSaveSlot(slot),
              ),
              _buildSlotAction(
                icon: Icons.file_download_outlined,
                label: 'Import',
                onTap: () => _importSaveIntoSlot(slot.slotNumber),
              ),
              _buildSlotAction(
                icon: Icons.history_rounded,
                label: 'Backups',
                onTap: () => BackupHistorySheet.show(context, slot),
              ),
              _buildSlotAction(
                icon: Icons.delete_outline_rounded,
                label: 'Delete',
                isDestructive: true,
                onTap: () => _confirmResetSlot(slot),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEmptySlot(SaveSlot slot) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
        border: Border.all(color: AppTheme.cardBorder, width: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top Row: Slot Badge, Empty Badge
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceVariant,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: AppTheme.cardBorder, width: 0.8),
                ),
                child: Text(
                  'SLOT ${slot.slotNumber}',
                  style: const TextStyle(
                    color: AppTheme.textMuted,
                    fontWeight: FontWeight.bold,
                    fontSize: 10,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceVariant,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Text(
                  'EMPTY',
                  style: TextStyle(
                    color: AppTheme.textMuted,
                    fontWeight: FontWeight.bold,
                    fontSize: 9.5,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Actions Row: Start (Primary), Import
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              PressableScale(
                onTap: () => _startNewGameInSlot(slot.slotNumber),
                child: SizedBox(
                  height: 32,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryOrange,
                      foregroundColor: Colors.black,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                      ),
                    ),
                    onPressed: () => _startNewGameInSlot(slot.slotNumber),
                    icon: const Icon(Icons.play_arrow_rounded, size: 16),
                    label: const Text(
                      'Start',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ),
              PressableScale(
                onTap: () => _importSaveIntoSlot(slot.slotNumber),
                child: SizedBox(
                  height: 32,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.textSecondary,
                      side: const BorderSide(color: AppTheme.cardBorder),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                      ),
                    ),
                    onPressed: () => _importSaveIntoSlot(slot.slotNumber),
                    icon: const Icon(Icons.file_download_outlined, size: 14),
                    label: const Text(
                      'Import',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSlotAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool isDestructive = false,
  }) {
    final color = isDestructive ? AppTheme.errorRed : AppTheme.textSecondary;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: isDestructive
              ? AppTheme.errorRed.withValues(alpha: 0.1)
              : AppTheme.surfaceVariant.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
          border: Border.all(
            color: isDestructive
                ? AppTheme.errorRed.withValues(alpha: 0.3)
                : AppTheme.cardBorder,
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
