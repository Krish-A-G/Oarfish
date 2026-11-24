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

  const ControlLayoutEditor({
    super.key,
    this.platform = PlatformType.nds,
    this.initialIsLandscape = false,
    this.game,
    this.gameId,
  });

  static Future<void> show(
    BuildContext context, {
    PlatformType platform = PlatformType.nds,
    Game? game,
    String? gameId,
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
    if (_effectiveGameId != null) {
      config = await _gameSettingsService.getControlLayout(_effectiveGameId!);
      _gameConfig = config;
    } else {
      config = _settingsService.controlLayout;
    }

    if (mounted) {
      setState(() {
        _currentProfile = _isLandscape ? config.landscape : config.portrait;
        _isLoading = false;
      });
    }
  }

  Future<void> _resetToDefault() async {
    final confirmed = await ConfirmDialog.show(
      context,
      title: 'Reset Controls to Default?',
      message:
          'Reset virtual controls for ${_isLandscape ? "Landscape" : "Portrait"} back to default positions and sizes?',
      confirmLabel: 'Reset',
      isDestructive: true,
    );

    if (confirmed && mounted) {
      setState(() {
        _currentProfile = _isLandscape
            ? ControlLayoutProfile.defaultLandscape()
            : ControlLayoutProfile.defaultPortrait();
        _selectedElement = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Controls reset to default layout'),
          backgroundColor: AppTheme.surfaceElevated,
          duration: Duration(seconds: 1),
        ),
      );
    }
  }

  Future<void> _saveLayout() async {
    final baseConfig = _effectiveGameId != null
        ? (_gameConfig ?? ControlLayoutConfig.defaults())
        : _settingsService.controlLayout;

    final updatedConfig = ControlLayoutConfig(
      portrait: _isLandscape ? baseConfig.portrait : _currentProfile,
      landscape: _isLandscape ? _currentProfile : baseConfig.landscape,
    );

    if (_effectiveGameId != null) {
      await _gameSettingsService.saveControlLayout(_effectiveGameId!, updatedConfig);
    } else {
      await _settingsService.updateControlLayout(updatedConfig);
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            widget.game != null
                ? 'Control layout saved for "${widget.game!.title}"!'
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

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(child: CircularProgressIndicator(color: AppTheme.primaryOrange)),
      );
    }

    final titleText = widget.game != null
        ? '${widget.game!.title} (${_isLandscape ? "Landscape" : "Portrait"})'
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
            // Selected Element Scale Slider if an element is selected
            if (_selectedElement != null) _buildElementToolbar(),

            // Interactive Drag Canvas
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final w = constraints.maxWidth;
                  final h = constraints.maxHeight;

                  return Stack(
                    children: [
                      // Grid guide overlay
                      Positioned.fill(
                        child: CustomPaint(
                          painter: GridGuidePainter(),
                        ),
                      ),

                      // Draggable Elements
                      _buildDraggableItem(
                        element: ControlElement.dpad,
                        label: 'D-Pad',
                        canvasW: w,
                        canvasH: h,
                        fallback: const ElementLayout(normalizedX: 0.18, normalizedY: 0.80),
                        child: AbsorbPointer(
                          child: Transform.scale(
                            scale: 0.85,
                            child: GamepadControls(
                              platform: widget.platform,
                              onKeyMaskChanged: (_) {},
                            ),
                          ),
                        ),
                      ),

                      _buildDraggableItem(
                        element: ControlElement.actionCluster,
                        label: 'Action Buttons',
                        canvasW: w,
                        canvasH: h,
                        fallback: const ElementLayout(normalizedX: 0.82, normalizedY: 0.80),
                        child: AbsorbPointer(
                          child: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: AppTheme.surfaceElevated.withValues(alpha: 0.8),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Text(
                              'A / B / X / Y',
                              style: TextStyle(color: AppTheme.primaryOrange, fontWeight: FontWeight.bold, fontSize: 12),
                            ),
                          ),
                        ),
                      ),

                      _buildDraggableItem(
                        element: ControlElement.startSelect,
                        label: 'Start / Select',
                        canvasW: w,
                        canvasH: h,
                        fallback: const ElementLayout(normalizedX: 0.50, normalizedY: 0.94),
                        child: AbsorbPointer(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: AppTheme.surfaceElevated.withValues(alpha: 0.8),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: const Text(
                              'SELECT  START',
                              style: TextStyle(color: AppTheme.textSecondary, fontWeight: FontWeight.bold, fontSize: 10),
                            ),
                          ),
                        ),
                      ),

                      _buildDraggableItem(
                        element: ControlElement.lShoulder,
                        label: 'L',
                        canvasW: w,
                        canvasH: h,
                        fallback: const ElementLayout(normalizedX: 0.15, normalizedY: 0.65),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                          decoration: BoxDecoration(
                            color: AppTheme.surfaceElevated,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: AppTheme.cardBorder),
                          ),
                          child: const Text('L', style: TextStyle(color: AppTheme.textPrimary, fontWeight: FontWeight.bold)),
                        ),
                      ),

                      _buildDraggableItem(
                        element: ControlElement.rShoulder,
                        label: 'R',
                        canvasW: w,
                        canvasH: h,
                        fallback: const ElementLayout(normalizedX: 0.85, normalizedY: 0.65),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                          decoration: BoxDecoration(
                            color: AppTheme.surfaceElevated,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: AppTheme.cardBorder),
                          ),
                          child: const Text('R', style: TextStyle(color: AppTheme.textPrimary, fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildElementToolbar() {
    final layout = _currentProfile.getLayout(
      _selectedElement!,
      const ElementLayout(normalizedX: 0.5, normalizedY: 0.5),
    );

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
              value: layout.scale,
              min: 0.7,
              max: 1.4,
              activeColor: AppTheme.primaryOrange,
              inactiveColor: AppTheme.surfaceVariant,
              onChanged: (val) {
                setState(() {
                  _currentProfile = _currentProfile.copyWithElement(
                    _selectedElement!,
                    layout.copyWith(scale: val),
                  );
                });
              },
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

  Widget _buildDraggableItem({
    required ControlElement element,
    required String label,
    required double canvasW,
    required double canvasH,
    required ElementLayout fallback,
    required Widget child,
  }) {
    final layout = _currentProfile.getLayout(element, fallback);
    final isSelected = _selectedElement == element;

    final posX = (canvasW * layout.normalizedX) - 40;
    final posY = (canvasH * layout.normalizedY) - 30;

    return Positioned(
      left: posX.clamp(0.0, canvasW - 80),
      top: posY.clamp(0.0, canvasH - 60),
      child: GestureDetector(
        onTap: () => setState(() => _selectedElement = element),
        onPanUpdate: (details) {
          final newNormX = ((posX + details.delta.dx + 40) / canvasW).clamp(0.05, 0.95);
          final newNormY = ((posY + details.delta.dy + 30) / canvasH).clamp(0.05, 0.95);
          setState(() {
            _selectedElement = element;
            _currentProfile = _currentProfile.copyWithElement(
              element,
              layout.copyWith(normalizedX: newNormX, normalizedY: newNormY),
            );
          });
        },
        child: Container(
          decoration: BoxDecoration(
            border: Border.all(
              color: isSelected ? AppTheme.primaryOrange : AppTheme.cardBorder.withValues(alpha: 0.6),
              width: isSelected ? 2.0 : 1.0,
            ),
            borderRadius: BorderRadius.circular(8),
            color: isSelected
                ? AppTheme.primaryOrange.withValues(alpha: 0.15)
                : Colors.transparent,
          ),
          padding: const EdgeInsets.all(4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: isSelected ? AppTheme.primaryOrange : AppTheme.textSecondary,
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                ),
              ),
              child,
            ],
          ),
        ),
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
