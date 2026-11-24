import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/control_layout_config.dart';
import '../../data/models/game.dart';
import '../../data/models/platform_type.dart';
import '../../data/models/save_backup.dart';
import '../../data/models/save_slot.dart';
import '../../services/emulator_service.dart';
import '../../services/game_settings_service.dart';
import '../../services/native_emulator_bridge.dart';
import '../../services/settings_service.dart';
import '../../widgets/app_loading_indicator.dart';
import '../../widgets/confirm_dialog.dart';
import '../../widgets/game_controls.dart';
import '../../widgets/platform_badge.dart';
import 'dialogs/quick_menu_dialog.dart';
import 'touch_input_manager.dart';
import 'widgets/quick_menu_button.dart';

class EmulatorScreen extends StatefulWidget {
  final Game game;
  final SaveSlot slot;

  const EmulatorScreen({
    super.key,
    required this.game,
    required this.slot,
  });

  @override
  State<EmulatorScreen> createState() => _EmulatorScreenState();
}

class _EmulatorScreenState extends State<EmulatorScreen> with WidgetsBindingObserver {
  final EmulatorService _emulatorService = EmulatorService();
  final TouchInputManager _touchInputManager = TouchInputManager();
  final SettingsService _settingsService = SettingsService();
  final GameSettingsService _gameSettingsService = GameSettingsService();
  StreamSubscription<FrameData>? _frameSubscription;
  ui.Image? _currentFrameImage;

  bool _isBooting = true;
  bool _isQuickMenuOpen = false;

  // Live Control Customization State
  ControlLayoutConfig _currentControlLayout = ControlLayoutConfig.defaults();
  ControlLayoutConfig? _preEditControlLayout;
  bool _isCustomizingControls = false;
  ControlElement? _selectedControlElement;

  // Double-Back Exit Flow State
  DateTime? _lastBackPressTime;
  Timer? _doubleBackToastTimer;
  bool _showDoubleBackToast = false;
  bool _isExitingSession = false;

