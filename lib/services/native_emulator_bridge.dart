import 'dart:io';
import 'package:flutter/services.dart';
import '../data/models/platform_type.dart';

class FrameData {
  final Uint8List pixels;
  final int width;
  final int height;

  const FrameData({
    required this.pixels,
    required this.width,
    required this.height,
  });
}

class NativeEmulatorBridge {
  static const MethodChannel _channel = MethodChannel('com.example.pokevault/emulator');
  static bool get isNativeSupported => Platform.isAndroid;

  static Future<bool> initCore(
    PlatformType platform, {
    String? biosDir,
    String? saveDir,
    bool directBoot = true,
  }) async {
    if (!isNativeSupported) return true;
    try {
      final result = await _channel.invokeMethod<bool>('initCore', {
        'platform': platform == PlatformType.gba ? 0 : 1,
        'biosDir': biosDir,
        'saveDir': saveDir ?? biosDir,
        'directBoot': directBoot,
      });
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<Map<String, int>?> createSurfaces(PlatformType platform) async {
    if (!isNativeSupported) return null;
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('createSurfaces', {
        'platform': platform == PlatformType.gba ? 0 : 1,
      });
      if (res != null) {
        return {
          if (res['topTextureId'] != null) 'topTextureId': (res['topTextureId'] as num).toInt(),
          if (res['bottomTextureId'] != null) 'bottomTextureId': (res['bottomTextureId'] as num).toInt(),
        };
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> releaseSurfaces() async {
    if (!isNativeSupported) return;
    try {
      await _channel.invokeMethod('releaseSurfaces');
    } catch (_) {}
  }

  static Future<bool> startEmulation() async {
    if (!isNativeSupported) return true;
    try {
      final res = await _channel.invokeMethod<bool>('startEmulation');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> pauseEmulation() async {
    if (!isNativeSupported) return;
    try {
      await _channel.invokeMethod('pauseEmulation');
    } catch (_) {}
  }

  static Future<void> resumeEmulation() async {
    if (!isNativeSupported) return;
    try {
      await _channel.invokeMethod('resumeEmulation');
    } catch (_) {}
  }

  static Future<void> stopEmulation() async {
    if (!isNativeSupported) return;
    try {
      await _channel.invokeMethod('stopEmulation');
    } catch (_) {}
  }

  static Future<void> setMute(bool isMuted) async {
    if (!isNativeSupported) return;
    try {
      await _channel.invokeMethod('setMute', {'isMuted': isMuted});
    } catch (_) {}
  }

  static Future<void> setVolume(double volume) async {
    if (!isNativeSupported) return;
    try {
      await _channel.invokeMethod('setVolume', {'volume': volume});
    } catch (_) {}
  }

  static Future<bool> saveState(String statePath) async {
    if (!isNativeSupported) return true;
    try {
      final result = await _channel.invokeMethod<bool>('saveState', {
        'statePath': statePath,
      });
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> loadState(String statePath) async {
    if (!isNativeSupported) return true;
    try {
      final result = await _channel.invokeMethod<bool>('loadState', {
        'statePath': statePath,
      });
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> loadRom(
    String romPath, {
    String? savPath,
    String? romDisplayName,
  }) async {
    if (!isNativeSupported) return true;
    try {
      final result = await _channel.invokeMethod<bool>('loadRom', {
        'romPath': romPath,
        'savPath': savPath ?? '',
        'romDisplayName': romDisplayName ?? '',
      });
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<FrameData?> runFrame() async {
    if (!isNativeSupported) return null;
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('runFrame');
      if (res != null) {
        final pixels = res['pixels'] as Uint8List?;
        final width = res['width'] as int? ?? 0;
        final height = res['height'] as int? ?? 0;
        if (pixels != null && width > 0 && height > 0) {
          return FrameData(pixels: pixels, width: width, height: height);
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> setKeys(int keymask) async {
    if (!isNativeSupported) return;
    try {
      await _channel.invokeMethod('setKeys', {'keymask': keymask});
    } catch (_) {}
  }

  static Future<void> setTouch(int x, int y, bool isTouching) async {
    if (!isNativeSupported) return;
    try {
      await _channel.invokeMethod('setTouch', {
        'x': x,
        'y': y,
        'isTouching': isTouching,
      });
    } catch (_) {}
  }

  static Future<void> setFastForward(double multiplier) async {
    if (!isNativeSupported) return;
    try {
      await _channel.invokeMethod('setFastForward', {'multiplier': multiplier});
    } catch (_) {}
  }

  static Future<bool> saveBattery(String savPath) async {
    if (!isNativeSupported) return true;
    try {
      final result = await _channel.invokeMethod<bool>('saveBattery', {
        'savPath': savPath,
      });
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> loadBattery(String savPath) async {
    if (!isNativeSupported) return true;
    try {
      final result = await _channel.invokeMethod<bool>('loadBattery', {
        'savPath': savPath,
      });
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> flushActiveSave() async {
    if (!isNativeSupported) return true;
    try {
      final result = await _channel.invokeMethod<bool>('flushActiveSave');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<String> getLastSaveError() async {
    if (!isNativeSupported) return '';
    try {
      return await _channel.invokeMethod<String>('getLastSaveError') ?? '';
    } catch (_) {
      return '';
    }
  }

  static Future<int> getAndroidGameMode() async {
    if (!isNativeSupported) return 0;
    try {
      return await _channel.invokeMethod<int>('getGameMode') ?? 0;
    } catch (_) {
      return 0;
    }
  }

  static Future<void> setAndroidGameState({
    required bool isLoading,
    required bool isPlaying,
  }) async {
    if (!isNativeSupported) return;
    try {
      await _channel.invokeMethod('setGameState', {
        'isLoading': isLoading,
        'isPlaying': isPlaying,
      });
    } catch (_) {}
  }

  static Future<void> deinit() async {
    if (!isNativeSupported) return;
    try {
      await _channel.invokeMethod('deinit');
    } catch (_) {}
  }
}
