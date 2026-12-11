import 'package:flutter/material.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/control_layout_config.dart';
import '../../../data/models/game.dart';
import '../../../data/models/save_slot.dart';
import '../../../services/emulator_service.dart';
import '../../../services/game_settings_service.dart';
import '../../../services/save_state_service.dart';
import '../../../services/settings_service.dart';
import '../../../widgets/app_loading_indicator.dart';

class QuickMenuDialog extends StatefulWidget {
  final Game game;
  final SaveSlot slot;
  final VoidCallback onQuitToHome;
  final VoidCallback? onCustomizeControls;
  final VoidCallback? onControlConfigChanged;

  const QuickMenuDialog({
    super.key,
    required this.game,
    required this.slot,
    required this.onQuitToHome,
    this.onCustomizeControls,
    this.onControlConfigChanged,
  });

  static Future<void> show(
    BuildContext context, {
    required Game game,
    required SaveSlot slot,
    required VoidCallback onQuitToHome,
    VoidCallback? onCustomizeControls,
    VoidCallback? onControlConfigChanged,
  }) {
    return showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Quick Menu',
      barrierColor: Colors.black.withValues(alpha: 0.65),
      transitionDuration: const Duration(milliseconds: 220),
      transitionBuilder: (context, anim1, anim2, child) {
        final curved = CurvedAnimation(
          parent: anim1,
          curve: Curves.easeOutCubic,
        );
        return ScaleTransition(
          scale: Tween<double>(begin: 0.92, end: 1.0).animate(curved),
          child: FadeTransition(opacity: curved, child: child),
        );
      },
      pageBuilder: (context, _, _) => QuickMenuDialog(
        game: game,
        slot: slot,
        onQuitToHome: onQuitToHome,
        onCustomizeControls: onCustomizeControls,
        onControlConfigChanged: onControlConfigChanged,
      ),
    );
  }

  @override
  State<QuickMenuDialog> createState() => _QuickMenuDialogState();
}

class _QuickMenuDialogState extends State<QuickMenuDialog> {
  final EmulatorService _emulatorService = EmulatorService();
  final SaveStateService _saveStateService = SaveStateService();
  final SettingsService _settingsService = SettingsService();
  final GameSettingsService _gameSettingsService = GameSettingsService();

  // Navigation mode inside quick menu: main, saveState, loadState, settings
  String _currentView = 'main';
  List<SaveStateInfo> _states = [];
  bool _isLoadingStates = false;
  bool _isProcessingQuit = false;
  bool _isTransitioningToCustomize = false;

  ResolvedGameSettings? _resolvedSettings;

  @override
  void initState() {
    super.initState();
    _emulatorService.pause();
    _loadResolvedGameSettings();
  }

  Future<void> _loadResolvedGameSettings() async {
    final resolved = await _gameSettingsService.getResolvedSettings(
      widget.game.id,
      globalSettings: _settingsService,
      game: widget.game,
    );
    if (mounted) {
      setState(() {
        _resolvedSettings = resolved;
      });
    }
  }

  @override
  void dispose() {
    if (!_isProcessingQuit &&
        !_isTransitioningToCustomize &&
        _emulatorService.isRunning) {
      _emulatorService.resume();
    }
    super.dispose();
  }

  Future<void> _loadStateSlots() async {
    setState(() => _isLoadingStates = true);
    final states = await _saveStateService.listSaveStates(
      gameId: widget.game.id,
      targetPlatform: widget.game.platform,
    );
    if (mounted) {
      setState(() {
        _states = states;
        _isLoadingStates = false;
      });
    }
  }

