import 'dart:async';
import '../../data/models/platform_type.dart';
import '../../services/native_emulator_bridge.dart';

/// Uniform abstraction for GBA and NDS emulator cores
abstract class EmulatorCoreAdapter {
  PlatformType get platform;
  String get coreIdentifier;
  String get coreVersion;

  bool get isRunning;
  bool get isPaused;
  double get fastForwardSpeed;

  int? get topTextureId;
  int? get bottomTextureId;

  Future<void> initialize({String? biosDir, String? saveDir, bool directBoot = true});
  Future<bool> loadRom(
    String romFilePath, {
    String? savPath,
    String? romDisplayName,
  });
  Future<void> start();
  Future<void> pause();
  Future<void> resume();
  Future<void> reset();
  Future<void> stop();

  /// Updates input key state bitmask
  void setInputKeys(int keyMask);

  /// Touch input for Nintendo DS bottom screen (x: 0..255, y: 0..191)
  void setTouch(int x, int y, bool isTouching);

  /// Set fast-forward speed multiplier (e.g. 1.0, 2.0, 4.0, 8.0)
  void setFastForward(double multiplier);

  /// Audio volume (0.0 to 1.0)
  void setVolume(double volume);

  /// Battery Save (.sav)
  Future<bool> saveBattery(String destinationPath);
  Future<bool> loadBattery(String sourcePath);

  /// Emulator State Serialization (.pvs)
  Future<bool> saveState(String destinationPath);
  Future<bool> loadState(String sourcePath);

  /// Teardown
  Future<void> release();

  /// Stream of rendered frame buffers for display
  Stream<FrameData> get frameStream;
}
