import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/control_layout_config.dart';
import '../../data/models/game.dart';
import '../../data/models/game_settings.dart';
import '../../data/models/platform_type.dart';
import '../../services/game_profile_service.dart';
import '../../services/game_settings_service.dart';
import '../../services/settings_service.dart';
import '../../widgets/confirm_dialog.dart';
import '../../widgets/control_layout_editor.dart';
import '../../widgets/glass_card.dart';

class GameSettingsScreen extends StatefulWidget {
  final Game game;

  const GameSettingsScreen({super.key, required this.game});

  @override
  State<GameSettingsScreen> createState() => _GameSettingsScreenState();
}

class _GameSettingsScreenState extends State<GameSettingsScreen> {
  final GameSettingsService _gameSettingsService = GameSettingsService();
  final SettingsService _globalSettings = SettingsService();
  final GameProfileService _profileService = GameProfileService();

  late GameSettings _settings;
  late ResolvedGameSettings _resolved;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final settings = await _gameSettingsService.getSettings(widget.game.id);
    final resolved = await _gameSettingsService.getResolvedSettings(
      widget.game.id,
      globalSettings: _globalSettings,
      game: widget.game,
    );
    if (mounted) {
      setState(() {
        _settings = settings;
        _resolved = resolved;
        _isLoading = false;
      });
    }
  }

  Future<void> _saveSettings(GameSettings newSettings) async {
    await _gameSettingsService.saveSettings(newSettings);
    await _loadSettings();
  }

  Future<void> _openControlLayoutEditor() async {
    await ControlLayoutEditor.show(
      context,
      platform: widget.game.platform,
      game: widget.game,
      layoutMode: _resolved.controlLayoutMode,
    );
    await _loadSettings();
  }

  Future<void> _confirmResetControls() async {
    final mode = _resolved.controlLayoutMode;
    final confirmed = await ConfirmDialog.show(
      context,
      title: 'Reset ${mode.displayName}?',
      message:
          'Restore ${mode.displayName} controls for "${widget.game.title}" to default?',
      confirmLabel: 'Reset Controls',
      isDestructive: true,
    );

    if (confirmed && mounted) {
      await _gameSettingsService.resetControlLayout(widget.game.id, mode: mode);
      await _loadSettings();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${mode.displayName} layout restored to default'),
          backgroundColor: AppTheme.surfaceElevated,
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _confirmResetAllGameSettings() async {
    final confirmed = await ConfirmDialog.show(
      context,
      title: 'Reset All Settings for this Game?',
      message:
          'Reset all controls, audio, screen layout, and emulation speed settings for "${widget.game.title}" back to global defaults?',
      confirmLabel: 'Reset All Settings',
      isDestructive: true,
    );

    if (confirmed && mounted) {
      await _gameSettingsService.resetSettings(widget.game.id);
      await _loadSettings();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('All game settings reset to defaults'),
          backgroundColor: AppTheme.successGreen,
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isNds = widget.game.platform == PlatformType.nds;
    final recommendation = _profileService.getRecommendation(widget.game);

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.game.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator(color: AppTheme.primaryOrange))
          : ListView(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              children: [
                // 1. Controls Customization (Nintendo DS Only — preserves GBA isolation)
                if (isNds) ...[
                  _buildSectionHeader('CONTROLS'),
                  GlassCard(
                    backgroundColor: AppTheme.surfaceElevated,
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      children: [
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: _openControlLayoutEditor,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTheme.primaryOrange,
                              foregroundColor: Colors.black,
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                              ),
                            ),
                            icon: const Icon(Icons.tune_rounded, size: 16),
                            label: const Text(
                              'Customize Controls',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                            ),
                          ),
                        ),
                        if (_settings.hasCustomControls) ...[
                          const SizedBox(width: 8),
                          OutlinedButton(
                            onPressed: _confirmResetControls,
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: AppTheme.cardBorder),
                              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                              ),
                            ),
                            child: const Text(
                              'Reset Layout',
                              style: TextStyle(color: AppTheme.mutedOrange, fontSize: 12),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                ],

                // 2. Control Layout Profile Section (All games)
                _buildSectionHeader('INPUT PROFILE'),
                GlassCard(
                  backgroundColor: AppTheme.surfaceElevated,
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Control Layout',
                                  style: TextStyle(
                                    color: AppTheme.textPrimary,
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                Text(
                                  _resolved.isUsingPerGameLayoutMode
                                      ? 'Per-game override'
                                      : (recommendation.isConfident
                                          ? 'Global / ${recommendation.reason}'
                                          : 'Using Global Default'),
                                  style: const TextStyle(color: AppTheme.textSecondary, fontSize: 11),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          DropdownButton<ControlLayoutMode>(
                            value: _resolved.controlLayoutMode,
                            dropdownColor: AppTheme.surfaceElevated,
                            underline: const SizedBox.shrink(),
                            style: const TextStyle(
                              color: AppTheme.primaryOrange,
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                            items: ControlLayoutMode.values
                                .map((m) => DropdownMenuItem(value: m, child: Text(m.displayName)))
                                .toList(),
                            onChanged: (val) {
                              if (val != null) {
                                _saveSettings(_settings.copyWith(controlLayoutMode: val));
                              }
                            },
                          ),
                        ],
                      ),
                      if (_resolved.isUsingPerGameLayoutMode)
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: () =>
                                _saveSettings(_settings.copyWith(clearControlLayoutMode: true)),
                            child: const Text(
                              'Use Global Default',
                              style: TextStyle(color: AppTheme.textSecondary, fontSize: 11),
                            ),
                          ),
                        ),
                      if (_resolved.controlLayoutMode != ControlLayoutMode.classic) ...[
                        const Divider(),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Flexible(
                              child: Text('POV Target', style: TextStyle(color: AppTheme.textPrimary, fontSize: 13, fontWeight: FontWeight.bold)),
                            ),
                            DropdownButton<PovMappingMode>(
                              value: _resolved.povMappingMode,
                              dropdownColor: AppTheme.surfaceElevated,
                              underline: const SizedBox.shrink(),
                              style: const TextStyle(color: AppTheme.primaryOrange, fontWeight: FontWeight.bold, fontSize: 12),
                              items: PovMappingMode.values
                                  .map((m) => DropdownMenuItem(value: m, child: Text(m.displayName)))
                                  .toList(),
                              onChanged: (val) {
                                if (val != null) {
                                  _saveSettings(_settings.copyWith(povMappingMode: val));
                                }
                              },
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),

                const SizedBox(height: 18),

                // 3. Screen Layout Section
                _buildSectionHeader('SCREEN'),
                GlassCard(
                  backgroundColor: AppTheme.surfaceElevated,
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Flexible(
                            child: Text(
                              'Orientation',
                              style: TextStyle(
                                color: AppTheme.textPrimary,
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          DropdownButton<String>(
                            value: _settings.orientation ?? 'auto',
                            dropdownColor: AppTheme.surfaceElevated,
                            underline: const SizedBox.shrink(),
                            style: const TextStyle(
                              color: AppTheme.primaryOrange,
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                            items: const [
                              DropdownMenuItem(value: 'auto', child: Text('Default (Auto)')),
                              DropdownMenuItem(value: 'portrait', child: Text('Portrait')),
                              DropdownMenuItem(value: 'landscape', child: Text('Landscape')),
                            ],
                            onChanged: (val) {
                              if (val != null) {
                                _saveSettings(_settings.copyWith(
                                  orientation: val == 'auto' ? null : val,
                                  clearOrientation: val == 'auto',
                                ));
                              }
                            },
                          ),
                        ],
                      ),

                      if (isNds) ...[
                        const Divider(),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Flexible(
                              child: Text(
                                'DS Screens',
                                style: TextStyle(
                                  color: AppTheme.textPrimary,
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            DropdownButton<String>(
                              value: _settings.ndsScreenLayout ?? 'vertical',
                              dropdownColor: AppTheme.surfaceElevated,
                              underline: const SizedBox.shrink(),
                              style: const TextStyle(
                                color: AppTheme.primaryOrange,
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                              ),
                              items: const [
                                DropdownMenuItem(value: 'vertical', child: Text('Vertical')),
                                DropdownMenuItem(value: 'horizontal', child: Text('Side-by-Side')),
                                DropdownMenuItem(value: 'topOnly', child: Text('Top Screen')),
                                DropdownMenuItem(value: 'bottomOnly', child: Text('Touchscreen')),
                              ],
                              onChanged: (val) {
                                if (val != null) {
                                  _saveSettings(_settings.copyWith(ndsScreenLayout: val));
                                }
                              },
                            ),
                          ],
                        ),
                      ],

                      const Divider(),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Flexible(
                            child: Text(
                              'Scaling',
                              style: TextStyle(
                                color: AppTheme.textPrimary,
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          DropdownButton<String>(
                            value: _settings.screenScale ?? 'fit',
                            dropdownColor: AppTheme.surfaceElevated,
                            underline: const SizedBox.shrink(),
                            style: const TextStyle(
                              color: AppTheme.primaryOrange,
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                            items: const [
                              DropdownMenuItem(value: 'fit', child: Text('Fit Aspect')),
                              DropdownMenuItem(value: 'pixelPerfect', child: Text('1x Integer')),
                              DropdownMenuItem(value: 'stretch', child: Text('Stretch')),
                            ],
                            onChanged: (val) {
                              if (val != null) {
                                _saveSettings(_settings.copyWith(screenScale: val));
                              }
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 18),

                // 4. Audio Section
                _buildSectionHeader('AUDIO'),
                GlassCard(
                  backgroundColor: AppTheme.surfaceElevated,
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Flexible(
                            child: Text(
                              'Volume',
                              style: TextStyle(
                                color: AppTheme.textPrimary,
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          Text(
                            _settings.audioVolume != null
                                ? '${(_settings.audioVolume! * 100).toInt()}%'
                                : '${(_globalSettings.audioVolume * 100).toInt()}% (Global)',
                            style: TextStyle(
                              color: _settings.audioVolume != null
                                  ? AppTheme.primaryOrange
                                  : AppTheme.textSecondary,
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                      Slider(
                        value: _settings.audioVolume ?? _globalSettings.audioVolume,
                        min: 0.0,
                        max: 1.0,
                        activeColor: AppTheme.primaryOrange,
                        inactiveColor: AppTheme.surfaceVariant,
                        onChanged: (val) {
                          _saveSettings(_settings.copyWith(audioVolume: val));
                        },
                      ),
                      if (_settings.audioVolume != null)
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: () {
                              _saveSettings(_settings.copyWith(clearAudioVolume: true));
                            },
                            child: const Text(
                              'Use Global Volume',
                              style: TextStyle(color: AppTheme.textSecondary, fontSize: 11),
                            ),
                          ),
                        ),
                      const Divider(),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'Mute',
                          style: TextStyle(
                            color: AppTheme.textPrimary,
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                          ),
                        ),
                        value: _settings.isMuted ?? false,
                        activeThumbColor: AppTheme.primaryOrange,
                        onChanged: (val) {
                          _saveSettings(_settings.copyWith(isMuted: val));
                        },
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 18),

                // 5. Speed Section
                _buildSectionHeader('SPEED'),
                GlassCard(
                  backgroundColor: AppTheme.surfaceElevated,
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Flexible(
                            child: Text(
                              'Fast-Forward Speed',
                              style: TextStyle(
                                color: AppTheme.textPrimary,
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          DropdownButton<double>(
                            value: _settings.fastForwardSpeed ?? _globalSettings.defaultFastForwardSpeed,
                            dropdownColor: AppTheme.surfaceElevated,
                            underline: const SizedBox.shrink(),
                            style: const TextStyle(
                              color: AppTheme.primaryOrange,
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                            items: const [
                              DropdownMenuItem(value: 1.0, child: Text('1.0x (Normal)')),
                              DropdownMenuItem(value: 1.5, child: Text('1.5x')),
                              DropdownMenuItem(value: 2.0, child: Text('2.0x')),
                              DropdownMenuItem(value: 3.0, child: Text('3.0x')),
                              DropdownMenuItem(value: 4.0, child: Text('4.0x')),
                              DropdownMenuItem(value: 8.0, child: Text('8.0x')),
                            ],
                            onChanged: (val) {
                              if (val != null) {
                                _saveSettings(_settings.copyWith(fastForwardSpeed: val));
                              }
                            },
                          ),
                        ],
                      ),
                      if (isNds) ...[
                        const Divider(),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text(
                            'Touch Calibration HUD',
                            style: TextStyle(
                              color: AppTheme.textPrimary,
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                          value: _settings.showTouchCalibration ?? false,
                          activeThumbColor: AppTheme.primaryOrange,
                          onChanged: (val) {
                            _saveSettings(_settings.copyWith(showTouchCalibration: val));
                          },
                        ),
                      ],
                    ],
                  ),
                ),

                const SizedBox(height: 24),

                // 6. Reset All Settings
                OutlinedButton.icon(
                  onPressed: _confirmResetAllGameSettings,
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: AppTheme.errorRed.withValues(alpha: 0.5)),
                    foregroundColor: AppTheme.errorRed,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                    ),
                  ),
                  icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                  label: const Text(
                    'Reset All Settings',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                ),

                const SizedBox(height: 24),
              ],
            ),
    );
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title,
        style: const TextStyle(
          color: AppTheme.textMuted,
          fontSize: 11,
          fontWeight: FontWeight.bold,
          letterSpacing: 1.2,
        ),
      ),
    );
  }
}
