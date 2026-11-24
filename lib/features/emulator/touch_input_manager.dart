import 'dart:async';
import 'dart:math';
import 'dart:ui';
import '../../services/native_emulator_bridge.dart';

/// Pure coordinate transformer and Libretro mapping utilities for Nintendo DS.
class TouchCoordinateTransformer {
  /// Converts a Flutter local pointer position on a rendered touchscreen of dimensions
  /// [screenWidth] x [screenHeight] to Nintendo DS touchscreen coordinates (256 x 192).
  ///
  /// Clamps coordinates to valid DS digitizer bounds [0, 255] and [0, 191].
  static Point<int>? transform({
    required Offset localPosition,
    required double screenWidth,
    required double screenHeight,
  }) {
    if (screenWidth <= 0 || screenHeight <= 0) return null;
    final ndsX = ((localPosition.dx / screenWidth) * 256.0).floor().clamp(0, 255);
    final ndsY = ((localPosition.dy / screenHeight) * 192.0).floor().clamp(0, 191);
    return Point<int>(ndsX, ndsY);
  }

  /// Converts DS touchscreen coordinate [dsX] (0..255) to Libretro normalized
  /// coordinate (-32768..32767) matching melonDS's internal `((x + 32768) * 256) >> 16`.
  static int toLibretroPointerX(int dsX) {
    final clampedX = dsX.clamp(0, 255);
    return (((clampedX + 0.5) / 256.0 * 65536.0) - 32768.0).round();
  }

  /// Converts DS touchscreen coordinate [dsY] (0..191) to Libretro normalized
  /// coordinate across melonDS's stacked 256x384 canvas.
  /// Top screen is lines 0..191 (Libretro Y: -32768..0).
  /// Bottom touchscreen is lines 192..383 (Libretro Y: 0..32767).
  static int toLibretroPointerY(int dsY) {
    final clampedY = dsY.clamp(0, 191);
    return (((192.0 + clampedY + 0.5) / 384.0 * 65536.0) - 32768.0).round();
  }

  /// Simulates melonDS's internal assembly decoding of Libretro pointer X.
  static int melonDsDecodeX(int libretroX) {
    final w8 = ((libretroX + 0x8000) & 0xffff) * 256;
    return (w8 >> 16) & 0xffffffff;
  }

  /// Simulates melonDS's internal assembly decoding of Libretro pointer Y.
  /// Returns null if melonDS discards the coordinate as outside the bottom screen.
  static int? melonDsDecodeY(int libretroY) {
    final w11 = (libretroY + 0x8000) & 0xffff;
    final w20 = (w11 * 384) >> 16;
    if (w20 < 192 || w20 >= 384) return null; // Outside bottom screen
    return w20 - 192;
  }
}

/// Manages delivery of touch events to the native emulator thread.
/// Coalesces high-frequency intermediate pointer drag events while guaranteeing
/// that press (PointerDown) and release (PointerUp/Cancel) transitions are never
/// dropped or delayed behind queued events.
class TouchInputManager {
  bool _isChannelBusy = false;
  int? _pendingX;
  int? _pendingY;
  bool? _pendingDown;
  bool _lastSentDown = false;

  /// Sends a touch event to the native bridge.
  void sendTouch(int x, int y, bool isDown) {
    if (!isDown) {
      // Touch release: must always be recorded and dispatched
      _pendingX = x;
      _pendingY = y;
      _pendingDown = false;
      if (!_isChannelBusy) {
        _dispatch();
      }
      return;
    }

    if (!_lastSentDown) {
      // Initial touch down: must always be dispatched immediately
      _pendingX = x;
      _pendingY = y;
      _pendingDown = true;
      if (!_isChannelBusy) {
        _dispatch();
      }
      return;
    }

    // Intermediate move during active touch:
    // Update pending target coordinates without queuing multiple IPC calls
    _pendingX = x;
    _pendingY = y;
    _pendingDown = true;

    if (!_isChannelBusy) {
      _dispatch();
    }
  }

  Future<void> _dispatch() async {
    if (_pendingX == null || _pendingDown == null) return;

    final targetX = _pendingX!;
    final targetY = _pendingY!;
    final targetDown = _pendingDown!;
    _pendingX = null;
    _pendingY = null;
    _pendingDown = null;

    _isChannelBusy = true;
    _lastSentDown = targetDown;

    try {
      await NativeEmulatorBridge.setTouch(targetX, targetY, targetDown);
    } catch (_) {
      // Ignore IPC channel errors
    } finally {
      _isChannelBusy = false;
      // If a newer move or state change arrived while channel was busy, dispatch it immediately
      if (_pendingX != null && _pendingDown != null) {
        _dispatch();
      }
    }
  }

  /// Cancels any active touch state and sends a release to the native bridge.
  void reset() {
    _pendingX = null;
    _pendingY = null;
    _pendingDown = null;
    _isChannelBusy = false;
    _lastSentDown = false;
    NativeEmulatorBridge.setTouch(0, 0, false);
  }
}
