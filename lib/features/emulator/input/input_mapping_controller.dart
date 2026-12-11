import 'dart:math' as math;
import 'dart:ui';
import '../../../data/models/control_layout_config.dart';
import '../emulator_adapter_impl.dart';

/// Central, allocation-free multi-pointer input mapping layer.
///
/// Separates raw touch/pointer events (by pointer ID) from logical emulator keymasks
/// and Nintendo DS camera touch coordinates. Guarantees:
/// - Independent pointer ID tracking across simultaneous controls
/// - Zero stuck inputs on release, cancel, or widget disposal
/// - Diagonal normalization, configurable deadzones, and sensitivity scaling
/// - Deduplicated keymask delivery (callbacks fire only when mask state changes)
class InputMappingController {
  final void Function(int keyMask) onKeyMaskChanged;
  final void Function(int dsX, int dsY, bool isTouching)? onTouchCamera;

  final Map<int, int> _activePointerMasks = <int, int>{};
  int _lastEmittedMask = 0;

  // Normalized visual stick positions [-1.0 .. 1.0] for rendering feedback
  Offset _leftStickOffset = Offset.zero;
  Offset _rightStickOffset = Offset.zero;
  int? _leftStickPointerId;
  int? _rightStickPointerId;

  bool _isTouchCameraActive = false;

  InputMappingController({
    required this.onKeyMaskChanged,
    this.onTouchCamera,
  });

  int get currentKeyMask => _lastEmittedMask;
  Offset get leftStickOffset => _leftStickOffset;
  Offset get rightStickOffset => _rightStickOffset;

  /// Registers a digital button press for [pointerId].
  void pressButton(int pointerId, int keyBit) {
    final prev = _activePointerMasks[pointerId] ?? 0;
    if ((prev & keyBit) == 0) {
      _activePointerMasks[pointerId] = prev | keyBit;
      _recomputeAndEmit();
    }
  }

  /// Processes a continuous 8-way D-Pad touch/move event.
  void updateDpadPointer({
    required int pointerId,
    required Offset localPosition,
    required double padSize,
    double deadZoneFraction = 0.22,
  }) {
    final half = padSize / 2.0;
    final dx = localPosition.dx - half;
    final dy = localPosition.dy - half;
    final dist = math.sqrt(dx * dx + dy * dy);

    if (dist < half * deadZoneFraction || dist > half * 1.65) {
      _setPointerMask(pointerId, 0);
      return;
    }

    final mask = _angleTo8WayMask(math.atan2(dy, dx));
    _setPointerMask(pointerId, mask);
  }

  /// Processes the Left Movement Joystick (analog vector -> normalized 8-way digital).
  void updateLeftJoystick({
    required int pointerId,
    required Offset localPosition,
    required double radius,
    double deadZone = 0.18,
    double sensitivity = 1.0,
  }) {
    if (_leftStickPointerId != null && _leftStickPointerId != pointerId) {
      return; // Already owned by another active finger
    }
    _leftStickPointerId = pointerId;

    final vector = _computeNormalizedStickVector(
      localPosition: localPosition,
      radius: radius,
      deadZone: deadZone,
      sensitivity: sensitivity,
    );
    _leftStickOffset = vector.visualOffset;

    if (vector.magnitude <= 0.0) {
      _setPointerMask(pointerId, 0);
      return;
    }

    final mask = _normalizedVectorTo8WayMask(vector.nx, vector.ny);
    _setPointerMask(pointerId, mask);
  }

