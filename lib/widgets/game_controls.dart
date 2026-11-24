import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/theme/app_theme.dart';
import '../data/models/control_layout_config.dart';
import '../data/models/platform_type.dart';
import '../features/emulator/emulator_adapter_impl.dart';

/// Classic Nintendo button color palette
class ClassicButtonColors {
  static const Color redA = Color(0xFFE53935);
  static const Color greenB = Color(0xFF43A047);
  static const Color blueX = Color(0xFF1E88E5);
  static const Color yellowY = Color(0xFFFBC02D);
}

class GamepadControls extends StatefulWidget {
  final PlatformType platform;
  final Function(int keyMask) onKeyMaskChanged;
  final double opacity;
  final double scale;
  final bool hapticsEnabled;
  final ControlLayoutProfile? layoutProfile;
  final bool isLandscape;
  final bool isEditing;
  final ControlElement? selectedElement;
  final ValueChanged<ControlElement>? onSelectElement;
  final Function(ControlElement element, double newNormX, double newNormY)? onElementMoved;
  final Function(ControlElement element, double newScale)? onElementResized;

  const GamepadControls({
    super.key,
    required this.platform,
    required this.onKeyMaskChanged,
    this.opacity = 0.85,
    this.scale = 1.0,
    this.hapticsEnabled = true,
    this.layoutProfile,
    this.isLandscape = false,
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
  int _currentMask = 0;
  final Map<int, int> _dpadPointers = {};

  void _pressKey(int keyBit) {
    if ((_currentMask & keyBit) == 0) {
      if (widget.hapticsEnabled) HapticFeedback.selectionClick();
      setState(() {
        _currentMask |= keyBit;
      });
      widget.onKeyMaskChanged(_currentMask);
    }
  }

  void _releaseKey(int keyBit) {
    if ((_currentMask & keyBit) != 0) {
      setState(() {
        _currentMask &= ~keyBit;
      });
      widget.onKeyMaskChanged(_currentMask);
    }
  }

  // ===========================================================================
  // Continuous D-Pad Glide Mathematics & Multi-Pointer Tracking
  // ===========================================================================
  void _handleDpadPointer(int pointerId, Offset localPos, double dpadSize) {
    final center = Offset(dpadSize / 2, dpadSize / 2);
    final dx = localPos.dx - center.dx;
    final dy = localPos.dy - center.dy;
    final dist = math.sqrt(dx * dx + dy * dy);
    final radius = dpadSize / 2;

    // 1. Center deadzone (neutral position)
    if (dist < radius * 0.22) {
      _dpadPointers[pointerId] = 0;
      _updateCombinedDpadMask();
      return;
    }

    // 2. Dragged too far outside D-pad radius (cancel input)
    if (dist > radius * 1.55) {
      _dpadPointers[pointerId] = 0;
      _updateCombinedDpadMask();
      return;
    }

    // 3. Divide circle into 8 sectors (45 degrees each)
    // angle in radians: -pi to +pi (0 = Right, pi/2 = Down, +/-pi = Left, -pi/2 = Up)
    final angle = math.atan2(dy, dx);
    const pi = math.pi;
    const octant = pi / 4;
    const halfOctant = pi / 8;

    int mask = 0;
    if (angle >= -halfOctant && angle < halfOctant) {
      // Right
      mask = EmulatorKeys.right;
    } else if (angle >= halfOctant && angle < halfOctant + octant) {
      // Down + Right (Diagonal)
      mask = EmulatorKeys.down | EmulatorKeys.right;
    } else if (angle >= halfOctant + octant && angle < halfOctant + 2 * octant) {
      // Down
      mask = EmulatorKeys.down;
    } else if (angle >= halfOctant + 2 * octant && angle < halfOctant + 3 * octant) {
      // Down + Left (Diagonal)
      mask = EmulatorKeys.down | EmulatorKeys.left;
    } else if (angle >= halfOctant + 3 * octant || angle < -(halfOctant + 3 * octant)) {
      // Left
      mask = EmulatorKeys.left;
    } else if (angle >= -(halfOctant + 3 * octant) && angle < -(halfOctant + 2 * octant)) {
      // Up + Left (Diagonal)
      mask = EmulatorKeys.up | EmulatorKeys.left;
    } else if (angle >= -(halfOctant + 2 * octant) && angle < -(halfOctant + octant)) {
      // Up
      mask = EmulatorKeys.up;
    } else {
      // Up + Right (Diagonal)
      mask = EmulatorKeys.up | EmulatorKeys.right;
    }

    final oldMask = _dpadPointers[pointerId] ?? 0;
    if (oldMask != mask) {
      if (widget.hapticsEnabled && mask != 0) {
        HapticFeedback.selectionClick();
      }
      _dpadPointers[pointerId] = mask;
      _updateCombinedDpadMask();
    }
  }

  void _releaseDpadPointer(int pointerId) {
    if (_dpadPointers.containsKey(pointerId)) {
      _dpadPointers.remove(pointerId);
      _updateCombinedDpadMask();
    }
  }

  void _updateCombinedDpadMask() {
    int dpadMask = 0;
    for (final m in _dpadPointers.values) {
      dpadMask |= m;
    }
    const allDpadBits = EmulatorKeys.up | EmulatorKeys.down | EmulatorKeys.left | EmulatorKeys.right;
    final newMask = (_currentMask & ~allDpadBits) | dpadMask;
    if (newMask != _currentMask) {
      setState(() {
        _currentMask = newMask;
      });
      widget.onKeyMaskChanged(_currentMask);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isNds = widget.platform == PlatformType.nds;

    // If custom layout profile is specified and we have free canvas layout
    if (widget.layoutProfile != null) {
      return Opacity(
        opacity: widget.opacity.clamp(0.2, 1.0),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final w = constraints.maxWidth;
            final h = constraints.maxHeight;
            final profile = widget.layoutProfile!;

            final defaultDpad = widget.isLandscape
                ? const ElementLayout(normalizedX: 0.12, normalizedY: 0.72)
                : const ElementLayout(normalizedX: 0.20, normalizedY: 0.55);
            final defaultAction = widget.isLandscape
                ? const ElementLayout(normalizedX: 0.88, normalizedY: 0.72)
                : const ElementLayout(normalizedX: 0.80, normalizedY: 0.55);
            final defaultStartSelect = widget.isLandscape
                ? const ElementLayout(normalizedX: 0.50, normalizedY: 0.92, scale: 0.9)
                : const ElementLayout(normalizedX: 0.50, normalizedY: 0.88, scale: 1.0);
            final defaultL = widget.isLandscape
                ? const ElementLayout(normalizedX: 0.08, normalizedY: 0.22)
                : const ElementLayout(normalizedX: 0.15, normalizedY: 0.15);
            final defaultR = widget.isLandscape
                ? const ElementLayout(normalizedX: 0.92, normalizedY: 0.22)
                : const ElementLayout(normalizedX: 0.85, normalizedY: 0.15);

            final dpadLayout = profile.getLayout(ControlElement.dpad, defaultDpad);
            final actionLayout = profile.getLayout(ControlElement.actionCluster, defaultAction);
            final startSelectLayout = profile.getLayout(ControlElement.startSelect, defaultStartSelect);
            final lLayout = profile.getLayout(ControlElement.lShoulder, defaultL);
            final rLayout = profile.getLayout(ControlElement.rShoulder, defaultR);

            return Stack(
              clipBehavior: Clip.none,
              children: [
                // L Shoulder
                _wrapEditableElement(
                  element: ControlElement.lShoulder,
                  layout: lLayout,
                  canvasW: w,
                  canvasH: h,
                  baseWidth: 76,
                  baseHeight: 36,
                  child: _buildShoulderButton('L', EmulatorKeys.l),
                ),
                // R Shoulder
                _wrapEditableElement(
                  element: ControlElement.rShoulder,
                  layout: rLayout,
                  canvasW: w,
                  canvasH: h,
                  baseWidth: 76,
                  baseHeight: 36,
                  child: _buildShoulderButton('R', EmulatorKeys.r),
                ),
                // D-Pad
                _wrapEditableElement(
                  element: ControlElement.dpad,
                  layout: dpadLayout,
                  canvasW: w,
                  canvasH: h,
                  baseWidth: 136,
                  baseHeight: 136,
                  child: _buildDPad(),
                ),
                // Actions (A/B/X/Y)
                _wrapEditableElement(
                  element: ControlElement.actionCluster,
                  layout: actionLayout,
                  canvasW: w,
                  canvasH: h,
                  baseWidth: 136,
                  baseHeight: 136,
                  child: isNds ? _buildNdsActionCluster() : _buildGbaActionCluster(),
                ),
                // Start & Select
                _wrapEditableElement(
                  element: ControlElement.startSelect,
                  layout: startSelectLayout,
                  canvasW: w,
                  canvasH: h,
                  baseWidth: 160,
                  baseHeight: 36,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildPillButton('SELECT', EmulatorKeys.select),
                      const SizedBox(width: 14),
                      _buildPillButton('START', EmulatorKeys.start),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      );
    }

    // Default Portrait / Stacked layout
    return Opacity(
      opacity: widget.opacity.clamp(0.2, 1.0),
      child: Transform.scale(
        scale: widget.scale.clamp(0.7, 1.4),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // L and R Shoulder Buttons
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _buildShoulderButton('L', EmulatorKeys.l),
                  _buildShoulderButton('R', EmulatorKeys.r),
                ],
              ),
              const SizedBox(height: 8),

              // Main controls row: D-pad on left, Action buttons on right
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  // D-PAD with continuous gliding
                  _buildDPad(),

                  // ACTION BUTTONS (Classic Nintendo Colors)
                  isNds ? _buildNdsActionCluster() : _buildGbaActionCluster(),
                ],
              ),

              const SizedBox(height: 8),

              // Start & Select buttons row
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _buildPillButton('SELECT', EmulatorKeys.select),
                  const SizedBox(width: 20),
                  _buildPillButton('START', EmulatorKeys.start),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _wrapEditableElement({
    required ControlElement element,
    required ElementLayout layout,
    required double canvasW,
    required double canvasH,
    required double baseWidth,
    required double baseHeight,
    required Widget child,
  }) {
    final double elementWidth = baseWidth * layout.scale * widget.scale;
    final double elementHeight = baseHeight * layout.scale * widget.scale;
    final double elementLeft = (canvasW * layout.normalizedX) - (elementWidth / 2);
    final double elementTop = (canvasH * layout.normalizedY) - (elementHeight / 2);

    if (!widget.isEditing) {
      return Positioned(
        left: elementLeft,
        top: elementTop,
        child: Transform.scale(
          scale: layout.scale * widget.scale,
          child: child,
        ),
      );
    }

    final isSelected = widget.selectedElement == element;

    return Positioned(
      left: elementLeft.clamp(0.0, canvasW - elementWidth),
      top: elementTop.clamp(0.0, canvasH - elementHeight),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onSelectElement?.call(element),
        onPanUpdate: (details) {
          final newX = ((elementLeft + details.delta.dx + (elementWidth / 2)) / canvasW).clamp(0.05, 0.95);
          final newY = ((elementTop + details.delta.dy + (elementHeight / 2)) / canvasH).clamp(0.05, 0.95);
          widget.onElementMoved?.call(element, newX, newY);
        },
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              decoration: BoxDecoration(
                border: Border.all(
                  color: isSelected ? AppTheme.primaryOrange : AppTheme.cardBorder.withValues(alpha: 0.6),
                  width: isSelected ? 2.0 : 1.0,
                ),
                borderRadius: BorderRadius.circular(10),
                color: isSelected
                    ? AppTheme.primaryOrange.withValues(alpha: 0.12)
                    : Colors.transparent,
              ),
              padding: const EdgeInsets.all(3),
              child: Transform.scale(
                scale: layout.scale * widget.scale,
                child: AbsorbPointer(
                  absorbing: true, // Disable game input during editing
                  child: child,
                ),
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

  Widget _buildShoulderButton(String label, int keyBit) {
    final isPressed = (_currentMask & keyBit) != 0;

    return Listener(
      onPointerDown: (_) => _pressKey(keyBit),
      onPointerUp: (_) => _releaseKey(keyBit),
      onPointerCancel: (_) => _releaseKey(keyBit),
      child: Container(
        width: 76,
        height: 36,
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

  Widget _buildDPad() {
    const double dpadSize = 136.0;

    final isUp = (_currentMask & EmulatorKeys.up) != 0;
    final isDown = (_currentMask & EmulatorKeys.down) != 0;
    final isLeft = (_currentMask & EmulatorKeys.left) != 0;
    final isRight = (_currentMask & EmulatorKeys.right) != 0;

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (event) => _handleDpadPointer(event.pointer, event.localPosition, dpadSize),
      onPointerMove: (event) => _handleDpadPointer(event.pointer, event.localPosition, dpadSize),
      onPointerUp: (event) => _releaseDpadPointer(event.pointer),
      onPointerCancel: (event) => _releaseDpadPointer(event.pointer),
      child: SizedBox(
        width: dpadSize,
        height: dpadSize,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Center circular junction
            Container(
              width: 44,
              height: 44,
              decoration: const BoxDecoration(
                color: AppTheme.surfaceElevated,
                shape: BoxShape.circle,
              ),
            ),
            // UP Arm
            Positioned(
              top: 0,
              child: _buildDPadArmVisual(Icons.arrow_drop_up, isUp, isHorizontal: false),
            ),
            // DOWN Arm
            Positioned(
              bottom: 0,
              child: _buildDPadArmVisual(Icons.arrow_drop_down, isDown, isHorizontal: false),
            ),
            // LEFT Arm
            Positioned(
              left: 0,
              child: _buildDPadArmVisual(Icons.arrow_left, isLeft, isHorizontal: true),
            ),
            // RIGHT Arm
            Positioned(
              right: 0,
              child: _buildDPadArmVisual(Icons.arrow_right, isRight, isHorizontal: true),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDPadArmVisual(IconData icon, bool isPressed, {required bool isHorizontal}) {
    return Container(
      width: isHorizontal ? 48 : 44,
      height: isHorizontal ? 44 : 48,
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
          size: 30,
          color: isPressed ? Colors.black : AppTheme.textPrimary,
        ),
      ),
    );
  }

  Widget _buildGbaActionCluster() {
    return SizedBox(
      width: 126,
      height: 106,
      child: Stack(
        children: [
          // B (Green)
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
          // A (Red)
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
          // Y (Yellow, Left)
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
          // X (Blue, Top)
          Positioned(
            top: 0,
            child: _buildClassicActionButton(
              label: 'X',
              keyBit: EmulatorKeys.x,
              color: ClassicButtonColors.blueX,
              size: 42,
            ),
          ),
          // B (Green, Bottom)
          Positioned(
            bottom: 0,
            child: _buildClassicActionButton(
              label: 'B',
              keyBit: EmulatorKeys.b,
              color: ClassicButtonColors.greenB,
              size: 42,
            ),
          ),
          // A (Red, Right)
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

  Widget _buildClassicActionButton({
    required String label,
    required int keyBit,
    required Color color,
    required double size,
    Color textColor = Colors.white,
  }) {
    final isPressed = (_currentMask & keyBit) != 0;

    return Listener(
      onPointerDown: (_) => _pressKey(keyBit),
      onPointerUp: (_) => _releaseKey(keyBit),
      onPointerCancel: (_) => _releaseKey(keyBit),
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

  Widget _buildPillButton(String label, int keyBit) {
    final isPressed = (_currentMask & keyBit) != 0;

    return Listener(
      onPointerDown: (_) => _pressKey(keyBit),
      onPointerUp: (_) => _releaseKey(keyBit),
      onPointerCancel: (_) => _releaseKey(keyBit),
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
