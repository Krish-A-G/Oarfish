import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/theme/app_theme.dart';
import '../data/models/control_layout_config.dart';
import '../data/models/platform_type.dart';
import '../features/emulator/emulator_adapter_impl.dart';
import '../features/emulator/input/input_mapping_controller.dart';

/// Classic Nintendo button color palette
class ClassicButtonColors {
  static const Color redA = Color(0xFFE53935);
  static const Color greenB = Color(0xFF43A047);
  static const Color blueX = Color(0xFF1E88E5);
  static const Color yellowY = Color(0xFFFBC02D);
}

enum GamepadWing {
  full,
  left,
  right,
}

class GamepadControls extends StatefulWidget {
  final PlatformType platform;
  final Function(int keyMask) onKeyMaskChanged;
  final void Function(int dsX, int dsY, bool isTouching)? onTouchCamera;
  final double opacity;
  final double scale;
  final bool hapticsEnabled;
  final ControlLayoutMode layoutMode;
  final PovMappingMode povMappingMode;
  final double movementDeadZone;
  final double movementSensitivity;
  final double povDeadZone;
  final double povSensitivity;
  final ControlLayoutProfile? layoutProfile;
  final bool isLandscape;
  final GamepadWing wing;
  final bool isEditing;
  final ControlElement? selectedElement;
  final ValueChanged<ControlElement>? onSelectElement;
  final Function(ControlElement element, double newNormX, double newNormY)? onElementMoved;
  final Function(ControlElement element, double newScale)? onElementResized;

  const GamepadControls({
    super.key,
    required this.platform,
    required this.onKeyMaskChanged,
    this.onTouchCamera,
    this.opacity = 0.85,
    this.scale = 1.0,
    this.hapticsEnabled = true,
    this.layoutMode = ControlLayoutMode.classic,
    this.povMappingMode = PovMappingMode.shoulderAndFace,
    this.movementDeadZone = 0.18,
    this.movementSensitivity = 1.0,
    this.povDeadZone = 0.20,
    this.povSensitivity = 1.0,
    this.layoutProfile,
    this.isLandscape = false,
    this.wing = GamepadWing.full,
    this.isEditing = false,
    this.selectedElement,
    this.onSelectElement,
    this.onElementMoved,
    this.onElementResized,
  });

  @override
  State<GamepadControls> createState() => _GamepadControlsState();
}

class _GamepadControlsState extends State<GamepadControls> {
  late final InputMappingController _input;
  int _currentMask = 0;

  @override
  void initState() {
    super.initState();
    _input = InputMappingController(
      onKeyMaskChanged: _handleMaskChanged,
      onTouchCamera: (x, y, touching) => widget.onTouchCamera?.call(x, y, touching),
    );
  }