  /// Processes the Right / POV Camera Joystick with configurable [povMode].
  void updatePovJoystick({
    required int pointerId,
    required Offset localPosition,
    required double radius,
    required PovMappingMode povMode,
    double deadZone = 0.20,
    double sensitivity = 1.0,
  }) {
    if (_rightStickPointerId != null && _rightStickPointerId != pointerId) {
      return;
    }
    _rightStickPointerId = pointerId;

    final vector = _computeNormalizedStickVector(
      localPosition: localPosition,
      radius: radius,
      deadZone: deadZone,
      sensitivity: sensitivity,
    );
    _rightStickOffset = vector.visualOffset;

    if (vector.magnitude <= 0.0) {
      _setPointerMask(pointerId, 0);
      if (povMode == PovMappingMode.touchscreenDrag && _isTouchCameraActive) {
        _isTouchCameraActive = false;
        onTouchCamera?.call(128, 96, false);
      }
      return;
    }

    switch (povMode) {
      case PovMappingMode.touchscreenDrag:
        // Map analog [-1, 1] vector around DS center (128, 96) with 84px horizontal / 64px vertical reach
        _setPointerMask(pointerId, 0);
        final dsX = (128.0 + vector.nx * 84.0).round().clamp(0, 255);
        final dsY = (96.0 + vector.ny * 64.0).round().clamp(0, 191);
        _isTouchCameraActive = true;
        onTouchCamera?.call(dsX, dsY, true);
        break;

      case PovMappingMode.faceButtons:
        final mask = _normalizedVectorToMappedMask(
          vector.nx,
          vector.ny,
          upBit: EmulatorKeys.x,
          downBit: EmulatorKeys.b,
          leftBit: EmulatorKeys.y,
          rightBit: EmulatorKeys.a,
        );
        _setPointerMask(pointerId, mask);
        break;

      case PovMappingMode.shoulderAndFace:
        // Horizontal controls L/R camera rotation; vertical triggers X/Y view adjustment
        final mask = _normalizedVectorToMappedMask(
          vector.nx,
          vector.ny,
          upBit: EmulatorKeys.x,
          downBit: EmulatorKeys.y,
          leftBit: EmulatorKeys.l,
          rightBit: EmulatorKeys.r,
        );
        _setPointerMask(pointerId, mask);
        break;
    }
  }

  /// Releases any input owned by [pointerId] (button, d-pad, or joystick).
  void releasePointer(int pointerId) {
    if (_leftStickPointerId == pointerId) {
      _leftStickPointerId = null;
      _leftStickOffset = Offset.zero;
    }
    if (_rightStickPointerId == pointerId) {
      _rightStickPointerId = null;
      _rightStickOffset = Offset.zero;
      if (_isTouchCameraActive) {
        _isTouchCameraActive = false;
        onTouchCamera?.call(128, 96, false);
      }
    }
    if (_activePointerMasks.remove(pointerId) != null) {
      _recomputeAndEmit();
    }
  }

  /// Unconditionally clears all active pointers and emits a 0 keymask.
  void releaseAll() {
    final hadPointers = _activePointerMasks.isNotEmpty || _lastEmittedMask != 0;
    _activePointerMasks.clear();
    _leftStickPointerId = null;
    _rightStickPointerId = null;
    _leftStickOffset = Offset.zero;
    _rightStickOffset = Offset.zero;
    if (_isTouchCameraActive) {
      _isTouchCameraActive = false;
      onTouchCamera?.call(128, 96, false);
    }
    if (hadPointers) {
      _lastEmittedMask = 0;
      onKeyMaskChanged(0);
    }
  }

  void _setPointerMask(int pointerId, int mask) {
    if (mask == 0) {
      if (_activePointerMasks.remove(pointerId) != null) {
        _recomputeAndEmit();
      }
    } else if (_activePointerMasks[pointerId] != mask) {
      _activePointerMasks[pointerId] = mask;
      _recomputeAndEmit();
    }
  }

  void _recomputeAndEmit() {
    int combined = 0;
    for (final m in _activePointerMasks.values) {
      combined |= m;
    }
    // Resolve opposing D-pad contradictions gracefully (if multiple fingers fight)
    if ((combined & EmulatorKeys.left) != 0 && (combined & EmulatorKeys.right) != 0) {
      combined &= ~(EmulatorKeys.left | EmulatorKeys.right);
    }
    if ((combined & EmulatorKeys.up) != 0 && (combined & EmulatorKeys.down) != 0) {
      combined &= ~(EmulatorKeys.up | EmulatorKeys.down);
    }

    if (combined != _lastEmittedMask) {
      _lastEmittedMask = combined;
      onKeyMaskChanged(combined);
    }
  }