  Future<void> _handleSaveState(int slotNumber) async {
    Navigator.of(context).pop();
    final success = await _emulatorService.saveState(slotNumber);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            success
                ? 'State saved to Slot $slotNumber successfully!'
                : 'Failed to capture state for Slot $slotNumber.',
          ),
          backgroundColor: success ? AppTheme.successGreen : AppTheme.errorRed,
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _handleLoadState(SaveStateInfo info) async {
    if (!info.exists || !info.isCompatible) return;
    Navigator.of(context).pop();
    final success = await _emulatorService.loadState(info.slotNumber);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            success
                ? 'State restored from Slot ${info.slotNumber} successfully!'
                : 'Failed to restore state from Slot ${info.slotNumber}.',
          ),
          backgroundColor: success ? AppTheme.successGreen : AppTheme.errorRed,
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _handleQuit() async {
    setState(() => _isProcessingQuit = true);
    final savedOk = await _emulatorService.quitWithSaving();
    if (mounted) {
      if (!savedOk) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _emulatorService.lastSaveError ??
                  'Warning: Battery save flush failed during quit.',
            ),
            backgroundColor: AppTheme.errorRed,
          ),
        );
      }
      Navigator.of(context).pop();
      widget.onQuitToHome();
    }
  }

  Future<void> _updateLayoutMode(ControlLayoutMode? mode) async {
    await _gameSettingsService.saveControlLayoutMode(widget.game.id, mode);
    await _loadResolvedGameSettings();
    widget.onControlConfigChanged?.call();
  }

  Future<void> _resetActiveLayout() async {
    final activeMode =
        _resolvedSettings?.controlLayoutMode ??
        _settingsService.defaultControlLayoutMode;
    await _gameSettingsService.resetControlLayout(widget.game.id, mode: activeMode);
    await _loadResolvedGameSettings();
    widget.onControlConfigChanged?.call();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${activeMode.displayName} layout reset to default'),
          backgroundColor: AppTheme.surfaceElevated,
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppTheme.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
        side: const BorderSide(color: AppTheme.cardBorder, width: 1.2),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400, maxHeight: 540),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: _isProcessingQuit
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 40),
                  child: AppLoadingIndicator(
                    size: LoadingSize.medium,
                    label: 'Flushing save data and exiting...',
                  ),
                )
              : _buildCurrentView(),
        ),
      ),
    );
  }

  Widget _buildCurrentView() {
    switch (_currentView) {
      case 'saveState':
        return _buildStateSlotsView(isSaving: true);
      case 'loadState':
        return _buildStateSlotsView(isSaving: false);
      case 'controls':
        return _buildControlsView();
      case 'settings':
        return _buildInGameSettingsView();
      case 'main':
      default:
        return _buildMainMenuView();
    }
  }

  Widget _buildMainMenuView() {
    final isFastForward = _emulatorService.fastForwardSpeed > 1.0;
    final isMuted = _emulatorService.isMuted;
    final activeLayoutMode =
        _resolvedSettings?.controlLayoutMode ??
        _settingsService.defaultControlLayoutMode;
    final fastForwardTarget = (_resolvedSettings?.fastForwardSpeed ?? 1.0) > 1.0
        ? _resolvedSettings!.fastForwardSpeed
        : 2.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'MENU',
                    style: TextStyle(
                      color: AppTheme.primaryOrange,
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${widget.game.title} (Slot ${widget.slot.slotNumber})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppTheme.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(
                Icons.close_rounded,
                color: AppTheme.textSecondary,
                size: 20,
              ),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
        const SizedBox(height: 8),
        const Divider(height: 1),
        const SizedBox(height: 6),
        Flexible(
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildActionTile(
                  icon: Icons.save_rounded,
                  iconColor: AppTheme.primaryOrange,
                  title: 'Save State',
                  subtitle: 'Capture slot snapshot',
                  onTap: () {
                    _loadStateSlots();
                    setState(() => _currentView = 'saveState');
                  },
                ),

                _buildActionTile(
                  icon: Icons.restore_rounded,
                  iconColor: AppTheme.textPrimary,
                  title: 'Load State',
                  subtitle: 'Restore snapshot',
                  onTap: () {
                    _loadStateSlots();
                    setState(() => _currentView = 'loadState');
                  },
                ),

                _buildActionTile(
                  icon: isMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                  iconColor: isMuted ? AppTheme.errorRed : AppTheme.successGreen,
                  title: isMuted ? 'Unmute' : 'Mute',
                  subtitle: 'Sound output',
                  trailingBadge: isMuted ? 'MUTED' : 'ON',
                  trailingBadgeColor: isMuted
                      ? AppTheme.errorRed
                      : AppTheme.successGreen,
                  onTap: () {
                    _emulatorService.toggleMute();
                    setState(() {});
                  },
                ),

                _buildActionTile(
                  icon: Icons.fast_forward_rounded,
                  iconColor: isFastForward
                      ? AppTheme.primaryOrange
                      : AppTheme.textSecondary,
                  title: 'Speed',
                  subtitle:
                      '${_emulatorService.fastForwardSpeed.toStringAsFixed(1)}x',
                  trailingBadge:
                      '${_emulatorService.fastForwardSpeed.toStringAsFixed(1)}x',
                  trailingBadgeColor: isFastForward
                      ? AppTheme.primaryOrange
                      : AppTheme.textSecondary,
                  onTap: () {
                    _emulatorService.toggleFastForward(targetSpeed: fastForwardTarget);
                    setState(() {});
                  },
                ),

                _buildActionTile(
                  icon: Icons.tune_rounded,
                  iconColor: AppTheme.primaryOrange,
                  title: 'Controls',
                  subtitle: activeLayoutMode.displayName,
                  onTap: () {
                    setState(() => _currentView = 'controls');
                  },
                ),

                _buildActionTile(
                  icon: Icons.settings_rounded,
                  iconColor: AppTheme.textPrimary,
                  title: 'Settings',
                  subtitle: 'Audio & display',
                  onTap: () {
                    setState(() => _currentView = 'settings');
                  },
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        const Divider(height: 1),
        const SizedBox(height: 8),
        ElevatedButton.icon(
          onPressed: _handleQuit,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.errorRed.withValues(alpha: 0.15),
            foregroundColor: AppTheme.errorRed,
            side: BorderSide(color: AppTheme.errorRed.withValues(alpha: 0.5)),
            padding: const EdgeInsets.symmetric(vertical: 11),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
            ),
          ),
          icon: const Icon(Icons.power_settings_new_rounded, size: 18),
          label: const Text(
            'Quit',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
          ),
        ),
      ],
    );
  }

  Widget _buildStateSlotsView({required bool isSaving}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconButton(
              icon: const Icon(
                Icons.arrow_back_rounded,
                color: AppTheme.textPrimary,
                size: 20,
              ),
              onPressed: () => setState(() => _currentView = 'main'),
            ),
            Expanded(
              child: Text(
                isSaving
                    ? 'SAVE STATE (SELECT SLOT)'
                    : 'LOAD STATE (SELECT SLOT)',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppTheme.primaryOrange,
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.0,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (_isLoadingStates)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 30),
            child: AppLoadingIndicator(size: LoadingSize.medium),
          )
        else
          Flexible(
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: 5,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final slotNum = index + 1;
                final info = _states.firstWhere(
                  (s) => s.slotNumber == slotNum,
                  orElse: () => SaveStateInfo(
                    slotNumber: slotNum,
                    filePath: '',
                    exists: false,
                  ),
                );

                final canLoad = !isSaving && info.exists && info.isCompatible;

                return InkWell(
                  onTap: () {
                    if (isSaving) {
                      _handleSaveState(slotNum);
                    } else if (canLoad) {
                      _handleLoadState(info);
                    }
                  },
                  borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceVariant.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                      border: Border.all(
                        color: info.exists
                            ? AppTheme.primaryOrange.withValues(alpha: 0.4)
                            : AppTheme.cardBorder,
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: info.exists
                                ? AppTheme.primaryOrange
                                : AppTheme.cardBorder,
                            shape: BoxShape.circle,
                          ),
                          child: Center(
                            child: Text(
                              '$slotNum',
                              style: TextStyle(
                                color: info.exists
                                    ? Colors.black
                                    : AppTheme.textSecondary,
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'State Slot $slotNum',
                                style: const TextStyle(
                                  color: AppTheme.textPrimary,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                info.exists
                                    ? '${info.formattedSize} • ${info.modifiedTime?.toString().split('.').first ?? ""}'
                                    : 'Empty Slot',
                                style: TextStyle(
                                  color: info.exists
                                      ? AppTheme.textSecondary
                                      : AppTheme.textSecondary.withValues(
                                          alpha: 0.6,
                                        ),
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          isSaving
                              ? Icons.file_upload_outlined
                              : (info.exists
                                    ? Icons.file_download_outlined
                                    : Icons.lock_outline),
                          size: 18,
                          color: isSaving || canLoad
                              ? AppTheme.primaryOrange
                              : AppTheme.textSecondary.withValues(alpha: 0.4),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  Widget _buildControlsView() {
    final resolved = _resolvedSettings;
    final activeMode =
        resolved?.controlLayoutMode ??
        _settingsService.defaultControlLayoutMode;
    final isOverride = resolved?.isUsingPerGameLayoutMode == true;
    final usesJoystick = activeMode != ControlLayoutMode.classic;

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton(
                icon: const Icon(
                  Icons.arrow_back_rounded,
                  color: AppTheme.textPrimary,
                  size: 20,
                ),
                onPressed: () => setState(() => _currentView = 'main'),
              ),
              const Expanded(
                child: Text(
                  'CONTROLS',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppTheme.primaryOrange,
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.0,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: isOverride
                      ? AppTheme.primaryOrange.withValues(alpha: 0.15)
                      : AppTheme.surfaceVariant,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(
                    color: isOverride
                        ? AppTheme.primaryOrange.withValues(alpha: 0.6)
                        : AppTheme.cardBorder,
                  ),
                ),
                child: Text(
                  isOverride ? 'Game Override' : 'Global Default',
                  style: TextStyle(
                    color: isOverride
                        ? AppTheme.primaryOrange
                        : AppTheme.textSecondary,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          const Text(
            'Active Layout',
            style: TextStyle(
              color: AppTheme.textSecondary,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          ...ControlLayoutMode.values.map((mode) {
            final selected = activeMode == mode;
            final label = mode == ControlLayoutMode.povJoystick
                ? 'Single POV Joystick + Movement Buttons'
                : mode.displayName;
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: InkWell(
                onTap: () => _updateLayoutMode(mode),
                borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: selected
                        ? AppTheme.primaryOrange.withValues(alpha: 0.16)
                        : AppTheme.surfaceVariant,
                    borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                    border: Border.all(
                      color: selected
                          ? AppTheme.primaryOrange
                          : AppTheme.cardBorder,
                      width: selected ? 1.4 : 1.0,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        selected
                            ? Icons.radio_button_checked_rounded
                            : Icons.radio_button_off_rounded,
                        size: 16,
                        color: selected
                            ? AppTheme.primaryOrange
                            : AppTheme.textMuted,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: selected
                                ? AppTheme.textPrimary
                                : AppTheme.textSecondary,
                            fontSize: 12,
                            fontWeight: selected
                                ? FontWeight.bold
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),

          const SizedBox(height: 6),
          ElevatedButton.icon(
            onPressed: () {
              _isTransitioningToCustomize = true;
              Navigator.of(context).pop();
              widget.onCustomizeControls?.call();
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryOrange,
              foregroundColor: Colors.black,
              padding: const EdgeInsets.symmetric(vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
              ),
            ),
            icon: const Icon(Icons.edit_rounded, size: 16),
            label: const Text(
              'Edit Layout',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _resetActiveLayout,
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: AppTheme.cardBorder),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),
                  ),
                  child: const Text(
                    'Reset Layout',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppTheme.mutedOrange,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: isOverride ? () => _updateLayoutMode(null) : null,
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: AppTheme.cardBorder),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),
                  ),
                  child: Text(
                    'Restore Global Default',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isOverride
                          ? AppTheme.textPrimary
                          : AppTheme.textMuted,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),

          if (usesJoystick && resolved != null) ...[
            const SizedBox(height: 8),
            const Divider(),
            if (activeMode == ControlLayoutMode.dualJoystick) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Move Dead Zone',
                    style: TextStyle(
                      color: AppTheme.textPrimary,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    '${(resolved.movementDeadZone * 100).toInt()}%',
                    style: const TextStyle(
                      color: AppTheme.primaryOrange,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
              Slider(
                value: resolved.movementDeadZone,
                min: 0.05,
                max: 0.40,
                activeColor: AppTheme.primaryOrange,
                inactiveColor: AppTheme.surfaceVariant,
                onChanged: (val) async {
                  await _gameSettingsService.saveSettings(
                    resolved.rawGameSettings.copyWith(movementDeadZone: val),
                  );
                  await _loadResolvedGameSettings();
                  widget.onControlConfigChanged?.call();
                },
              ),
            ],
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'POV Sensitivity',
                  style: TextStyle(
                    color: AppTheme.textPrimary,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  '${resolved.povSensitivity.toStringAsFixed(1)}x',
                  style: const TextStyle(
                    color: AppTheme.primaryOrange,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            Slider(
              value: resolved.povSensitivity,
              min: 0.5,
              max: 2.0,
              activeColor: AppTheme.primaryOrange,
              inactiveColor: AppTheme.surfaceVariant,
              onChanged: (val) async {
                await _gameSettingsService.saveSettings(
                  resolved.rawGameSettings.copyWith(povSensitivity: val),
                );
                await _loadResolvedGameSettings();
                widget.onControlConfigChanged?.call();
              },
            ),
            Row(
              children: [
                const Text(
                  'POV Target',
                  style: TextStyle(
                    color: AppTheme.textPrimary,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButton<PovMappingMode>(
                    isExpanded: true,
                    value: resolved.povMappingMode,
                    dropdownColor: AppTheme.surfaceElevated,
                    underline: const SizedBox.shrink(),
                    style: const TextStyle(
                      color: AppTheme.primaryOrange,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                    items: PovMappingMode.values
                        .map(
                          (m) => DropdownMenuItem(
                            value: m,
                            child: Text(
                              m.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (val) async {
                      if (val != null) {
                        await _gameSettingsService.saveSettings(
                          resolved.rawGameSettings.copyWith(povMappingMode: val),
                        );
                        await _loadResolvedGameSettings();
                        widget.onControlConfigChanged?.call();
                      }
                    },
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildInGameSettingsView() {
    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton(
                icon: const Icon(
                  Icons.arrow_back_rounded,
                  color: AppTheme.textPrimary,
                  size: 20,
                ),
                onPressed: () => setState(() => _currentView = 'main'),
              ),
              const Expanded(
                child: Text(
                  'GAMEPLAY SETTINGS',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppTheme.primaryOrange,
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.0,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Audio Volume',
                style: TextStyle(
                  color: AppTheme.textPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                '${(_settingsService.audioVolume * 100).toInt()}%',
                style: const TextStyle(
                  color: AppTheme.primaryOrange,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          Slider(
            value: _settingsService.audioVolume,
            min: 0.0,
            max: 1.0,
            activeColor: AppTheme.primaryOrange,
            inactiveColor: AppTheme.surfaceVariant,
            onChanged: (val) {
              _settingsService.setAudioVolume(val);
              setState(() {});
            },
          ),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Display Brightness',
                style: TextStyle(
                  color: AppTheme.textPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                '${(_settingsService.gameplayBrightness * 100).toInt()}%',
                style: const TextStyle(
                  color: AppTheme.primaryOrange,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          Slider(
            value: _settingsService.gameplayBrightness,
            min: 0.2,
            max: 1.0,
            activeColor: AppTheme.primaryOrange,
            inactiveColor: AppTheme.surfaceVariant,
            onChanged: (val) {
              _settingsService.setGameplayBrightness(val);
              setState(() {});
            },
          ),
        ],
      ),
    );
  }

  Widget _buildActionTile({
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    String? trailingBadge,
    Color? trailingBadgeColor,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        child: Row(
          children: [
            Icon(icon, color: iconColor, size: 22),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: AppTheme.textPrimary,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
            if (trailingBadge != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: (trailingBadgeColor ?? AppTheme.primaryOrange)
                      .withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(
                    color: (trailingBadgeColor ?? AppTheme.primaryOrange)
                        .withValues(alpha: 0.6),
                  ),
                ),
                child: Text(
                  trailingBadge,
                  style: TextStyle(
                    color: trailingBadgeColor ?? AppTheme.primaryOrange,
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