  @override
  void didUpdateWidget(covariant GamepadControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.layoutMode != widget.layoutMode ||
        oldWidget.povMappingMode != widget.povMappingMode ||
        (widget.isEditing && !oldWidget.isEditing)) {
      _input.releaseAll();
    }
  }

  @override
  void dispose() {
    _input.releaseAll();
    super.dispose();
  }

  void _handleMaskChanged(int newMask) {
    final newlyPressed = newMask & ~_currentMask;
    if (widget.hapticsEnabled && newlyPressed != 0) {
      HapticFeedback.selectionClick();
    }
    if (mounted) {
      setState(() {
        _currentMask = newMask;
      });
    } else {
      _currentMask = newMask;
    }
    widget.onKeyMaskChanged(newMask);
  }

  @override
  Widget build(BuildContext context) {
    // Dedicated Landscape Console Wings (Zero screen overlap)
    if (widget.wing == GamepadWing.left) {
      return _buildLeftConsoleWing();
    }
    if (widget.wing == GamepadWing.right) {
      return _buildRightConsoleWing();
    }

    final isNds = widget.platform == PlatformType.nds;
    final profile = widget.layoutProfile ??
        (widget.isLandscape
            ? ControlLayoutProfile.defaultLandscapeForMode(widget.layoutMode)
            : ControlLayoutProfile.defaultPortraitForMode(widget.layoutMode));

    // Unified Free-Canvas Layout for ALL 3 ControlLayoutModes (Portrait or generic full canvas)
    return Opacity(
      opacity: widget.opacity.clamp(0.2, 1.0),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final w = constraints.maxWidth > 0 && constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : 360.0;
          final h = constraints.maxHeight > 0 && constraints.maxHeight.isFinite
              ? constraints.maxHeight
              : 270.0;
          final compactScale = w < 340 ? 0.86 : 1.0;

          final defaults = widget.isLandscape
              ? ControlLayoutProfile.defaultLandscapeForMode(widget.layoutMode)
              : ControlLayoutProfile.defaultPortraitForMode(widget.layoutMode);

          final lLayout = profile.getLayout(
            ControlElement.lShoulder,
            defaults.elements[ControlElement.lShoulder] ??
                const ElementLayout(normalizedX: 0.15, normalizedY: 0.15),
          );
          final rLayout = profile.getLayout(
            ControlElement.rShoulder,
            defaults.elements[ControlElement.rShoulder] ??
                const ElementLayout(normalizedX: 0.85, normalizedY: 0.15),
          );
          final startSelectLayout = profile.getLayout(
            ControlElement.startSelect,
            defaults.elements[ControlElement.startSelect] ??
                const ElementLayout(normalizedX: 0.50, normalizedY: 0.88),
          );

          final List<Widget> children = [
            _wrapEditableElement(
              element: ControlElement.lShoulder,
              layout: lLayout,
              canvasW: w,
              canvasH: h,
              baseWidth: 76 * compactScale,
              baseHeight: 36 * compactScale,
              child: _buildShoulderButton(
                'L',
                EmulatorKeys.l,
                width: 76 * compactScale,
                height: 36 * compactScale,
              ),
            ),
            _wrapEditableElement(
              element: ControlElement.rShoulder,
              layout: rLayout,
              canvasW: w,
              canvasH: h,
              baseWidth: 76 * compactScale,
              baseHeight: 36 * compactScale,
              child: _buildShoulderButton(
                'R',
                EmulatorKeys.r,
                width: 76 * compactScale,
                height: 36 * compactScale,
              ),
            ),
            _wrapEditableElement(
              element: ControlElement.startSelect,
              layout: startSelectLayout,
              canvasW: w,
              canvasH: h,
              baseWidth: 184 * compactScale,
              baseHeight: 34 * compactScale,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildPillButton('SELECT', EmulatorKeys.select),
                  const SizedBox(width: 14),
                  _buildPillButton('START', EmulatorKeys.start),
                ],
              ),
            ),
          ];

          if (widget.layoutMode == ControlLayoutMode.classic) {
            final dpadLayout = profile.getLayout(
              ControlElement.dpad,
              defaults.elements[ControlElement.dpad]!,
            );
            final actionLayout = profile.getLayout(
              ControlElement.actionCluster,
              defaults.elements[ControlElement.actionCluster]!,
            );
            children.addAll([
              _wrapEditableElement(
                element: ControlElement.dpad,
                layout: dpadLayout,
                canvasW: w,
                canvasH: h,
                baseWidth: 136 * compactScale,
                baseHeight: 136 * compactScale,
                child: _buildDPad(size: 136 * compactScale),
              ),
              _wrapEditableElement(
                element: ControlElement.actionCluster,
                layout: actionLayout,
                canvasW: w,
                canvasH: h,
                baseWidth: 136 * compactScale,
                baseHeight: 136 * compactScale,
                child: isNds ? _buildNdsActionCluster() : _buildGbaActionCluster(),
              ),
            ]);
          } else {
            // Dual Joystick or Single POV Joystick + Movement Buttons
            if (widget.layoutMode == ControlLayoutMode.dualJoystick) {
              final leftStickLayout = profile.getLayout(
                ControlElement.leftJoystick,
                defaults.elements[ControlElement.leftJoystick]!,
              );
              final stickSize = 114.0 * compactScale;
              children.add(
                _wrapEditableElement(
                  element: ControlElement.leftJoystick,
                  layout: leftStickLayout,
                  canvasW: w,
                  canvasH: h,
                  baseWidth: stickSize,
                  baseHeight: stickSize,
                  child: _buildMovementJoystick(size: stickSize),
                ),
              );
            } else {
              final moveBtnLayout = profile.getLayout(
                ControlElement.movementButtons,
                defaults.elements[ControlElement.movementButtons]!,
              );
              final padSize = 118.0 * compactScale;
              children.add(
                _wrapEditableElement(
                  element: ControlElement.movementButtons,
                  layout: moveBtnLayout,
                  canvasW: w,
                  canvasH: h,
                  baseWidth: padSize,
                  baseHeight: padSize,
                  child: _buildSeparateMovementButtons(padSize: padSize),
                ),
              );
            }

            final actionLayout = profile.getLayout(
              ControlElement.actionCluster,
              defaults.elements[ControlElement.actionCluster]!,
            );
            final povLayout = profile.getLayout(
              ControlElement.povJoystick,
              defaults.elements[ControlElement.povJoystick]!,
            );
            final povSize = 108.0 * compactScale;
            children.addAll([
              _wrapEditableElement(
                element: ControlElement.actionCluster,
                layout: actionLayout,
                canvasW: w,
                canvasH: h,
                baseWidth: 82.0 * compactScale,
                baseHeight: (isNds ? 82.0 : 42.0) * compactScale,
                child: _buildCompactActionStrip(isNds: isNds),
              ),
              _wrapEditableElement(
                element: ControlElement.povJoystick,
                layout: povLayout,
                canvasW: w,
                canvasH: h,
                baseWidth: povSize,
                baseHeight: povSize,
                child: _buildPovJoystick(size: povSize),
              ),
            ]);
          }

          return Stack(
            clipBehavior: Clip.none,
            children: children,
          );
        },
      ),
    );
  }

  // ===========================================================================
  // Nintendo-Inspired Landscape Console Wings (Dedicated non-overlapping zones,
  // independently customizable per-game and per-layout-mode)
  // ===========================================================================
  Widget _buildLeftConsoleWing() {
    final profile = widget.layoutProfile ??
        ControlLayoutProfile.defaultLandscapeForMode(widget.layoutMode);
    final defaults = ControlLayoutProfile.defaultLandscapeForMode(widget.layoutMode);

    return Opacity(
      opacity: widget.opacity.clamp(0.2, 1.0),
      child: Container(
        decoration: const BoxDecoration(
          color: AppTheme.surface,
          border: Border(
            right: BorderSide(color: AppTheme.cardBorder, width: 1.2),
          ),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final w = constraints.maxWidth > 0 && constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : 150.0;
            final h = constraints.maxHeight > 0 && constraints.maxHeight.isFinite
                ? constraints.maxHeight
                : 340.0;
            final compact = h < 330 || w < 145;
            final ctrlSize = compact ? 106.0 : 120.0;

            final lLayout = profile.getLayout(
              ControlElement.lShoulder,
              defaults.elements[ControlElement.lShoulder]!,
            );
            final selectLayout = profile.getLayout(
              ControlElement.selectButton,
              defaults.elements[ControlElement.selectButton]!,
            );

            late final Widget primaryChild;
            late final ControlElement primaryElem;
            switch (widget.layoutMode) {
              case ControlLayoutMode.classic:
                primaryElem = ControlElement.dpad;
                primaryChild = _buildDPad(size: ctrlSize);
                break;
              case ControlLayoutMode.dualJoystick:
                primaryElem = ControlElement.leftJoystick;
                primaryChild = _buildMovementJoystick(size: ctrlSize);
                break;
              case ControlLayoutMode.povJoystick:
                primaryElem = ControlElement.movementButtons;
                primaryChild = _buildSeparateMovementButtons(padSize: ctrlSize);
                break;
            }
            final primaryLayout = profile.getLayout(
              primaryElem,
              defaults.elements[primaryElem]!,
            );

            return Stack(
              clipBehavior: Clip.none,
              children: [
                _wrapEditableElement(
                  element: ControlElement.lShoulder,
                  layout: lLayout,
                  canvasW: w,
                  canvasH: h,
                  baseWidth: 68,
                  baseHeight: 32,
                  child: _buildShoulderButton('L', EmulatorKeys.l, width: 68, height: 32),
                ),
                _wrapEditableElement(
                  element: primaryElem,
                  layout: primaryLayout,
                  canvasW: w,
                  canvasH: h,
                  baseWidth: ctrlSize,
                  baseHeight: ctrlSize,
                  child: primaryChild,
                ),
                _wrapEditableElement(
                  element: ControlElement.selectButton,
                  layout: selectLayout,
                  canvasW: w,
                  canvasH: h,
                  baseWidth: 74,
                  baseHeight: 28,
                  child: _buildPillButton('SELECT', EmulatorKeys.select),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildRightConsoleWing() {
    final isNds = widget.platform == PlatformType.nds;
    final profile = widget.layoutProfile ??
        ControlLayoutProfile.defaultLandscapeForMode(widget.layoutMode);
    final defaults = ControlLayoutProfile.defaultLandscapeForMode(widget.layoutMode);

    return Opacity(
      opacity: widget.opacity.clamp(0.2, 1.0),
      child: Container(
        decoration: const BoxDecoration(
          color: AppTheme.surface,
          border: Border(
            left: BorderSide(color: AppTheme.cardBorder, width: 1.2),
          ),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final w = constraints.maxWidth > 0 && constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : 150.0;
            final h = constraints.maxHeight > 0 && constraints.maxHeight.isFinite
                ? constraints.maxHeight
                : 340.0;
            final compact = h < 340 || w < 145;

            final rLayout = profile.getLayout(
              ControlElement.rShoulder,
              defaults.elements[ControlElement.rShoulder]!,
            );
            final actionLayout = profile.getLayout(
              ControlElement.actionCluster,
              defaults.elements[ControlElement.actionCluster]!,
            );
            final startLayout = profile.getLayout(
              ControlElement.startButton,
              defaults.elements[ControlElement.startButton]!,
            );

            final List<Widget> children = [
              _wrapEditableElement(
                element: ControlElement.rShoulder,
                layout: rLayout,
                canvasW: w,
                canvasH: h,
                baseWidth: 68,
                baseHeight: 32,
                child: _buildShoulderButton('R', EmulatorKeys.r, width: 68, height: 32),
              ),
              _wrapEditableElement(
                element: ControlElement.startButton,
                layout: startLayout,
                canvasW: w,
                canvasH: h,
                baseWidth: 68,
                baseHeight: 28,
                child: _buildPillButton('START', EmulatorKeys.start),
              ),
            ];

            if (widget.layoutMode == ControlLayoutMode.classic) {
              final clusterSize = compact ? 116.0 : 128.0;
              children.add(
                _wrapEditableElement(
                  element: ControlElement.actionCluster,
                  layout: actionLayout,
                  canvasW: w,
                  canvasH: h,
                  baseWidth: clusterSize,
                  baseHeight: clusterSize,
                  child: isNds ? _buildNdsActionCluster() : _buildGbaActionCluster(),
                ),
              );
            } else {
              final povLayout = profile.getLayout(
                ControlElement.povJoystick,
                defaults.elements[ControlElement.povJoystick]!,
              );
              final povSize = compact ? 86.0 : 96.0;
              children.addAll([
                _wrapEditableElement(
                  element: ControlElement.povJoystick,
                  layout: povLayout,
                  canvasW: w,
                  canvasH: h,
                  baseWidth: povSize,
                  baseHeight: povSize,
                  child: _buildPovJoystick(size: povSize),
                ),
                _wrapEditableElement(
                  element: ControlElement.actionCluster,
                  layout: actionLayout,
                  canvasW: w,
                  canvasH: h,
                  baseWidth: compact ? 116.0 : 132.0,
                  baseHeight: isNds ? 74.0 : 38.0,
                  child: _buildCompactActionRow(isNds: isNds),
                ),
              ]);
            }

            return Stack(
              clipBehavior: Clip.none,
              children: children,
            );
          },
        ),
      ),
    );
  }

  // ===========================================================================
  // Editable Canvas Wrapper (Direct Manipulation)
  // ===========================================================================
  Widget _wrapEditableElement({
    required ControlElement element,
    required ElementLayout layout,
    required double canvasW,
    required double canvasH,
    required double baseWidth,
    required double baseHeight,
    required Widget child,
  }) {
    final double effectiveScale = layout.scale * widget.scale;
    final double elementWidth = baseWidth * effectiveScale;
    final double elementHeight = baseHeight * effectiveScale;
    final double elementLeft = ((canvasW * layout.normalizedX) - (elementWidth / 2))
        .clamp(0.0, (canvasW - elementWidth).clamp(0.0, canvasW));
    final double elementTop = ((canvasH * layout.normalizedY) - (elementHeight / 2))
        .clamp(0.0, (canvasH - elementHeight).clamp(0.0, canvasH));

    final Widget scaledChild = SizedBox(
      width: elementWidth,
      height: elementHeight,
      child: FittedBox(
        fit: BoxFit.contain,
        alignment: Alignment.center,
        child: child,
      ),
    );

    if (!widget.isEditing) {
      return Positioned(
        left: elementLeft,
        top: elementTop,
        child: scaledChild,
      );
    }

    final isSelected = widget.selectedElement == element;

    return Positioned(
      left: elementLeft,
      top: elementTop,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onSelectElement?.call(element),
        onPanUpdate: (details) {
          final newX = ((elementLeft + details.delta.dx + (elementWidth / 2)) / canvasW)
              .clamp(0.05, 0.95);
          final newY = ((elementTop + details.delta.dy + (elementHeight / 2)) / canvasH)
              .clamp(0.05, 0.95);
          widget.onElementMoved?.call(element, newX, newY);
        },
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              decoration: BoxDecoration(
                border: Border.all(
                  color: isSelected
                      ? AppTheme.primaryOrange
                      : AppTheme.cardBorder.withValues(alpha: 0.6),
                  width: isSelected ? 2.0 : 1.0,
                ),
                borderRadius: BorderRadius.circular(10),
                color: isSelected
                    ? AppTheme.primaryOrange.withValues(alpha: 0.12)
                    : Colors.transparent,
              ),
              child: AbsorbPointer(
                absorbing: true,
                child: scaledChild,
              ),
            ),
            if (isSelected)
              Positioned(
                right: -6,
                bottom: -6,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanUpdate: (details) {
                    final delta = (details.delta.dx + details.delta.dy) * 0.005;
                    final newScale = (layout.scale + delta).clamp(0.7, 1.4);
                    widget.onElementResized?.call(element, newScale);
                  },
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: const BoxDecoration(
                      color: AppTheme.primaryOrange,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.aspect_ratio_rounded,
                      size: 13,
                      color: Colors.black,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // Layout A: Classic Continuous 8-Way D-Pad
  // ===========================================================================
  Widget _buildDPad({double size = 136.0}) {
    final isUp = (_currentMask & EmulatorKeys.up) != 0;
    final isDown = (_currentMask & EmulatorKeys.down) != 0;
    final isLeft = (_currentMask & EmulatorKeys.left) != 0;
    final isRight = (_currentMask & EmulatorKeys.right) != 0;
    final armWidth = size * (44.0 / 136.0);
    final armLength = size * (48.0 / 136.0);

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) => _input.updateDpadPointer(
        pointerId: e.pointer,
        localPosition: e.localPosition,
        padSize: size,
      ),
      onPointerMove: (e) => _input.updateDpadPointer(
        pointerId: e.pointer,
        localPosition: e.localPosition,
        padSize: size,
      ),
      onPointerUp: (e) => _input.releasePointer(e.pointer),
      onPointerCancel: (e) => _input.releasePointer(e.pointer),
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(
              width: armWidth,
              height: armWidth,
              decoration: const BoxDecoration(
                color: AppTheme.surfaceElevated,
                shape: BoxShape.circle,
              ),
            ),
            Positioned(
              top: 0,
              child: _buildDPadArmVisual(
                Icons.arrow_drop_up,
                isUp,
                width: armWidth,
                height: armLength,
              ),
            ),
            Positioned(
              bottom: 0,
              child: _buildDPadArmVisual(
                Icons.arrow_drop_down,
                isDown,
                width: armWidth,
                height: armLength,
              ),
            ),
            Positioned(
              left: 0,
              child: _buildDPadArmVisual(
                Icons.arrow_left,
                isLeft,
                width: armLength,
                height: armWidth,
              ),
            ),
            Positioned(
              right: 0,
              child: _buildDPadArmVisual(
                Icons.arrow_right,
                isRight,
                width: armLength,
                height: armWidth,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDPadArmVisual(
    IconData icon,
    bool isPressed, {
    required double width,
    required double height,
  }) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: isPressed ? AppTheme.primaryOrange : AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
        border: Border.all(
          color: isPressed ? AppTheme.primaryOrange : AppTheme.cardBorder,
          width: 1.2,
        ),
        boxShadow: isPressed
            ? [
                BoxShadow(
                  color: AppTheme.primaryOrange.withValues(alpha: 0.4),
                  blurRadius: 6,
                  spreadRadius: 1,
                )
              ]
            : null,
      ),
      child: Center(
        child: Icon(
          icon,
          size: width * 0.65,
          color: isPressed ? Colors.black : AppTheme.textPrimary,
        ),
      ),
    );
  }

  // ===========================================================================
  // Layout B & C: Analog-Style Joysticks (Movement + POV/Camera)
  // ===========================================================================
  Widget _buildMovementJoystick({double size = 120.0}) {
    final radius = size / 2.0;
    final offset = _input.leftStickOffset;
    final isActive = (_currentMask &
            (EmulatorKeys.up | EmulatorKeys.down | EmulatorKeys.left | EmulatorKeys.right)) !=
        0;

    return _buildJoystickWidget(
      size: size,
      label: 'MOVE',
      accentColor: AppTheme.primaryOrange,
      stickOffset: offset,
      isActive: isActive,
      onPointer: (e) => _input.updateLeftJoystick(
        pointerId: e.pointer,
        localPosition: e.localPosition,
        radius: radius,
        deadZone: widget.movementDeadZone,
        sensitivity: widget.movementSensitivity,
      ),
      onRelease: (id) => _input.releasePointer(id),
    );
  }

  Widget _buildPovJoystick({double size = 112.0}) {
    final radius = size / 2.0;
    final offset = _input.rightStickOffset;
    final isActive = offset != Offset.zero;

    return _buildJoystickWidget(
      size: size,
      label: 'POV',
      accentColor: ClassicButtonColors.blueX,
      stickOffset: offset,
      isActive: isActive,
      onPointer: (e) => _input.updatePovJoystick(
        pointerId: e.pointer,
        localPosition: e.localPosition,
        radius: radius,
        povMode: widget.povMappingMode,
        deadZone: widget.povDeadZone,
        sensitivity: widget.povSensitivity,
      ),
      onRelease: (id) => _input.releasePointer(id),
    );
  }

  Widget _buildJoystickWidget({
    required double size,
    required String label,
    required Color accentColor,
    required Offset stickOffset,
    required bool isActive,
    required ValueChanged<PointerEvent> onPointer,
    required ValueChanged<int> onRelease,
  }) {
    final puckSize = size * 0.42;
    final maxTravel = (size - puckSize) * 0.45;

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: onPointer,
      onPointerMove: onPointer,
      onPointerUp: (e) => onRelease(e.pointer),
      onPointerCancel: (e) => onRelease(e.pointer),
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Outer gate ring
            Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                color: AppTheme.surfaceElevated.withValues(alpha: 0.75),
                shape: BoxShape.circle,
                border: Border.all(
                  color: isActive ? accentColor.withValues(alpha: 0.85) : AppTheme.cardBorder,
                  width: 1.5,
                ),
              ),
              child: Align(
                alignment: const Alignment(0, 0.78),
                child: Text(
                  label,
                  style: TextStyle(
                    color: AppTheme.textMuted.withValues(alpha: 0.7),
                    fontSize: 8.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
            ),
            // Inner thumb puck
            Transform.translate(
              offset: Offset(stickOffset.dx * maxTravel, stickOffset.dy * maxTravel),
              child: Container(
                width: puckSize,
                height: puckSize,
                decoration: BoxDecoration(
                  color: isActive ? accentColor : const Color(0xFF282830),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: isActive ? Colors.white70 : AppTheme.cardBorderActive,
                    width: 1.5,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: isActive ? accentColor.withValues(alpha: 0.35) : Colors.black54,
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // Layout C: Spacious Separate Movement Buttons
  // ===========================================================================
  Widget _buildSeparateMovementButtons({double padSize = 132.0}) {
    final btnSize = padSize * 0.32;
    return SizedBox(
      width: padSize,
      height: padSize,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned(
            top: 0,
            child: _buildDirButton(Icons.keyboard_arrow_up_rounded, EmulatorKeys.up, btnSize),
          ),
          Positioned(
            bottom: 0,
            child: _buildDirButton(Icons.keyboard_arrow_down_rounded, EmulatorKeys.down, btnSize),
          ),
          Positioned(
            left: 0,
            child: _buildDirButton(Icons.keyboard_arrow_left_rounded, EmulatorKeys.left, btnSize),
          ),
          Positioned(
            right: 0,
            child: _buildDirButton(Icons.keyboard_arrow_right_rounded, EmulatorKeys.right, btnSize),
          ),
        ],
      ),
    );
  }

  Widget _buildDirButton(IconData icon, int keyBit, double size) {
    final isPressed = (_currentMask & keyBit) != 0;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) => _input.pressButton(e.pointer, keyBit),
      onPointerUp: (e) => _input.releasePointer(e.pointer),
      onPointerCancel: (e) => _input.releasePointer(e.pointer),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: isPressed ? AppTheme.primaryOrange : AppTheme.surfaceElevated,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isPressed ? AppTheme.primaryOrange : AppTheme.cardBorder,
            width: 1.4,
          ),
        ),
        child: Icon(
          icon,
          size: size * 0.62,
          color: isPressed ? Colors.black : AppTheme.textPrimary,
        ),
      ),
    );
  }

  // ===========================================================================
  // Action Clusters (Classic + Compact Joystick Pairings)
  // ===========================================================================
  Widget _buildGbaActionCluster() {
    return SizedBox(
      width: 126,
      height: 106,
      child: Stack(
        children: [
          Positioned(
            bottom: 4,
            left: 4,
            child: _buildClassicActionButton(
              label: 'B',
              keyBit: EmulatorKeys.b,
              color: ClassicButtonColors.greenB,
              size: 46,
            ),
          ),
          Positioned(
            top: 4,
            right: 4,
            child: _buildClassicActionButton(
              label: 'A',
              keyBit: EmulatorKeys.a,
              color: ClassicButtonColors.redA,
              size: 46,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNdsActionCluster() {
    return SizedBox(
      width: 136,
      height: 136,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned(
            left: 0,
            child: _buildClassicActionButton(
              label: 'Y',
              keyBit: EmulatorKeys.y,
              color: ClassicButtonColors.yellowY,
              size: 42,
              textColor: Colors.black,
            ),
          ),
          Positioned(
            top: 0,
            child: _buildClassicActionButton(
              label: 'X',
              keyBit: EmulatorKeys.x,
              color: ClassicButtonColors.blueX,
              size: 42,
            ),
          ),
          Positioned(
            bottom: 0,
            child: _buildClassicActionButton(
              label: 'B',
              keyBit: EmulatorKeys.b,
              color: ClassicButtonColors.greenB,
              size: 42,
            ),
          ),
          Positioned(
            right: 0,
            child: _buildClassicActionButton(
              label: 'A',
              keyBit: EmulatorKeys.a,
              color: ClassicButtonColors.redA,
              size: 42,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompactActionStrip({required bool isNds}) {
    if (!isNds) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildClassicActionButton(label: 'A', keyBit: EmulatorKeys.a, color: ClassicButtonColors.redA, size: 36),
          const SizedBox(height: 8),
          _buildClassicActionButton(label: 'B', keyBit: EmulatorKeys.b, color: ClassicButtonColors.greenB, size: 36),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildClassicActionButton(label: 'X', keyBit: EmulatorKeys.x, color: ClassicButtonColors.blueX, size: 32),
            const SizedBox(width: 6),
            _buildClassicActionButton(label: 'A', keyBit: EmulatorKeys.a, color: ClassicButtonColors.redA, size: 32),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildClassicActionButton(label: 'Y', keyBit: EmulatorKeys.y, color: ClassicButtonColors.yellowY, size: 32, textColor: Colors.black),
            const SizedBox(width: 6),
            _buildClassicActionButton(label: 'B', keyBit: EmulatorKeys.b, color: ClassicButtonColors.greenB, size: 32),
          ],
        ),
      ],
    );
  }

  Widget _buildCompactActionRow({required bool isNds}) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      alignment: WrapAlignment.center,
      children: [
        _buildClassicActionButton(label: 'A', keyBit: EmulatorKeys.a, color: ClassicButtonColors.redA, size: 34),
        _buildClassicActionButton(label: 'B', keyBit: EmulatorKeys.b, color: ClassicButtonColors.greenB, size: 34),
        if (isNds) ...[
          _buildClassicActionButton(label: 'X', keyBit: EmulatorKeys.x, color: ClassicButtonColors.blueX, size: 34),
          _buildClassicActionButton(label: 'Y', keyBit: EmulatorKeys.y, color: ClassicButtonColors.yellowY, size: 34, textColor: Colors.black),
        ],
      ],
    );
  }

  Widget _buildClassicActionButton({
    required String label,
    required int keyBit,
    required Color color,
    required double size,
    Color textColor = Colors.white,
  }) {
    final isPressed = (_currentMask & keyBit) != 0;

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) => _input.pressButton(e.pointer, keyBit),
      onPointerUp: (e) => _input.releasePointer(e.pointer),
      onPointerCancel: (e) => _input.releasePointer(e.pointer),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: isPressed ? color : AppTheme.surfaceElevated,
          shape: BoxShape.circle,
          border: Border.all(
            color: isPressed ? color : color.withValues(alpha: 0.75),
            width: 2.0,
          ),
          boxShadow: [
            BoxShadow(
              color: isPressed ? color.withValues(alpha: 0.5) : Colors.black38,
              blurRadius: isPressed ? 8 : 4,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              color: isPressed ? textColor : color,
              fontWeight: FontWeight.w900,
              fontSize: size * 0.42,
              letterSpacing: 0.5,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildShoulderButton(
    String label,
    int keyBit, {
    double width = 76,
    double height = 36,
  }) {
    final isPressed = (_currentMask & keyBit) != 0;

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) => _input.pressButton(e.pointer, keyBit),
      onPointerUp: (e) => _input.releasePointer(e.pointer),
      onPointerCancel: (e) => _input.releasePointer(e.pointer),
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: isPressed ? AppTheme.primaryOrange : AppTheme.surfaceElevated,
          borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
          border: Border.all(
            color: isPressed ? AppTheme.primaryOrange : AppTheme.cardBorder,
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: isPressed ? AppTheme.primaryOrange.withValues(alpha: 0.3) : Colors.black26,
              blurRadius: 4,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              color: isPressed ? Colors.black : AppTheme.textPrimary,
              fontWeight: FontWeight.bold,
              fontSize: 14,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPillButton(String label, int keyBit) {
    final isPressed = (_currentMask & keyBit) != 0;

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) => _input.pressButton(e.pointer, keyBit),
      onPointerUp: (e) => _input.releasePointer(e.pointer),
      onPointerCancel: (e) => _input.releasePointer(e.pointer),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: isPressed ? AppTheme.primaryOrange : AppTheme.surfaceElevated,
          borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
          border: Border.all(
            color: isPressed ? AppTheme.primaryOrange : AppTheme.cardBorder,
            width: 1.0,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isPressed ? Colors.black : AppTheme.textSecondary,
            fontSize: 10,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.8,
          ),
        ),
      ),
    );
  }
}