  // Nintendo DS Touch Calibration & Diagnostics Overlay state
  bool _showTouchCalibration = false;
  Offset? _lastTouchRawPos;
  int? _lastTouchDsX;
  int? _lastTouchDsY;
  bool _isTouchActive = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _settingsService.addListener(_onSettingsChanged);
    _bootGame();
  }

  void _onSettingsChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _settingsService.removeListener(_onSettingsChanged);
    _settingsService.applyOrientation();
    _doubleBackToastTimer?.cancel();
    _frameSubscription?.cancel();
    _currentFrameImage?.dispose();
    _touchInputManager.reset();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      _emulatorService.pause();
      _emulatorService.checkpointBatterySave(BackupType.autosave);
    } else if (state == AppLifecycleState.resumed) {
      _emulatorService.resume();
    }
  }

  Future<void> _bootGame() async {
    try {
      // 1. Resolve and apply per-game settings
      final resolved = await _gameSettingsService.getResolvedSettings(
        widget.game.id,
        globalSettings: _settingsService,
      );
      _currentControlLayout = resolved.controlLayout;
      _showTouchCalibration = resolved.showTouchCalibration;

      // Apply per-game volume / mute
      _emulatorService.setMuted(resolved.isMuted);
      NativeEmulatorBridge.setVolume(resolved.isMuted ? 0.0 : resolved.audioVolume);

      // Apply per-game fast-forward speed
      if (resolved.fastForwardSpeed > 1.0) {
        _emulatorService.setFastForward(resolved.fastForwardSpeed);
      }

      // Apply per-game orientation if set
      if (resolved.orientation != 'auto') {
        if (resolved.orientation == 'portrait') {
          SystemChrome.setPreferredOrientations([
            DeviceOrientation.portraitUp,
            DeviceOrientation.portraitDown,
          ]);
        } else if (resolved.orientation == 'landscape') {
          SystemChrome.setPreferredOrientations([
            DeviceOrientation.landscapeLeft,
            DeviceOrientation.landscapeRight,
          ]);
        }
      }

      await _emulatorService.launchGame(widget.game, widget.slot);

      if (mounted) {
        setState(() {
          _isBooting = false;
        });
      }

      // Subscribe to real frame stream from native core (active during fallback or headless modes)
      _frameSubscription?.cancel();
      _frameSubscription = _emulatorService.core?.frameStream.listen((frameData) {
        _processFrame(frameData);
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to boot game: $e'),
            backgroundColor: AppTheme.errorRed,
          ),
        );
        Navigator.of(context).pop();
      }
    }
  }

  void _processFrame(FrameData frameData) {
    ui.decodeImageFromPixels(
      frameData.pixels,
      frameData.width,
      frameData.height,
      ui.PixelFormat.rgba8888,
      (ui.Image img) {
        if (!mounted) {
          img.dispose();
          return;
        }
        final oldImg = _currentFrameImage;
        setState(() {
          _currentFrameImage = img;
        });
        oldImg?.dispose();
      },
    );
  }

  /// Double-Back exit interaction:
  /// First press: Shows a 2-second toast while gameplay continues uninterrupted.
  /// Second press within 2 seconds: Pauses, flushes battery SRAM, releases resources, and returns to Home.
  void _handleBackGesture() {
    if (_isExitingSession) return;

    if (_isCustomizingControls) {
      _cancelLiveControlCustomization();
      return;
    }

    final now = DateTime.now();
    if (_lastBackPressTime != null &&
        now.difference(_lastBackPressTime!) <= const Duration(seconds: 2)) {
      // Confirmed exit on second Back press
      _doubleBackToastTimer?.cancel();
      _doubleBackToastTimer = null;
      _lastBackPressTime = null;
      setState(() {
        _showDoubleBackToast = false;
        _isExitingSession = true;
      });
      _performDoubleBackExit();
    } else {
      // First Back press: notify user and keep playing
      _lastBackPressTime = now;
      _doubleBackToastTimer?.cancel();
      setState(() {
        _showDoubleBackToast = true;
      });
      _doubleBackToastTimer = Timer(const Duration(seconds: 2), () {
        if (mounted) {
          setState(() {
            _showDoubleBackToast = false;
          });
        }
        _lastBackPressTime = null;
      });
    }
  }

  Future<void> _performDoubleBackExit() async {
    try {
      // Pause emulation, commit latest battery save data, stop core and release native resources
      await _emulatorService.quitWithSaving();
    } catch (e) {
      debugPrint('Error quitting emulation session: $e');
    } finally {
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    }
  }

  void _openQuickMenu() {
    setState(() => _isQuickMenuOpen = true);
    QuickMenuDialog.show(
      context,
      game: widget.game,
      slot: widget.slot,
      onQuitToHome: () {
        if (mounted) {
          Navigator.of(context).pop();
        }
      },
      onCustomizeControls:
          widget.game.platform == PlatformType.nds ? _startLiveControlCustomization : null,
    ).then((_) {
      if (mounted) {
        setState(() => _isQuickMenuOpen = false);
      }
    });
  }

  // ===========================================================================
  // Live In-Game Direct Control Customization (Nintendo DS Only)
  // ===========================================================================
  void _startLiveControlCustomization() {
    if (widget.game.platform != PlatformType.nds) return;
    _emulatorService.pause();
    _emulatorService.setInputKeys(0);
    setState(() {
      _preEditControlLayout = _currentControlLayout;
      _isCustomizingControls = true;
      _selectedControlElement = null;
    });
  }

  void _cancelLiveControlCustomization() {
    setState(() {
      _currentControlLayout = _preEditControlLayout ?? _currentControlLayout;
      _isCustomizingControls = false;
      _selectedControlElement = null;
    });
    _emulatorService.resume();
  }

  Future<void> _saveLiveControlCustomization() async {
    await _gameSettingsService.saveControlLayout(widget.game.id, _currentControlLayout);
    if (mounted) {
      setState(() {
        _isCustomizingControls = false;
        _selectedControlElement = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Layout saved'),
          backgroundColor: AppTheme.successGreen,
          duration: Duration(seconds: 1),
        ),
      );
    }
    _emulatorService.resume();
  }

  Future<void> _confirmResetLiveControls(bool isLandscape) async {
    final confirmed = await ConfirmDialog.show(
      context,
      title: 'Reset Layout?',
      message: 'Restore controls for "${widget.game.title}" to default?',
      confirmLabel: 'Reset',
      isDestructive: true,
    );

    if (confirmed && mounted) {
      setState(() {
        if (isLandscape) {
          _currentControlLayout = _currentControlLayout.copyWith(
            landscape: ControlLayoutProfile.defaultLandscape(),
          );
        } else {
          _currentControlLayout = _currentControlLayout.copyWith(
            portrait: ControlLayoutProfile.defaultPortrait(),
          );
        }
        _selectedControlElement = null;
      });
    }
  }

  void _handleControlMoved(
      ControlElement element, double newNormX, double newNormY, bool isLandscape) {
    final profile =
        isLandscape ? _currentControlLayout.landscape : _currentControlLayout.portrait;
    final layout = profile.elements[element] ??
        const ElementLayout(normalizedX: 0.5, normalizedY: 0.5);
    final updatedLayout = layout.copyWith(normalizedX: newNormX, normalizedY: newNormY);
    final updatedProfile = profile.copyWithElement(element, updatedLayout);
    setState(() {
      _selectedControlElement = element;
      if (isLandscape) {
        _currentControlLayout = _currentControlLayout.copyWith(landscape: updatedProfile);
      } else {
        _currentControlLayout = _currentControlLayout.copyWith(portrait: updatedProfile);
      }
    });
  }

  void _handleControlResized(ControlElement element, double newScale, bool isLandscape) {
    final profile =
        isLandscape ? _currentControlLayout.landscape : _currentControlLayout.portrait;
    final layout = profile.elements[element] ??
        const ElementLayout(normalizedX: 0.5, normalizedY: 0.5);
    final updatedLayout = layout.copyWith(scale: newScale);
    final updatedProfile = profile.copyWithElement(element, updatedLayout);
    setState(() {
      _selectedControlElement = element;
      if (isLandscape) {
        _currentControlLayout = _currentControlLayout.copyWith(landscape: updatedProfile);
      } else {
        _currentControlLayout = _currentControlLayout.copyWith(portrait: updatedProfile);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final platform = widget.game.platform;
    final isNds = platform == PlatformType.nds;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          _handleBackGesture();
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: OrientationBuilder(
            builder: (context, orientation) {
              final isLandscape = orientation == Orientation.landscape;

              return Stack(
                fit: StackFit.expand,
                children: [
                  // 1. Gameplay Screens Viewport
                  if (!isLandscape)
                    // Portrait Layout: Stacked Screens above controls
                    Column(
                      children: [
                        Expanded(
                          child: Center(
                            child: isNds ? _buildNdsDualScreen() : _buildGbaScreen(),
                          ),
                        ),
                        SizedBox(
                          height: 270,
                          child: GamepadControls(
                            platform: platform,
                            onKeyMaskChanged: (mask) {
                              if (!_isCustomizingControls) {
                                _emulatorService.setInputKeys(mask);
                              }
                            },
                            opacity: 0.85,
                            scale: 1.0,
                            hapticsEnabled: _settingsService.hapticsEnabled,
                            layoutProfile: _currentControlLayout.portrait,
                            isLandscape: false,
                            isEditing: _isCustomizingControls,
                            selectedElement: _selectedControlElement,
                            onSelectElement: (elem) =>
                                setState(() => _selectedControlElement = elem),
                            onElementMoved: (elem, x, y) =>
                                _handleControlMoved(elem, x, y, false),
                            onElementResized: (elem, scale) =>
                                _handleControlResized(elem, scale, false),
                          ),
                        ),
                      ],
                    )
                  else
                    // Landscape Layout: Centered screens with side thumb controls
                    Stack(
                      fit: StackFit.expand,
                      children: [
                        Center(
                          child: isNds ? _buildNdsDualScreenLandscape() : _buildGbaScreen(),
                        ),
                        GamepadControls(
                          platform: platform,
                          onKeyMaskChanged: (mask) {
                            if (!_isCustomizingControls) {
                              _emulatorService.setInputKeys(mask);
                            }
                          },
                          opacity: 0.85,
                          scale: 1.0,
                          hapticsEnabled: _settingsService.hapticsEnabled,
                          layoutProfile: _currentControlLayout.landscape,
                          isLandscape: true,
                          isEditing: _isCustomizingControls,
                          selectedElement: _selectedControlElement,
                          onSelectElement: (elem) =>
                                setState(() => _selectedControlElement = elem),
                          onElementMoved: (elem, x, y) =>
                                _handleControlMoved(elem, x, y, true),
                          onElementResized: (elem, scale) =>
                                _handleControlResized(elem, scale, true),
                        ),
                      ],
                    ),

                  // 2. Direct Control Customization Minimal Toolbar (Nintendo DS Only)
                  if (_isCustomizingControls) ...[
                    Positioned(
                      top: 10,
                      left: 16,
                      right: 16,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceElevated,
                          borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                          border:
                              Border.all(color: AppTheme.primaryOrange.withValues(alpha: 0.6)),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.5),
                              blurRadius: 8,
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.tune_rounded,
                                color: AppTheme.primaryOrange, size: 16),
                            const SizedBox(width: 8),
                            const Expanded(
                              child: Text(
                                'Controls',
                                style: TextStyle(
                                  color: AppTheme.textPrimary,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: () => _confirmResetLiveControls(isLandscape),
                              style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 8)),
                              child: const Text('Reset',
                                  style: TextStyle(color: AppTheme.mutedOrange, fontSize: 12)),
                            ),
                            OutlinedButton(
                              onPressed: _cancelLiveControlCustomization,
                              style: OutlinedButton.styleFrom(
                                side: const BorderSide(color: AppTheme.cardBorder),
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                minimumSize: Size.zero,
                              ),
                              child: const Text('Cancel',
                                  style: TextStyle(
                                      color: AppTheme.textSecondary, fontSize: 12)),
                            ),
                            const SizedBox(width: 6),
                            ElevatedButton(
                              onPressed: _saveLiveControlCustomization,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.primaryOrange,
                                foregroundColor: Colors.black,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                                minimumSize: Size.zero,
                              ),
                              child: const Text('Save',
                                  style: TextStyle(
                                      fontWeight: FontWeight.bold, fontSize: 12)),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_selectedControlElement != null)
                      Positioned(
                        bottom: 12,
                        left: 24,
                        right: 24,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                          decoration: BoxDecoration(
                            color: AppTheme.surfaceElevated,
                            borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                            border: Border.all(color: AppTheme.cardBorder),
                          ),
                          child: Row(
                            children: [
                              Text(
                                _selectedControlElement!.name.toUpperCase(),
                                style: const TextStyle(
                                    color: AppTheme.primaryOrange,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 11),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Slider(
                                  value: (isLandscape
                                          ? _currentControlLayout.landscape
                                          : _currentControlLayout.portrait)
                                      .elements[_selectedControlElement]!
                                      .scale,
                                  min: 0.7,
                                  max: 1.4,
                                  activeColor: AppTheme.primaryOrange,
                                  inactiveColor: AppTheme.surfaceVariant,
                                  onChanged: (val) => _handleControlResized(
                                      _selectedControlElement!, val, isLandscape),
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.close_rounded,
                                    size: 16, color: AppTheme.textSecondary),
                                onPressed: () =>
                                    setState(() => _selectedControlElement = null),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],

                  // 3. Gameplay Display Brightness Overlay
                  if (!_isCustomizingControls && _settingsService.gameplayBrightness < 0.99)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: Container(
                          color: Colors.black.withValues(
                            alpha: (1.0 - _settingsService.gameplayBrightness) * 0.85,
                          ),
                        ),
                      ),
                    ),

                  // 4. Floating 1-Second Hold Quick Menu Icon (Bottom-Right, hidden during customization)
                  if (!_isCustomizingControls)
                    Positioned(
                      right: 14,
                      bottom: 12,
                      child: QuickMenuHoldButton(
                        hapticsEnabled: _settingsService.hapticsEnabled,
                        isMenuOpen: _isQuickMenuOpen,
                        onActivated: _openQuickMenu,
                      ),
                    ),

                  // 5. Double-Back Exit Unobtrusive Toast Badge
                  if (_showDoubleBackToast)
                    Positioned(
                      bottom: isLandscape ? 20 : 68,
                      left: 24,
                      right: 24,
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          decoration: BoxDecoration(
                            color: const Color(0xFF18181D).withValues(alpha: 0.95),
                            borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                            border: Border.all(
                              color: AppTheme.primaryOrange.withValues(alpha: 0.7),
                              width: 1.0,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.5),
                                blurRadius: 10,
                                offset: const Offset(0, 3),
                              ),
                            ],
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.info_outline_rounded, size: 15, color: AppTheme.primaryOrange),
                              SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  'Press back again to exit',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: AppTheme.textPrimary,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: 0.2,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                  // 5. Exiting Session Overlay
                  if (_isExitingSession)
                    Positioned.fill(
                      child: Container(
                        color: Colors.black.withValues(alpha: 0.75),
                        child: const Center(
                          child: AppLoadingIndicator(
                            size: LoadingSize.medium,
                            label: 'Saving and exiting...',
                          ),
                        ),
                      ),
                    ),

                  // 6. Initial Booting / Emulator Initialization Overlay
                  if (_isBooting)
                    Positioned.fill(
                      child: Container(
                        color: Colors.black,
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              PlatformBadge(platform: platform, small: false),
                              const SizedBox(height: 16),
                              Text(
                                widget.game.title,
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppTheme.textPrimary,
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 0.3,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Slot ${widget.slot.slotNumber} • Initializing core...',
                                style: const TextStyle(
                                  color: AppTheme.primaryOrange,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 28),
                              const AppLoadingIndicator(
                                size: LoadingSize.medium,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildGbaScreen() {
    // GBA aspect ratio: 240 / 160 = 1.5 (3:2)
    final topTexId = _emulatorService.topTextureId;

    return AspectRatio(
      aspectRatio: 1.5,
      child: Container(
        margin: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: Colors.black,
          borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
          border: Border.all(color: AppTheme.cardBorder, width: 1.5),
        ),
        clipBehavior: Clip.antiAlias,
        child: topTexId != null
            ? Texture(textureId: topTexId)
            : CustomPaint(
                painter: GbaScreenPainter(_currentFrameImage),
              ),
      ),
    );
  }

  Widget _buildNdsDualScreen() {
    // NDS has two 256x192 screens (4:3 each) stacked vertically
    final topTexId = _emulatorService.topTextureId;
    final bottomTexId = _emulatorService.bottomTextureId;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Top Screen (Display)
        Flexible(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: AspectRatio(
              aspectRatio: 4 / 3,
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.black,
                  borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                  border: Border.all(color: AppTheme.cardBorder, width: 1.5),
                ),
                clipBehavior: Clip.antiAlias,
                child: topTexId != null
                    ? Texture(textureId: topTexId)
                    : CustomPaint(
                        painter: NdsScreenPainter(image: _currentFrameImage, isBottomScreen: false),
                      ),
              ),
            ),
          ),
        ),

        // Bottom Screen (Interactive Touchscreen)
        Flexible(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: AspectRatio(
              aspectRatio: 4 / 3,
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.black,
                  borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                  border: Border.all(color: AppTheme.primaryOrange.withValues(alpha: 0.5), width: 1.5),
                ),
                clipBehavior: Clip.antiAlias,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final screenW = constraints.maxWidth;
                    final screenH = constraints.maxHeight;
                    return Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: (event) => _handleNdsTouch(event.localPosition, screenW, screenH, isDown: true),
                      onPointerMove: (event) => _handleNdsTouch(event.localPosition, screenW, screenH, isDown: true),
                      onPointerUp: (event) => _handleNdsTouch(event.localPosition, screenW, screenH, isDown: false),
                      onPointerCancel: (event) => _handleNdsTouch(event.localPosition, screenW, screenH, isDown: false),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          bottomTexId != null
                              ? Texture(textureId: bottomTexId)
                              : CustomPaint(
                                  painter: NdsScreenPainter(image: _currentFrameImage, isBottomScreen: true),
                                ),
                          if (_showTouchCalibration)
                            _buildTouchCalibrationOverlay(screenW, screenH),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  void _handleNdsTouch(Offset localPos, double screenWidth, double screenHeight, {required bool isDown}) {
    if (screenWidth <= 0 || screenHeight <= 0) return;

    if (!isDown) {
      _lastTouchDsX = null;
      _lastTouchDsY = null;
      _isTouchActive = false;
      _touchInputManager.sendTouch(0, 0, false);
      if (_showTouchCalibration && mounted) {
        setState(() {});
      }
      return;
    }

    final point = TouchCoordinateTransformer.transform(
      localPosition: localPos,
      screenWidth: screenWidth,
      screenHeight: screenHeight,
    );
    if (point == null) return;

    _lastTouchDsX = point.x;
    _lastTouchDsY = point.y;
    _lastTouchRawPos = localPos;
    _isTouchActive = true;

    _touchInputManager.sendTouch(point.x, point.y, true);
    if (_showTouchCalibration && mounted) {
      setState(() {});
    }
  }

  Widget _buildTouchCalibrationOverlay(double screenW, double screenH) {
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(
            painter: TouchCalibrationPainter(
              touchPos: _isTouchActive ? _lastTouchRawPos : null,
              ndsX: _lastTouchDsX,
              ndsY: _lastTouchDsY,
              isDown: _isTouchActive,
            ),
          ),
          Positioned(
            top: 4,
            left: 4,
            right: 4,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: AppTheme.primaryOrange, width: 1),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    _isTouchActive ? 'TOUCH: DOWN' : 'TOUCH: UP',
                    style: TextStyle(
                      color: _isTouchActive ? Colors.greenAccent : Colors.redAccent,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    'DS: (${_lastTouchDsX ?? '-'}, ${_lastTouchDsY ?? '-'})',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      fontFamily: 'monospace',
                    ),
                  ),
                  Text(
                    '${screenW.toInt()}x${screenH.toInt()}',
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 10,
                      fontFamily: 'monospace',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNdsDualScreenLandscape() {
    final topTexId = _emulatorService.topTextureId;
    final bottomTexId = _emulatorService.bottomTextureId;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // Top Screen (Left)
          Flexible(
            child: AspectRatio(
              aspectRatio: 4 / 3,
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.black,
                  borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                  border: Border.all(color: AppTheme.cardBorder, width: 1.5),
                ),
                clipBehavior: Clip.antiAlias,
                child: topTexId != null
                    ? Texture(textureId: topTexId)
                    : CustomPaint(
                        painter: NdsScreenPainter(image: _currentFrameImage, isBottomScreen: false),
                      ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          // Bottom Screen (Right, Interactive Touchscreen)
          Flexible(
            child: AspectRatio(
              aspectRatio: 4 / 3,
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.black,
                  borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                  border: Border.all(color: AppTheme.primaryOrange.withValues(alpha: 0.5), width: 1.5),
                ),
                clipBehavior: Clip.antiAlias,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final screenW = constraints.maxWidth;
                    final screenH = constraints.maxHeight;
                    return Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: (event) => _handleNdsTouch(event.localPosition, screenW, screenH, isDown: true),
                      onPointerMove: (event) => _handleNdsTouch(event.localPosition, screenW, screenH, isDown: true),
                      onPointerUp: (event) => _handleNdsTouch(event.localPosition, screenW, screenH, isDown: false),
                      onPointerCancel: (event) => _handleNdsTouch(event.localPosition, screenW, screenH, isDown: false),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          bottomTexId != null
                              ? Texture(textureId: bottomTexId)
                              : CustomPaint(
                                  painter: NdsScreenPainter(image: _currentFrameImage, isBottomScreen: true),
                                ),
                          if (_showTouchCalibration)
                            _buildTouchCalibrationOverlay(screenW, screenH),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class GbaScreenPainter extends CustomPainter {
  final ui.Image? image;
  GbaScreenPainter(this.image);

  @override
  void paint(Canvas canvas, Size size) {
    if (image == null) {
      canvas.drawColor(const Color(0xFF0F172A), BlendMode.src);
      return;
    }
    final src = Rect.fromLTWH(0, 0, image!.width.toDouble(), image!.height.toDouble());
    final dst = Rect.fromLTWH(0, 0, size.width, size.height);
    final paint = Paint()..filterQuality = FilterQuality.none;
    canvas.drawImageRect(image!, src, dst, paint);
  }

  @override
  bool shouldRepaint(covariant GbaScreenPainter oldDelegate) => oldDelegate.image != image;
}

class NdsScreenPainter extends CustomPainter {
  final ui.Image? image;
  final bool isBottomScreen;

  NdsScreenPainter({this.image, required this.isBottomScreen});

  @override
  void paint(Canvas canvas, Size size) {
    if (image == null) {
      canvas.drawColor(const Color(0xFF0F172A), BlendMode.src);
      return;
    }

    final double screenHeight = image!.height / 2.0;
    final double topOffset = isBottomScreen ? screenHeight : 0.0;
    final src = Rect.fromLTWH(0, topOffset, image!.width.toDouble(), screenHeight);
    final dst = Rect.fromLTWH(0, 0, size.width, size.height);
    final paint = Paint()..filterQuality = FilterQuality.none;
    canvas.drawImageRect(image!, src, dst, paint);
  }

  @override
  bool shouldRepaint(covariant NdsScreenPainter oldDelegate) =>
      oldDelegate.image != image || oldDelegate.isBottomScreen != isBottomScreen;
}

class TouchCalibrationPainter extends CustomPainter {
  final Offset? touchPos;
  final int? ndsX;
  final int? ndsY;
  final bool isDown;

  TouchCalibrationPainter({
    this.touchPos,
    this.ndsX,
    this.ndsY,
    required this.isDown,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final borderPaint = Paint()
      ..color = AppTheme.primaryOrange.withValues(alpha: 0.3)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    // Corner guides
    const cornerSize = 12.0;
    // Top-Left (0, 0)
    canvas.drawLine(Offset.zero, const Offset(cornerSize, 0), borderPaint);
    canvas.drawLine(Offset.zero, const Offset(0, cornerSize), borderPaint);
    // Top-Right (255, 0)
    canvas.drawLine(Offset(size.width, 0), Offset(size.width - cornerSize, 0), borderPaint);
    canvas.drawLine(Offset(size.width, 0), Offset(size.width, cornerSize), borderPaint);
    // Bottom-Left (0, 191)
    canvas.drawLine(Offset(0, size.height), Offset(cornerSize, size.height), borderPaint);
    canvas.drawLine(Offset(0, size.height), Offset(0, size.height - cornerSize), borderPaint);
    // Bottom-Right (255, 191)
    canvas.drawLine(Offset(size.width, size.height), Offset(size.width - cornerSize, size.height), borderPaint);
    canvas.drawLine(Offset(size.width, size.height), Offset(size.width, size.height - cornerSize), borderPaint);

    // Center Crosshair target (128, 96)
    final center = Offset(size.width / 2, size.height / 2);
    final centerPaint = Paint()
      ..color = Colors.white24
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    canvas.drawLine(Offset(center.dx - 8, center.dy), Offset(center.dx + 8, center.dy), centerPaint);
    canvas.drawLine(Offset(center.dx, center.dy - 8), Offset(center.dx, center.dy + 8), centerPaint);

    // Active Touch Indicator
    if (touchPos != null && isDown) {
      final pos = touchPos!;
      final touchOuterPaint = Paint()
        ..color = AppTheme.primaryOrange.withValues(alpha: 0.8)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0;
      final touchInnerPaint = Paint()
        ..color = AppTheme.primaryOrange
        ..style = PaintingStyle.fill;
      final crossPaint = Paint()
        ..color = AppTheme.primaryOrange.withValues(alpha: 0.4)
        ..strokeWidth = 1.0;

      // Full crosshair
      canvas.drawLine(Offset(0, pos.dy), Offset(size.width, pos.dy), crossPaint);
      canvas.drawLine(Offset(pos.dx, 0), Offset(pos.dx, size.height), crossPaint);

      // Circles at point
      canvas.drawCircle(pos, 16.0, touchOuterPaint);
      canvas.drawCircle(pos, 4.0, touchInnerPaint);
    }
  }

  @override
  bool shouldRepaint(covariant TouchCalibrationPainter oldDelegate) {
    return oldDelegate.touchPos != touchPos ||
        oldDelegate.ndsX != ndsX ||
        oldDelegate.ndsY != ndsY ||
        oldDelegate.isDown != isDown;
  }
}
