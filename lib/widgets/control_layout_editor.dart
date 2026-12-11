import 'package:flutter/material.dart';
import '../core/theme/app_theme.dart';
import '../data/models/control_layout_config.dart';
import '../data/models/game.dart';
import '../data/models/platform_type.dart';
import '../services/game_settings_service.dart';
import '../services/settings_service.dart';
import 'confirm_dialog.dart';
import 'game_controls.dart';

class ControlLayoutEditor extends StatefulWidget {
  final PlatformType platform;
  final bool initialIsLandscape;
  final Game? game;
  final String? gameId;
  final ControlLayoutMode? layoutMode;

  const ControlLayoutEditor({
    super.key,
    this.platform = PlatformType.nds,
    this.initialIsLandscape = false,
    this.game,
    this.gameId,
    this.layoutMode,
  });

  static Future<void> show(
    BuildContext context, {
    PlatformType platform = PlatformType.nds,
    Game? game,
    String? gameId,
    ControlLayoutMode? layoutMode,
  }) {
    final isLandscape = MediaQuery.of(context).orientation == Orientation.landscape;
    return Navigator.of(context).push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ControlLayoutEditor(
          platform: game?.platform ?? platform,
          initialIsLandscape: isLandscape,
          game: game,
          gameId: gameId,
          layoutMode: layoutMode,
        ),
      ),
    );
  }

  @override
  State<ControlLayoutEditor> createState() => _ControlLayoutEditorState();
}

class _ControlLayoutEditorState extends State<ControlLayoutEditor> {
  final SettingsService _settingsService = SettingsService();
  final GameSettingsService _gameSettingsService = GameSettingsService();

  late ControlLayoutProfile _currentProfile;
  late bool _isLandscape;
  ControlLayoutMode _activeMode = ControlLayoutMode.classic;
  ControlElement? _selectedElement;
  ControlLayoutConfig? _gameConfig;
  bool _isLoading = true;

  String? get _effectiveGameId => widget.game?.id ?? widget.gameId;

  @override
  void initState() {
    super.initState();
    _isLandscape = widget.initialIsLandscape;
    _initLayout();
  }

  Future<void> _initLayout() async {
    ControlLayoutConfig config;
    ControlLayoutMode mode = widget.layoutMode ?? ControlLayoutMode.classic;

    if (_effectiveGameId != null) {
      if (widget.layoutMode == null) {
        final resolved = await _gameSettingsService.getResolvedSettings(
          _effectiveGameId!,
          globalSettings: _settingsService,
          game: widget.game,
        );
        mode = resolved.controlLayoutMode;
        config = resolved.layoutForMode(mode);
      } else {
        config = await _gameSettingsService.getControlLayout(
          _effectiveGameId!,
          mode: mode,
        );
      }
      _gameConfig = config;
    } else {
      mode = widget.layoutMode ?? _settingsService.defaultControlLayoutMode;
      config = _settingsService.controlLayout;
    }

    if (mounted) {
      setState(() {
        _activeMode = mode;
        _currentProfile = _isLandscape ? config.landscape : config.portrait;
        _isLoading = false;
      });
    }
  }

  Future<void> _resetToDefault() async {
    final confirmed = await ConfirmDialog.show(
      context,
      title: 'Reset ${_activeMode.displayName}?',
      message:
          'Restore ${_activeMode.displayName} controls for ${_isLandscape ? "Landscape" : "Portrait"} to default?',
      confirmLabel: 'Reset',
      isDestructive: true,
    );

    if (confirmed && mounted) {
      setState(() {
        _currentProfile = _isLandscape
            ? ControlLayoutProfile.defaultLandscapeForMode(_activeMode)
            : ControlLayoutProfile.defaultPortraitForMode(_activeMode);
        _selectedElement = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${_activeMode.displayName} layout reset to default'),
          backgroundColor: AppTheme.surfaceElevated,
          duration: const Duration(seconds: 1),
        ),
      );
    }
  }

