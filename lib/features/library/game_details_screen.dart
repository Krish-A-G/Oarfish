import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_theme.dart';
import '../../data/database/app_database.dart';
import '../../data/models/game.dart';
import '../../data/models/save_slot.dart';
import '../../data/storage/app_storage_manager.dart';
import '../../services/rom_folder_service.dart';
import '../../services/saf_bridge.dart';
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
  final Future<File?> Function()? importSavePickerOverride;
  final SaveFilePickerDelegate? exportPickerOverride;

  const GameDetailsScreen({
    super.key,
    required this.game,
    this.importSavePickerOverride,
    this.exportPickerOverride,
  });

  @override
  State<GameDetailsScreen> createState() => _GameDetailsScreenState();
}

class _GameDetailsScreenState extends State<GameDetailsScreen> {
  final SaveSlotService _slotService = SaveSlotService();
  final RomFolderService _folderService = RomFolderService();
  final AppDatabase _db = AppDatabase();
  final AppStorageManager _storage = AppStorageManager();

  List<SaveSlot> _slots = [];
  List<String> _refreshWarnings = [];
  bool _isLoading = true;
  bool _isRefreshingInstances = false;
  bool _isAddingInstance = false;
  bool _isLaunching = false;

  @override
  void initState() {
    super.initState();
    _loadSlots();
  }

  Future<void> _loadSlots() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    var slots = await _slotService.getSlotsForGame(widget.game.id);

    // Automatically discover externally placed/renamed `<RomStem> <N>I.<ext>` saves
    // in the ROM's folder upon opening Game Details so existing progress shows "Continue".
    final canScanFolder = widget.game.isSafUri ||
        (widget.game.romPath.isNotEmpty &&
            File(widget.game.romPath).existsSync());
    List<String> warnings = [];
    if (canScanFolder) {
      try {
        final refreshed = await _folderService.refreshInstancesForGame(widget.game);
        slots = refreshed.instances;
        warnings = refreshed.ambiguousWarnings;
      } catch (_) {}
    }

