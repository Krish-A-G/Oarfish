import 'package:flutter/material.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/game.dart';
import '../../../data/models/platform_type.dart';
import '../../../data/models/save_slot.dart';
import '../../../services/emulator_service.dart';
import '../../../services/save_state_service.dart';
import '../../../services/settings_service.dart';
import '../../../widgets/app_loading_indicator.dart';

class QuickMenuDialog extends StatefulWidget {
  final Game game;
  final SaveSlot slot;
  final VoidCallback onQuitToHome;
  final VoidCallback? onCustomizeControls;

  const QuickMenuDialog({
    super.key,
    required this.game,
    required this.slot,
    required this.onQuitToHome,
    this.onCustomizeControls,
  });

  static Future<void> show(
    BuildContext context, {
    required Game game,
    required SaveSlot slot,
    required VoidCallback onQuitToHome,
    VoidCallback? onCustomizeControls,
  }) {
    return showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Quick Menu',
      barrierColor: Colors.black.withValues(alpha: 0.65),
      transitionDuration: const Duration(milliseconds: 220),
      transitionBuilder: (context, anim1, anim2, child) {
        final curved = CurvedAnimation(parent: anim1, curve: Curves.easeOutCubic);
        return ScaleTransition(
          scale: Tween<double>(begin: 0.92, end: 1.0).animate(curved),
          child: FadeTransition(
            opacity: curved,
            child: child,
          ),
        );
      },
      pageBuilder: (context, _, _) => QuickMenuDialog(
        game: game,
        slot: slot,
        onQuitToHome: onQuitToHome,
        onCustomizeControls: onCustomizeControls,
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

  // Navigation mode inside quick menu: main, saveState, loadState, inGameSettings
  String _currentView = 'main';
  List<SaveStateInfo> _states = [];
  bool _isLoadingStates = false;
  bool _isProcessingQuit = false;
  bool _isTransitioningToCustomize = false;

  @override
  void initState() {
    super.initState();
    // Pause emulation while quick menu is open
    _emulatorService.pause();
  }

  @override
  void dispose() {
    // Resume emulation if not exiting or customizing controls
    if (!_isProcessingQuit && !_isTransitioningToCustomize && _emulatorService.isRunning) {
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
    Navigator.of(context).pop(); // Close dialog first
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
    Navigator.of(context).pop(); // Close dialog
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
    // Pause, flush battery save data, stop emulator, release resources
    await _emulatorService.quitWithSaving();
    if (mounted) {
      Navigator.of(context).pop(); // Close quick menu
      widget.onQuitToHome(); // Return directly to Home Screen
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
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380, maxHeight: 520),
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

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header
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
                icon: const Icon(Icons.close_rounded, color: AppTheme.textSecondary, size: 20),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        const SizedBox(height: 12),
        const Divider(height: 1),
        const SizedBox(height: 12),

        // 1. Save State Action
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

        // 2. Load State Action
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

        // 3. Mute / Unmute Toggle
        _buildActionTile(
          icon: isMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
          iconColor: isMuted ? AppTheme.errorRed : AppTheme.successGreen,
          title: isMuted ? 'Unmute' : 'Mute',
          subtitle: 'Sound output',
          trailingBadge: isMuted ? 'MUTED' : 'ON',
          trailingBadgeColor: isMuted ? AppTheme.errorRed : AppTheme.successGreen,
          onTap: () {
            _emulatorService.toggleMute();
            setState(() {});
          },
        ),

        // 4. Fast Forward Toggle
        _buildActionTile(
          icon: Icons.fast_forward_rounded,
          iconColor: isFastForward ? AppTheme.primaryOrange : AppTheme.textSecondary,
          title: 'Speed',
          subtitle: '${_emulatorService.fastForwardSpeed.toStringAsFixed(1)}x',
          trailingBadge: isFastForward ? '${_emulatorService.fastForwardSpeed.toStringAsFixed(1)}x' : '1.0x',
          trailingBadgeColor: isFastForward ? AppTheme.primaryOrange : AppTheme.textSecondary,
          onTap: () {
            _emulatorService.toggleFastForward();
            setState(() {});
          },
        ),

        // 5. Controls (Nintendo DS Only)
        if (widget.game.platform == PlatformType.nds)
          _buildActionTile(
            icon: Icons.tune_rounded,
            iconColor: AppTheme.primaryOrange,
            title: 'Controls',
            subtitle: 'Drag & resize on screen',
            onTap: () {
              _isTransitioningToCustomize = true;
              Navigator.of(context).pop();
              widget.onCustomizeControls?.call();
            },
          ),

        // 6. In-Game Settings
        _buildActionTile(
          icon: Icons.settings_rounded,
          iconColor: AppTheme.textPrimary,
          title: 'Settings',
          subtitle: 'Audio & display',
          onTap: () {
            setState(() => _currentView = 'settings');
          },
        ),

        const SizedBox(height: 6),
        const Divider(height: 1),
        const SizedBox(height: 10),

          // 7. Direct Quit
          ElevatedButton.icon(
            onPressed: _handleQuit,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.errorRed.withValues(alpha: 0.15),
              foregroundColor: AppTheme.errorRed,
              side: BorderSide(color: AppTheme.errorRed.withValues(alpha: 0.5)),
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTheme.radiusSmall)),
            ),
            icon: const Icon(Icons.power_settings_new_rounded, size: 18),
            label: const Text('Quit', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
          ),
        ],
      ),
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
              icon: const Icon(Icons.arrow_back_rounded, color: AppTheme.textPrimary, size: 20),
              onPressed: () => setState(() => _currentView = 'main'),
            ),
            Text(
              isSaving ? 'SAVE STATE (SELECT SLOT)' : 'LOAD STATE (SELECT SLOT)',
              style: const TextStyle(
                color: AppTheme.primaryOrange,
                fontSize: 12,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.0,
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
                  orElse: () => SaveStateInfo(slotNumber: slotNum, filePath: '', exists: false),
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
                        color: info.exists ? AppTheme.primaryOrange.withValues(alpha: 0.4) : AppTheme.cardBorder,
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: info.exists ? AppTheme.primaryOrange : AppTheme.cardBorder,
                            shape: BoxShape.circle,
                          ),
                          child: Center(
                            child: Text(
                              '$slotNum',
                              style: TextStyle(
                                color: info.exists ? Colors.black : AppTheme.textSecondary,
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
                                style: const TextStyle(color: AppTheme.textPrimary, fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                info.exists
                                    ? '${info.formattedSize} • ${info.modifiedTime?.toString().split('.').first ?? ""}'
                                    : 'Empty Slot',
                                style: TextStyle(
                                  color: info.exists ? AppTheme.textSecondary : AppTheme.textSecondary.withValues(alpha: 0.6),
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          isSaving
                              ? Icons.file_upload_outlined
                              : (info.exists ? Icons.file_download_outlined : Icons.lock_outline),
                          size: 18,
                          color: isSaving || canLoad ? AppTheme.primaryOrange : AppTheme.textSecondary.withValues(alpha: 0.4),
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
                icon: const Icon(Icons.arrow_back_rounded, color: AppTheme.textPrimary, size: 20),
                onPressed: () => setState(() => _currentView = 'main'),
              ),
              const Text(
                'GAMEPLAY SETTINGS',
                style: TextStyle(
                  color: AppTheme.primaryOrange,
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.0,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Audio Volume Slider
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Audio Volume', style: TextStyle(color: AppTheme.textPrimary, fontSize: 12, fontWeight: FontWeight.bold)),
              Text('${(_settingsService.audioVolume * 100).toInt()}%', style: const TextStyle(color: AppTheme.primaryOrange, fontSize: 11, fontWeight: FontWeight.bold)),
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

          // Gameplay Brightness Slider
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Display Brightness', style: TextStyle(color: AppTheme.textPrimary, fontSize: 12, fontWeight: FontWeight.bold)),
              Text('${(_settingsService.gameplayBrightness * 100).toInt()}%', style: const TextStyle(color: AppTheme.primaryOrange, fontSize: 11, fontWeight: FontWeight.bold)),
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

          if (widget.game.platform == PlatformType.nds) ...[
            const SizedBox(height: 10),
            // Edit Controls Button (NDS Only)
            OutlinedButton.icon(
              onPressed: () {
                _isTransitioningToCustomize = true;
                Navigator.of(context).pop();
                widget.onCustomizeControls?.call();
              },
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: AppTheme.primaryOrange),
                padding: const EdgeInsets.symmetric(vertical: 10),
              ),
              icon: const Icon(Icons.tune_rounded, size: 16, color: AppTheme.primaryOrange),
              label: const Text('Controls', style: TextStyle(color: AppTheme.primaryOrange, fontSize: 12)),
            ),
          ],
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
                  color: (trailingBadgeColor ?? AppTheme.primaryOrange).withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: (trailingBadgeColor ?? AppTheme.primaryOrange).withValues(alpha: 0.6)),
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