  Future<void> _saveLayout() async {
    final baseConfig = _effectiveGameId != null
        ? (_gameConfig ?? ControlLayoutConfig.defaultsForMode(_activeMode))
        : _settingsService.controlLayout;

    final updatedConfig = ControlLayoutConfig(
      portrait: _isLandscape ? baseConfig.portrait : _currentProfile,
      landscape: _isLandscape ? _currentProfile : baseConfig.landscape,
    );

    if (_effectiveGameId != null) {
      await _gameSettingsService.saveControlLayout(
        _effectiveGameId!,
        updatedConfig,
        mode: _activeMode,
      );
    } else {
      await _settingsService.updateControlLayout(updatedConfig);
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            widget.game != null
                ? '${_activeMode.displayName} layout saved for "${widget.game!.title}"!'
                : 'Control layout saved successfully!',
          ),
          backgroundColor: AppTheme.successGreen,
          duration: const Duration(seconds: 1),
        ),
      );
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    }
  }

  ElementLayout _elementLayoutOrDefault(ControlElement element) {
    final defaults = _isLandscape
        ? ControlLayoutProfile.defaultLandscapeForMode(_activeMode)
        : ControlLayoutProfile.defaultPortraitForMode(_activeMode);
    return _currentProfile.getLayout(
      element,
      defaults.elements[element] ?? const ElementLayout(normalizedX: 0.5, normalizedY: 0.5),
    );
  }

  void _handleMoved(ControlElement element, double newNormX, double newNormY) {
    final current = _elementLayoutOrDefault(element);
    setState(() {
      _selectedElement = element;
      _currentProfile = _currentProfile.copyWithElement(
        element,
        current.copyWith(normalizedX: newNormX, normalizedY: newNormY),
      );
    });
  }

  void _handleResized(ControlElement element, double newScale) {
    final current = _elementLayoutOrDefault(element);
    setState(() {
      _selectedElement = element;
      _currentProfile = _currentProfile.copyWithElement(
        element,
        current.copyWith(scale: newScale),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(child: CircularProgressIndicator(color: AppTheme.primaryOrange)),
      );
    }

    final titleText = widget.game != null
        ? '${_activeMode.shortLabel} (${_isLandscape ? "Landscape" : "Portrait"})'
        : 'Edit Controls (${_isLandscape ? "Landscape" : "Portrait"})';

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: AppTheme.surfaceElevated,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.close_rounded, color: AppTheme.textPrimary),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          titleText,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
        ),
        actions: [
          TextButton.icon(
            onPressed: _resetToDefault,
            icon: const Icon(Icons.restore_rounded, size: 16, color: AppTheme.mutedOrange),
            label: const Text('Reset', style: TextStyle(color: AppTheme.mutedOrange, fontSize: 12)),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ElevatedButton(
              onPressed: _saveLayout,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryOrange,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              ),
              child: const Text('Save', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_selectedElement != null) _buildElementToolbar(),
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: CustomPaint(painter: GridGuidePainter()),
                  ),
                  if (_isLandscape)
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final wingW = (constraints.maxWidth * 0.24).clamp(132.0, 200.0);
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(
                              width: wingW,
                              child: GamepadControls(
                                platform: widget.platform,
                                layoutMode: _activeMode,
                                layoutProfile: _currentProfile,
                                isLandscape: true,
                                wing: GamepadWing.left,
                                isEditing: true,
                                selectedElement: _selectedElement,
                                onSelectElement: (e) => setState(() => _selectedElement = e),
                                onElementMoved: _handleMoved,
                                onElementResized: _handleResized,
                                onKeyMaskChanged: (_) {},
                              ),
                            ),
                            const Expanded(
                              child: Center(
                                child: Text(
                                  'Screen Area',
                                  style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
                                ),
                              ),
                            ),
                            SizedBox(
                              width: wingW,
                              child: GamepadControls(
                                platform: widget.platform,
                                layoutMode: _activeMode,
                                layoutProfile: _currentProfile,
                                isLandscape: true,
                                wing: GamepadWing.right,
                                isEditing: true,
                                selectedElement: _selectedElement,
                                onSelectElement: (e) => setState(() => _selectedElement = e),
                                onElementMoved: _handleMoved,
                                onElementResized: _handleResized,
                                onKeyMaskChanged: (_) {},
                              ),
                            ),
                          ],
                        );
                      },
                    )
                  else
                    Column(
                      children: [
                        const Expanded(
                          child: Center(
                            child: Text(
                              'Screen Area',
                              style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
                            ),
                          ),
                        ),
                        SizedBox(
                          height: 270,
                          child: GamepadControls(
                            platform: widget.platform,
                            layoutMode: _activeMode,
                            layoutProfile: _currentProfile,
                            isLandscape: false,
                            wing: GamepadWing.full,
                            isEditing: true,
                            selectedElement: _selectedElement,
                            onSelectElement: (e) => setState(() => _selectedElement = e),
                            onElementMoved: _handleMoved,
                            onElementResized: _handleResized,
                            onKeyMaskChanged: (_) {},
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildElementToolbar() {
    final layout = _elementLayoutOrDefault(_selectedElement!);

    return Container(
      color: AppTheme.surfaceElevated,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        children: [
          Text(
            _selectedElement!.name.toUpperCase(),
            style: const TextStyle(color: AppTheme.primaryOrange, fontWeight: FontWeight.bold, fontSize: 11),
          ),
          const SizedBox(width: 12),
          const Text('Scale:', style: TextStyle(color: AppTheme.textSecondary, fontSize: 11)),
          Expanded(
            child: Slider(
              value: layout.scale.clamp(0.7, 1.4),
              min: 0.7,
              max: 1.4,
              activeColor: AppTheme.primaryOrange,
              inactiveColor: AppTheme.surfaceVariant,
              onChanged: (val) => _handleResized(_selectedElement!, val),
            ),
          ),
          Text(
            '${(layout.scale * 100).toInt()}%',
            style: const TextStyle(color: AppTheme.textPrimary, fontSize: 11, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }
}

class GridGuidePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF29292F).withValues(alpha: 0.3)
      ..strokeWidth = 0.5;

    // Draw center crosshairs
    canvas.drawLine(Offset(size.width / 2, 0), Offset(size.width / 2, size.height), paint);
    canvas.drawLine(Offset(0, size.height / 2), Offset(size.width, size.height / 2), paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