    if (!mounted) return;
    setState(() {
      _slots = slots;
      _refreshWarnings = warnings;
      _isLoading = false;
    });
  }

  Future<void> _refreshInstances() async {
    if (_isRefreshingInstances) return;
    setState(() => _isRefreshingInstances = true);
    try {
      final result = await _folderService.refreshInstancesForGame(widget.game);
      if (!mounted) return;
      setState(() {
        _slots = result.instances;
        _refreshWarnings = result.ambiguousWarnings;
        _isRefreshingInstances = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.ambiguousWarnings.isNotEmpty
                ? result.ambiguousWarnings.first
                : result.newlyDiscoveredCount > 0
                    ? 'Discovered ${result.newlyDiscoveredCount} ${result.newlyDiscoveredCount == 1 ? 'save file' : 'save files'}'
                    : 'Instances synced with ROM folder',
          ),
          backgroundColor: result.ambiguousWarnings.isNotEmpty
              ? AppTheme.warningAmber
              : AppTheme.surfaceElevated,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isRefreshingInstances = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to refresh instances: $e'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
    }
  }

  Future<void> _addInstance() async {
    if (_isAddingInstance) return;
    setState(() => _isAddingInstance = true);
    try {
      final created = await _slotService.addInstance(widget.game);
      final updatedList = await _slotService.getSlotsForGame(widget.game.id);
      if (!mounted) return;
      setState(() {
        _slots = updatedList;
        _isAddingInstance = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Added Instance ${created.slotNumber} (${created.saveFileDisplayName})'),
          backgroundColor: AppTheme.successGreen,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isAddingInstance = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to create instance: $e'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
    }
  }

  int get _totalPlayTimeSeconds {
    return _slots.fold(0, (sum, s) => sum + s.playtimeSeconds);
  }

  String _formatPlayTime(int totalSeconds) {
    if (totalSeconds <= 0) return '0m';
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    if (hours > 0) return '${hours}h ${minutes}m';
    return '${minutes}m';
  }

  Future<void> _launchSlot(SaveSlot slot) async {
    if (_isLaunching) return;
    _isLaunching = true;
    try {
      await _slotService.setActiveInstance(widget.game.id, slot.slotNumber);
      if (!mounted) return;
      await Navigator.of(context).push(
        AppMotion.createPageRoute(
          page: EmulatorScreen(game: widget.game, slot: slot),
        ),
      );
      _loadSlots();
    } finally {
      _isLaunching = false;
    }
  }

  Future<void> _startNewGameInSlot(int slotNumber) async {
    try {
      final slot = await _slotService.startNewGame(
        game: widget.game,
        slotNumber: slotNumber,
      );
      if (mounted) {
        _launchSlot(slot);
      }
    } catch (e) {
      await _loadSlots();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$e'),
            backgroundColor: AppTheme.warningAmber,
          ),
        );
      }
    }
  }

  Future<void> _importSaveIntoSlot(SaveSlot slot) async {
    File? sourceFile;
    if (widget.importSavePickerOverride != null) {
      sourceFile = await widget.importSavePickerOverride!();
    } else {
      final files = await FilePicker.pickFiles(
        type: FileType.any,
        dialogTitle: 'Select .sav or .dsv Battery Save for Instance ${slot.slotNumber}',
      );
      if (files.isNotEmpty && files.single.path != null) {
        sourceFile = File(files.single.path!);
      }
    }

    if (sourceFile == null) return;

    final hasExistingSave =
        slot.isOccupied || await SafBridge.saveExistsAndNonEmpty(slot.batterySavePath);
    if (hasExistingSave) {
      if (!mounted) return;
      final confirmed = await ConfirmDialog.show(
        context,
        title: 'Overwrite Instance ${slot.slotNumber}?',
        message:
            'Replace existing save file ${slot.saveFileDisplayName}? A safety snapshot will be saved in Backups before overwriting.',
        confirmLabel: 'Overwrite',
        isDestructive: true,
      );
      if (!confirmed) return;
    }

    try {
      await _slotService.importSave(
        game: widget.game,
        slotNumber: slot.slotNumber,
        saveFile: sourceFile,
      );
      await _loadSlots();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Imported into Instance ${slot.slotNumber}'),
            backgroundColor: AppTheme.successGreen,
          ),
        );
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
      pickerDelegate: widget.exportPickerOverride,
    );

    if (!mounted) return;
    if (result.isSuccess) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Exported ${result.fileName}'),
          backgroundColor: AppTheme.successGreen,
        ),
      );
    } else if (result.isFailure) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result.errorMessage ?? 'Failed to export save file.'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
    }
  }

  Future<void> _confirmDeleteInstance(SaveSlot slot) async {
    final confirmed = await ConfirmDialog.show(
      context,
      title: 'Delete Instance ${slot.slotNumber}?',
      message:
          'Delete Instance ${slot.slotNumber} and its save file "${slot.saveFileDisplayName}" from your ROM folder? Other instances keep their original numbering.',
      confirmLabel: 'Delete',
      isDestructive: true,
    );

    if (confirmed) {
      try {
        await _slotService.deleteInstance(
          game: widget.game,
          instanceNumber: slot.slotNumber,
          deleteSaveFile: true,
        );
        await _loadSlots();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Deleted Instance ${slot.slotNumber}'),
              backgroundColor: AppTheme.surfaceElevated,
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Failed to delete instance: $e'),
              backgroundColor: AppTheme.errorRed,
            ),
          );
        }
      }
    }
  }

  Future<void> _confirmRemoveFromLibrary() async {
    final confirmed = await ConfirmDialog.show(
      context,
      title: 'Hide from Library?',
      message:
          'Hide "${widget.game.title}" from the library list? Your ROM and save files in the ROM folder will not be deleted.',
      confirmLabel: 'Hide',
    );
    if (confirmed) {
      await _db.setGameInLibrary(widget.game.id, false);
      if (mounted) Navigator.of(context).pop();
    }
  }

  Future<void> _confirmClearAppCache() async {
    final confirmed = await ConfirmDialog.show(
      context,
      title: 'Clear App Cache?',
      message:
          'Clear Oarfish save states, backups, and artwork cache for "${widget.game.title}"? ROM and battery save files in your ROM folder are preserved.',
      confirmLabel: 'Clear',
      isDestructive: true,
    );
    if (confirmed) {
      final gameDir = _storage.getGameDirectory(widget.game.id);
      if (await gameDir.exists()) {
        await gameDir.delete(recursive: true);
      }
      await _db.setGameInLibrary(widget.game.id, false);
      if (mounted) Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final totalPlaytime = _formatPlayTime(_totalPlayTimeSeconds);

    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppTheme.background,
        elevation: 0,
        titleSpacing: 0,
        title: Text(
          widget.game.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: AppTheme.textPrimary,
          ),
        ),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert, color: AppTheme.textSecondary),
            color: AppTheme.surfaceElevated,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
              side: const BorderSide(color: AppTheme.cardBorder),
            ),
            onSelected: (val) async {
              if (val == 'settings') {
                await Navigator.of(context).push(
                  AppMotion.createPageRoute(
                    page: GameSettingsScreen(game: widget.game),
                  ),
                );
              } else if (val == 'refresh') {
                await _refreshInstances();
              } else if (val == 'hide') {
                await _confirmRemoveFromLibrary();
              } else if (val == 'clear_cache') {
                await _confirmClearAppCache();
              }
            },
            itemBuilder: (ctx) => [
              const PopupMenuItem(
                value: 'settings',
                child: Row(
                  children: [
                    Icon(Icons.tune_rounded, color: AppTheme.primaryOrange, size: 18),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Game Settings',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'refresh',
                child: Row(
                  children: [
                    Icon(Icons.refresh_rounded, color: AppTheme.textSecondary, size: 18),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Refresh Instances',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'hide',
                child: Row(
                  children: [
                    Icon(Icons.visibility_off_outlined, color: AppTheme.textSecondary, size: 18),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Remove from Library',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'clear_cache',
                child: Row(
                  children: [
                    Icon(Icons.delete_sweep_outlined, color: AppTheme.errorRed, size: 18),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Clear Cache',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: AppTheme.errorRed, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: _isLoading
            ? const Center(child: CircularProgressIndicator(color: AppTheme.primaryOrange))
            : SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(
                  AppTheme.space16,
                  AppTheme.space8,
                  AppTheme.space16,
                  AppTheme.space24,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 1. Minimal Game Info Header
                    _buildGameInfoCard(totalPlaytime),

                    const SizedBox(height: AppTheme.space20),

                    // 2. Dynamic Save Instances Header + Dedicated Refresh Button
                    Row(
                      children: [
                        const Text(
                          'SAVE INSTANCES',
                          style: TextStyle(
                            color: AppTheme.textSecondary,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.2,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppTheme.surfaceVariant,
                            borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                            border: Border.all(color: AppTheme.cardBorder),
                          ),
                          child: Text(
                            '${_slots.length}',
                            style: const TextStyle(
                              color: AppTheme.textSecondary,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          tooltip: 'Refresh Instances',
                          onPressed: _isRefreshingInstances ? null : _refreshInstances,
                          visualDensity: VisualDensity.compact,
                          icon: _isRefreshingInstances
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppTheme.primaryOrange,
                                  ),
                                )
                              : const Icon(
                                  Icons.refresh_rounded,
                                  color: AppTheme.primaryOrange,
                                  size: 20,
                                ),
                        ),
                      ],
                    ),

                    const SizedBox(height: AppTheme.space8),

                    if (_refreshWarnings.isNotEmpty)
                      Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: AppTheme.space12),
                        padding: const EdgeInsets.all(AppTheme.space12),
                        decoration: BoxDecoration(
                          color: AppTheme.warningAmber.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                          border: Border.all(
                            color: AppTheme.warningAmber.withValues(alpha: 0.45),
                          ),
                        ),
                        child: Text(
                          _refreshWarnings.join('\n'),
                          style: const TextStyle(
                            color: AppTheme.warningAmber,
                            fontSize: 12,
                          ),
                        ),
                      ),

                    // 3. Dynamic Save Instances List
                    if (_slots.isEmpty)
                      Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: AppTheme.space12),
                        padding: const EdgeInsets.all(AppTheme.space16),
                        decoration: BoxDecoration(
                          color: AppTheme.surface,
                          borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                          border: Border.all(color: AppTheme.cardBorder),
                        ),
                        child: const Text(
                          'No save instances.',
                          style: TextStyle(
                            color: AppTheme.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      )
                    else
                      ..._slots.map((slot) => _buildInstanceCard(slot)),

                    // 4. Translucent Orange Rectangular + Add Instance Button
                    const SizedBox(height: 2),
                    _buildAddInstanceButton(),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _buildAddInstanceButton() {
    return PressableScale(
      onTap: _isAddingInstance ? null : _addInstance,
      child: Material(
        color: AppTheme.primaryOrange.withValues(alpha: 0.12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
          side: BorderSide(
            color: AppTheme.primaryOrange.withValues(alpha: 0.45),
            width: 1.0,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
          onTap: _isAddingInstance ? null : _addInstance,
          child: SizedBox(
            width: double.infinity,
            height: 46,
            child: Center(
              child: _isAddingInstance
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppTheme.primaryOrange,
                      ),
                    )
                  : const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.add_rounded,
                          color: AppTheme.primaryOrange,
                          size: 20,
                        ),
                        SizedBox(width: 8),
                        Text(
                          'Add Instance',
                          style: TextStyle(
                            color: AppTheme.primaryOrange,
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.3,
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGameInfoCard(String totalPlaytime) {
    final artworkPath = widget.game.artworkPath;
    final hasArtwork = artworkPath != null &&
        artworkPath.isNotEmpty &&
        File(artworkPath).existsSync();

    return Container(
      padding: const EdgeInsets.all(AppTheme.space12),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
        border: Border.all(color: AppTheme.cardBorder, width: 1.0),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
            child: Hero(
              tag: 'game-artwork-${widget.game.id}',
              child: Container(
                width: 72,
                height: 72,
                color: AppTheme.surfaceVariant,
                child: hasArtwork
                    ? Image.file(
                        File(artworkPath),
                        fit: BoxFit.cover,
                      )
                    : const Icon(
                        Icons.videogame_asset_rounded,
                        color: AppTheme.textMuted,
                        size: 32,
                      ),
              ),
            ),
          ),
          const SizedBox(width: AppTheme.space12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                PlatformBadge(platform: widget.game.platform, small: true),
                const SizedBox(height: 6),
                Text(
                  widget.game.title,
                  style: const TextStyle(
                    color: AppTheme.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    height: 1.25,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    _buildMetaItem(
                      Icons.sd_storage_outlined,
                      '${(widget.game.fileSize / (1024 * 1024)).toStringAsFixed(1)} MB',
                    ),
                    if (widget.game.gameCode != null &&
                        widget.game.gameCode!.isNotEmpty)
                      _buildMetaItem(Icons.tag, widget.game.gameCode!),
                    _buildMetaItem(Icons.schedule, totalPlaytime),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMetaItem(IconData icon, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 12, color: AppTheme.textMuted),
        const SizedBox(width: 4),
        Text(
          label,
          style: const TextStyle(
            color: AppTheme.textSecondary,
            fontSize: 11,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  String? get _latestOccupiedId {
    final occupied = _slots.where((s) => s.isOccupied).toList();
    if (occupied.isEmpty) return null;
    occupied.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return occupied.first.id;
  }

  Widget _buildInstanceCard(SaveSlot slot) {
    final isPrimary = slot.id == _latestOccupiedId;
    return slot.isOccupied
        ? _buildOccupiedInstance(slot, isPrimary: isPrimary)
        : _buildEmptyInstance(slot);
  }

  Widget _buildOccupiedInstance(SaveSlot slot, {required bool isPrimary}) {
    return Container(
      margin: const EdgeInsets.only(bottom: AppTheme.space8),
      padding: const EdgeInsets.all(AppTheme.space12),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
        border: Border.all(
          color: AppTheme.primaryOrange.withValues(alpha: 0.35),
          width: 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: AppTheme.primaryOrange.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                      ),
                      child: Text(
                        'INSTANCE ${slot.slotNumber}',
                        style: const TextStyle(
                          color: AppTheme.primaryOrange,
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ),
                    if (isPrimary)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppTheme.successGreen.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Text(
                          'ACTIVE',
                          style: TextStyle(
                            color: AppTheme.successGreen,
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.timer_outlined, size: 12, color: AppTheme.textMuted),
                  const SizedBox(width: 4),
                  Text(
                    slot.formattedPlaytime,
                    style: const TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 6),

          Text(
            slot.saveFileDisplayName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppTheme.textMuted,
              fontSize: 11,
              fontFamily: 'monospace',
            ),
          ),

          const SizedBox(height: AppTheme.space8),

          PressableScale(
            onTap: () => _launchSlot(slot),
            child: SizedBox(
              width: double.infinity,
              height: 40,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryOrange,
                  foregroundColor: Colors.black,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                  ),
                  elevation: 0,
                ),
                onPressed: () => _launchSlot(slot),
                icon: const Icon(Icons.play_arrow_rounded, size: 18),
                label: const Text(
                  'Continue',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ),

          const SizedBox(height: AppTheme.space8),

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
                onTap: () => _importSaveIntoSlot(slot),
              ),
              _buildSlotAction(
                icon: Icons.history_rounded,
                label: 'Backups',
                onTap: () =>
                    BackupHistorySheet.show(context, slot).then((_) => _loadSlots()),
              ),
              _buildSlotAction(
                icon: Icons.delete_outline_rounded,
                label: 'Delete',
                isDestructive: true,
                onTap: () => _confirmDeleteInstance(slot),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyInstance(SaveSlot slot) {
    return Container(
      margin: const EdgeInsets.only(bottom: AppTheme.space8),
      padding: const EdgeInsets.all(AppTheme.space12),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
        border: Border.all(
          color: AppTheme.cardBorder,
          width: 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: AppTheme.surfaceVariant,
                        borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                      ),
                      child: Text(
                        'INSTANCE ${slot.slotNumber}',
                        style: const TextStyle(
                          color: AppTheme.textSecondary,
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppTheme.surfaceVariant,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const Text(
                        'EMPTY',
                        style: TextStyle(
                          color: AppTheme.textMuted,
                          fontSize: 9,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Delete Instance ${slot.slotNumber}',
                onPressed: () => _confirmDeleteInstance(slot),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                padding: EdgeInsets.zero,
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  size: 16,
                  color: AppTheme.textMuted,
                ),
              ),
            ],
          ),

          const SizedBox(height: 4),

          Text(
            slot.saveFileDisplayName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppTheme.textMuted,
              fontSize: 11,
              fontFamily: 'monospace',
            ),
          ),

          const SizedBox(height: AppTheme.space8),

          Row(
            children: [
              Expanded(
                child: PressableScale(
                  onTap: () => _startNewGameInSlot(slot.slotNumber),
                  child: SizedBox(
                    height: 38,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryOrange,
                        foregroundColor: Colors.black,
                        padding: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                        ),
                        elevation: 0,
                      ),
                      onPressed: () => _startNewGameInSlot(slot.slotNumber),
                      icon: const Icon(Icons.play_arrow_rounded, size: 17),
                      label: const Text(
                        'Start',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: PressableScale(
                  onTap: () => _importSaveIntoSlot(slot),
                  child: SizedBox(
                    height: 38,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.textPrimary,
                        side: const BorderSide(color: AppTheme.cardBorder),
                        padding: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                        ),
                      ),
                      onPressed: () => _importSaveIntoSlot(slot),
                      icon: const Icon(Icons.file_download_outlined, size: 16),
                      label: const Text(
                        'Import',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      ),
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
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: AppTheme.surfaceElevated,
          borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
          border: Border.all(
            color: isDestructive
                ? AppTheme.errorRed.withValues(alpha: 0.35)
                : AppTheme.cardBorder,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 5),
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