  _StickVector _computeNormalizedStickVector({
    required Offset localPosition,
    required double radius,
    required double deadZone,
    required double sensitivity,
  }) {
    if (radius <= 0) {
      return const _StickVector(0.0, 0.0, 0.0, Offset.zero);
    }
    final dx = (localPosition.dx - radius) / radius;
    final dy = (localPosition.dy - radius) / radius;
    final rawDist = math.sqrt(dx * dx + dy * dy);
    final clampedDeadZone = deadZone.clamp(0.05, 0.45);
    final clampedSens = sensitivity.clamp(0.5, 2.0);

    // Visual thumb puck capped smoothly to circular rim
    final visualScale = rawDist > 1.0 ? 1.0 / rawDist : 1.0;
    final visualOffset = Offset(dx * visualScale, dy * visualScale);

    if (rawDist <= clampedDeadZone) {
      return _StickVector(0.0, 0.0, 0.0, visualOffset);
    }

    // Re-normalize beyond deadzone with sensitivity scaling and unit diagonal clamping
    final adjustedMag = (((rawDist - clampedDeadZone) / (1.0 - clampedDeadZone)) * clampedSens).clamp(0.0, 1.0);
    final unitX = dx / rawDist;
    final unitY = dy / rawDist;
    return _StickVector(unitX * adjustedMag, unitY * adjustedMag, adjustedMag, visualOffset);
  }

  int _angleTo8WayMask(double angle) {
    const pi = math.pi;
    const octant = pi / 4;
    const halfOctant = pi / 8;

    if (angle >= -halfOctant && angle < halfOctant) {
      return EmulatorKeys.right;
    } else if (angle >= halfOctant && angle < halfOctant + octant) {
      return EmulatorKeys.down | EmulatorKeys.right;
    } else if (angle >= halfOctant + octant && angle < halfOctant + 2 * octant) {
      return EmulatorKeys.down;
    } else if (angle >= halfOctant + 2 * octant && angle < halfOctant + 3 * octant) {
      return EmulatorKeys.down | EmulatorKeys.left;
    } else if (angle >= halfOctant + 3 * octant || angle < -(halfOctant + 3 * octant)) {
      return EmulatorKeys.left;
    } else if (angle >= -(halfOctant + 3 * octant) && angle < -(halfOctant + 2 * octant)) {
      return EmulatorKeys.up | EmulatorKeys.left;
    } else if (angle >= -(halfOctant + 2 * octant) && angle < -(halfOctant + octant)) {
      return EmulatorKeys.up;
    } else {
      return EmulatorKeys.up | EmulatorKeys.right;
    }
  }

  int _normalizedVectorTo8WayMask(double nx, double ny) {
    return _normalizedVectorToMappedMask(
      nx,
      ny,
      upBit: EmulatorKeys.up,
      downBit: EmulatorKeys.down,
      leftBit: EmulatorKeys.left,
      rightBit: EmulatorKeys.right,
    );
  }

  int _normalizedVectorToMappedMask(
    double nx,
    double ny, {
    required int upBit,
    required int downBit,
    required int leftBit,
    required int rightBit,
  }) {
    final mag = math.sqrt(nx * nx + ny * ny);
    if (mag <= 0.001) return 0;

    // Sin(22.5 deg) = 0.3827 gives exact symmetric 45-degree octants for diagonal normalization
    final ux = nx / mag;
    final uy = ny / mag;
    const threshold = 0.3827;

    int mask = 0;
    if (ux > threshold) mask |= rightBit;
    if (ux < -threshold) mask |= leftBit;
    if (uy > threshold) mask |= downBit;
    if (uy < -threshold) mask |= upBit;
    return mask;
  }
}

class _StickVector {
  final double nx;
  final double ny;
  final double magnitude;
  final Offset visualOffset;

  const _StickVector(this.nx, this.ny, this.magnitude, this.visualOffset);
}
