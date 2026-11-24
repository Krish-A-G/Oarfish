import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../services/bios_service.dart';
import '../../services/settings_service.dart';
import '../../widgets/glass_card.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final SettingsService _settingsService = SettingsService();
  final BiosService _biosService = BiosService();

  // Nintendo DS BIOS & Firmware state
  bool _directBoot = true;
  final Map<BiosFileType, bool> _biosPresent = {};
  final Map<BiosFileType, int> _biosFileSizes = {};
  bool _isLoadingBios = true;

  @override
  void initState() {
    super.initState();
    _settingsService.addListener(_onSettingsUpdated);
    _loadBiosStatus();
  }

  @override
  void dispose() {
    _settingsService.removeListener(_onSettingsUpdated);
    super.dispose();
  }

  void _onSettingsUpdated() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _loadBiosStatus() async {
    await _biosService.initialize();
    final directBoot = await _biosService.isDirectBootEnabled();

    final presentMap = <BiosFileType, bool>{};
    final sizeMap = <BiosFileType, int>{};

    for (final type in BiosFileType.values) {
      final present = await _biosService.isBiosPresent(type);
      presentMap[type] = present;
      if (present) {
        final file = _biosService.getBiosFile(type);
        if (await file.exists()) {
          sizeMap[type] = await file.length();
        }
      }
    }

    if (mounted) {
      setState(() {
        _directBoot = directBoot;
        _biosPresent.addAll(presentMap);
        _biosFileSizes.addAll(sizeMap);
        _isLoadingBios = false;
      });
    }
  }

  Future<void> _toggleDirectBoot(bool enabled) async {
    await _biosService.setDirectBootEnabled(enabled);
    setState(() => _directBoot = enabled);
  }

  Future<void> _pickAndImportBios(BiosFileType type) async {
    try {
      final files = await FilePicker.pickFiles(
        dialogTitle: 'Select ${type.fileName}',
        type: FileType.any,
      );

      if (files.isEmpty) return;
      final selectedPath = files.first.path;
      if (selectedPath == null) return;

      final sourceFile = File(selectedPath);
      final validation = await _biosService.validateFile(sourceFile, type);

      if (!validation.isValid) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(validation.errorMessage ?? 'Invalid BIOS file'),
              backgroundColor: AppTheme.errorRed,
            ),
          );
        }
        return;
      }

      await _biosService.importBiosFile(type, sourceFile);
      await _loadBiosStatus();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${type.fileName} imported successfully (${validation.fileSizeBytes} B)!'),
            backgroundColor: AppTheme.successGreen,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to import BIOS: $e'),
            backgroundColor: AppTheme.errorRed,
          ),
        );
      }
    }
  }

  Future<void> _deleteBios(BiosFileType type) async {
    await _biosService.deleteBiosFile(type);
    await _loadBiosStatus();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${type.fileName} removed.'),
          backgroundColor: AppTheme.surfaceElevated,
        ),
      );
    }
  }

  Future<void> _confirmResetControls() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
          side: const BorderSide(color: AppTheme.cardBorder),
        ),
        title: const Text('Reset Virtual Controls?', style: TextStyle(color: AppTheme.textPrimary)),
        content: const Text(
          'This will restore all virtual gamepad buttons to their default positions and sizes for both portrait and landscape.',
          style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel', style: TextStyle(color: AppTheme.textSecondary)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryOrange,
              foregroundColor: Colors.black,
            ),
            child: const Text('Reset to Default', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      await _settingsService.resetControlLayout();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Control layout restored to default!'),
          backgroundColor: AppTheme.successGreen,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: [
          // 1. Audio & Emulation Speed
          _buildSectionHeader('AUDIO & SPEED'),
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
                      child: Text('Audio Volume', style: TextStyle(color: AppTheme.textPrimary, fontSize: 13, fontWeight: FontWeight.bold)),
                    ),
                    Text('${(_settingsService.audioVolume * 100).toInt()}%', style: const TextStyle(color: AppTheme.primaryOrange, fontWeight: FontWeight.bold, fontSize: 12)),
                  ],
                ),
                Slider(
                  value: _settingsService.audioVolume,
                  min: 0.0,
                  max: 1.0,
                  activeColor: AppTheme.primaryOrange,
                  inactiveColor: AppTheme.surfaceVariant,
                  onChanged: (val) => _settingsService.setAudioVolume(val),
                ),
                const Divider(),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Default Emulation Speed', style: TextStyle(color: AppTheme.textPrimary, fontSize: 13, fontWeight: FontWeight.bold)),
                          Text('Target speed when launching games', style: TextStyle(color: AppTheme.textSecondary, fontSize: 11)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    DropdownButton<double>(
                      value: _settingsService.defaultFastForwardSpeed,
                      dropdownColor: AppTheme.surfaceElevated,
                      underline: const SizedBox.shrink(),
                      style: const TextStyle(color: AppTheme.primaryOrange, fontWeight: FontWeight.bold, fontSize: 13),
                      items: const [
                        DropdownMenuItem(value: 1.5, child: Text('1.5x')),
                        DropdownMenuItem(value: 2.0, child: Text('2.0x')),
                        DropdownMenuItem(value: 3.0, child: Text('3.0x')),
                        DropdownMenuItem(value: 4.0, child: Text('4.0x')),
                        DropdownMenuItem(value: 8.0, child: Text('8.0x')),
                      ],
                      onChanged: (val) {
                        if (val != null) _settingsService.setDefaultFastForwardSpeed(val);
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 18),

          // 2. Display & Orientation
          _buildSectionHeader('DISPLAY & ORIENTATION'),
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
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Default Orientation', style: TextStyle(color: AppTheme.textPrimary, fontSize: 13, fontWeight: FontWeight.bold)),
                          Text('Screen orientation behavior during gameplay', style: TextStyle(color: AppTheme.textSecondary, fontSize: 11)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    DropdownButton<String>(
                      value: _settingsService.defaultOrientation,
                      dropdownColor: AppTheme.surfaceElevated,
                      underline: const SizedBox.shrink(),
                      style: const TextStyle(color: AppTheme.primaryOrange, fontWeight: FontWeight.bold, fontSize: 13),
                      items: const [
                        DropdownMenuItem(value: 'auto', child: Text('Automatic')),
                        DropdownMenuItem(value: 'portrait', child: Text('Portrait Only')),
                        DropdownMenuItem(value: 'landscape', child: Text('Landscape Only')),
                      ],
                      onChanged: (val) {
                        if (val != null) _settingsService.setDefaultOrientation(val);
                      },
                    ),
                  ],
                ),
                const Divider(),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Flexible(
                      child: Text('Gameplay Brightness', style: TextStyle(color: AppTheme.textPrimary, fontSize: 13, fontWeight: FontWeight.bold)),
                    ),
                    Text('${(_settingsService.gameplayBrightness * 100).toInt()}%', style: const TextStyle(color: AppTheme.primaryOrange, fontWeight: FontWeight.bold, fontSize: 12)),
                  ],
                ),
                Slider(
                  value: _settingsService.gameplayBrightness,
                  min: 0.2,
                  max: 1.0,
                  activeColor: AppTheme.primaryOrange,
                  inactiveColor: AppTheme.surfaceVariant,
                  onChanged: (val) => _settingsService.setGameplayBrightness(val),
                ),
              ],
            ),
          ),

          const SizedBox(height: 18),

          // 3. Virtual Controls & Touch
          _buildSectionHeader('VIRTUAL CONTROLS & HAPTICS'),
          GlassCard(
            backgroundColor: AppTheme.surfaceElevated,
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Haptic Feedback', style: TextStyle(color: AppTheme.textPrimary, fontWeight: FontWeight.bold, fontSize: 13)),
                  subtitle: const Text('Vibrate gently on virtual button and D-pad presses', style: TextStyle(color: AppTheme.textSecondary, fontSize: 11)),
                  value: _settingsService.hapticsEnabled,
                  activeThumbColor: AppTheme.primaryOrange,
                  onChanged: (val) => _settingsService.setHapticsEnabled(val),
                ),
                const Divider(),
                const SizedBox(height: 4),
                const Text(
                  'Button positioning and sizing are customized per game from each game\'s details screen, or live during gameplay via the quick menu.',
                  style: TextStyle(color: AppTheme.textSecondary, fontSize: 11),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _confirmResetControls,
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: AppTheme.cardBorder),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                  icon: const Icon(Icons.restore_rounded, size: 16, color: AppTheme.textSecondary),
                  label: const Text('Reset Default Control Layout', style: TextStyle(color: AppTheme.textSecondary, fontSize: 12)),
                ),
              ],
            ),
          ),

          const SizedBox(height: 18),

          // 4. Optional Nintendo DS System Files (melonDS)
          _buildSectionHeader('NINTENDO DS BIOS & FIRMWARE (OPTIONAL)'),
          GlassCard(
            backgroundColor: AppTheme.surfaceElevated,
            padding: const EdgeInsets.all(14),
            child: _isLoadingBios
                ? const Center(child: CircularProgressIndicator(color: AppTheme.primaryOrange))
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'Direct Boot (No BIOS required)',
                          style: TextStyle(color: AppTheme.textPrimary, fontWeight: FontWeight.bold, fontSize: 13),
                        ),
                        subtitle: Text(
                          _directBoot
                              ? 'Enabled: melonDS boots ROMs directly into memory without requiring external BIOS files. (Recommended).'
                              : 'Disabled: melonDS boots via Nintendo DS firmware menu. Requires bios7.bin, bios9.bin, and firmware.bin.',
                          style: TextStyle(
                            color: _directBoot ? AppTheme.successGreen : AppTheme.mutedOrange,
                            fontSize: 11,
                          ),
                        ),
                        value: _directBoot,
                        activeThumbColor: AppTheme.primaryOrange,
                        onChanged: _toggleDirectBoot,
                      ),
                      const Divider(),
                      const Text(
                        'Optional System Files (User-Provided Only):',
                        style: TextStyle(color: AppTheme.textSecondary, fontSize: 11, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 6),
                      ...BiosFileType.values.map((type) => _buildBiosFileCard(type)),
                    ],
                  ),
          ),

          const SizedBox(height: 18),

          // 5. About Oarfish Section
          _buildSectionHeader('ABOUT'),
          GlassCard(
            backgroundColor: AppTheme.surfaceElevated,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: AppTheme.oarfishBlack,
                        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                        border: Border.all(
                          color: AppTheme.primaryOrange.withValues(alpha: 0.5),
                          width: 1.0,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Image.asset(
                        'assets/images/oarfish_logo.png',
                        width: 52,
                        height: 52,
                        fit: BoxFit.cover,
                      ),
                    ),
                    const SizedBox(width: 14),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Oarfish',
                            style: TextStyle(
                              color: AppTheme.oarfishIvory,
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 0.4,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Version 1.0.0',
                            style: TextStyle(
                              color: AppTheme.primaryOrange,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Minimalist Retro Gaming Launcher',
                            style: TextStyle(
                              color: AppTheme.textSecondary,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                const Divider(color: AppTheme.cardBorder, height: 1),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _buildBrandColorChip('Black', AppTheme.oarfishBlack, border: true),
                    _buildBrandColorChip('Charcoal', AppTheme.oarfishCharcoal),
                    _buildBrandColorChip('Orange', AppTheme.oarfishOrange),
                    _buildBrandColorChip('Ivory', AppTheme.oarfishIvory),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _buildBrandColorChip(String label, Color color, {bool border = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: AppTheme.surfaceVariant,
        borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
        border: Border.all(color: AppTheme.cardBorder, width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: border ? Border.all(color: AppTheme.cardBorderActive, width: 0.8) : null,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(
              color: AppTheme.textSecondary,
              fontSize: 10,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBiosFileCard(BiosFileType type) {
    final isPresent = _biosPresent[type] ?? false;
    final size = _biosFileSizes[type] ?? 0;

    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: AppTheme.surfaceVariant,
        borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
        border: Border.all(
          color: isPresent ? AppTheme.successGreen.withValues(alpha: 0.4) : AppTheme.cardBorder,
        ),
      ),
      child: Row(
        children: [
          Icon(
            isPresent ? Icons.check_circle_outline : Icons.radio_button_unchecked,
            color: isPresent ? AppTheme.successGreen : AppTheme.textMuted,
            size: 16,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  type.displayName,
                  style: const TextStyle(
                    color: AppTheme.textPrimary,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  isPresent
                      ? 'Installed ($size bytes)'
                      : 'Missing (${type.validSizes.join(' or ')} bytes expected)',
                  style: TextStyle(
                    color: isPresent ? AppTheme.successGreen : AppTheme.textMuted,
                    fontSize: 10,
                  ),
                ),
              ],
            ),
          ),
          if (isPresent)
            IconButton(
              icon: const Icon(Icons.delete_outline, size: 16, color: AppTheme.errorRed),
              tooltip: 'Delete ${type.fileName}',
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              padding: EdgeInsets.zero,
              onPressed: () => _deleteBios(type),
            )
          else
            TextButton.icon(
              icon: const Icon(Icons.file_upload_outlined, size: 14),
              label: const Text('Import', style: TextStyle(fontSize: 11)),
              style: TextButton.styleFrom(
                foregroundColor: AppTheme.primaryOrange,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              ),
              onPressed: () => _pickAndImportBios(type),
            ),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 6),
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
