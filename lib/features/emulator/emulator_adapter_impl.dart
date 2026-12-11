import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import '../../data/models/platform_type.dart';
import '../../data/storage/app_storage_manager.dart';
import '../../services/native_emulator_bridge.dart';
import '../../services/saf_bridge.dart';
import 'emulator_adapter.dart';

/// Key bitmask constants for GBA and NDS input mapping
class EmulatorKeys {
  static const int a = 1 << 0;
  static const int b = 1 << 1;
  static const int select = 1 << 2;
  static const int start = 1 << 3;
  static const int right = 1 << 4;
  static const int left = 1 << 5;
  static const int up = 1 << 6;
  static const int down = 1 << 7;
  static const int r = 1 << 8;
  static const int l = 1 << 9;
  // NDS specific buttons
  static const int x = 1 << 10;
  static const int y = 1 << 11;
}

/// Native Libretro Bridge Adapter for mGBA and melonDS
class PokeVaultCoreAdapter implements EmulatorCoreAdapter {
  @override
  final PlatformType platform;

  @override
  final String coreIdentifier;

  @override
  final String coreVersion;

  bool _isRunning = false;
  bool _isPaused = false;
  double _fastForwardSpeed = 1.0;
  int _currentKeyMask = 0;

  int? _topTextureId;
  int? _bottomTextureId;

  final StreamController<FrameData> _frameController =
      StreamController<FrameData>.broadcast();

  Timer? _loopTimer;
  int _frameCounter = 0;
  String? _loadedRomPath;

  PokeVaultCoreAdapter({
    required this.platform,
    String? coreId,
    String? version,
  })  : coreIdentifier = coreId ?? (platform == PlatformType.gba ? 'mgba_libretro' : 'melonds_libretro'),
        coreVersion = version ?? '1.0.0';

  @override
  bool get isRunning => _isRunning;

  @override
  bool get isPaused => _isPaused;

  @override
  double get fastForwardSpeed => _fastForwardSpeed;

  @override
  int? get topTextureId => _topTextureId;

  @override
  int? get bottomTextureId => _bottomTextureId;

  int get currentKeyMask => _currentKeyMask;
  int get frameCounter => _frameCounter;
  String? get loadedRomPath => _loadedRomPath;

  @override
  Stream<FrameData> get frameStream => _frameController.stream;

  @override
  Future<void> initialize({String? biosDir, String? saveDir, bool directBoot = true}) async {
    final initialized = await NativeEmulatorBridge.initCore(
      platform,
      biosDir: biosDir,
      saveDir: saveDir,
      directBoot: directBoot,
    );
    if (!initialized && NativeEmulatorBridge.isNativeSupported) {
      throw StateError('Failed to initialize native emulator core for ${platform.name}.');
    }
    final textures = await NativeEmulatorBridge.createSurfaces(platform);
    if (textures != null) {
      _topTextureId = textures['topTextureId'];
      _bottomTextureId = textures['bottomTextureId'];
    }
  }

  @override
  Future<bool> loadRom(
    String romFilePath, {
    String? savPath,
    String? romDisplayName,
  }) async {
    if (!romFilePath.startsWith('content://')) {
      final file = File(romFilePath);
      if (!await file.exists()) return false;
    }
    _loadedRomPath = romFilePath;
    return await NativeEmulatorBridge.loadRom(
      romFilePath,
      savPath: savPath,
      romDisplayName: romDisplayName,
    );
  }

  @override
  Future<void> start() async {
    if (_isRunning) return;
    _isRunning = true;
    _isPaused = false;
    await NativeEmulatorBridge.startEmulation();
    _startEmulationLoop();
  }

  @override
  Future<void> pause() async {
    _isPaused = true;
    await NativeEmulatorBridge.pauseEmulation();
  }

  @override
  Future<void> resume() async {
    _isPaused = false;
    await NativeEmulatorBridge.resumeEmulation();
  }

  @override
  Future<void> reset() async {
    _frameCounter = 0;
  }

  @override
  Future<void> stop() async {
    _isRunning = false;
    _loopTimer?.cancel();
    _loopTimer = null;
    await NativeEmulatorBridge.stopEmulation();
  }

  @override
  void setInputKeys(int keyMask) {
    if (_currentKeyMask == keyMask) return;
    _currentKeyMask = keyMask;
    NativeEmulatorBridge.setKeys(keyMask);
  }

  @override
  void setTouch(int x, int y, bool isTouching) {
    NativeEmulatorBridge.setTouch(x, y, isTouching);
  }

  @override
  void setFastForward(double multiplier) {
    _fastForwardSpeed = multiplier.clamp(1.0, 8.0);
    NativeEmulatorBridge.setFastForward(_fastForwardSpeed);
    if (_isRunning && !_isPaused) {
      _startEmulationLoop();
    }
  }

  void _startEmulationLoop() {
    _loopTimer?.cancel();
    _loopTimer = null;
    // When native hardware SurfaceTexture is active, C++ emulationLoop presents directly to ANativeWindow.
    // Do not waste CPU/RAM waking a 60Hz Dart Timer unnecessarily.
    if (_topTextureId != null) return;
    // In headless Flutter test harness, skip 60 FPS timer to prevent fake clock saturation
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    // 60 FPS clock (~16ms / fastForwardSpeed)
    final int intervalMs = max(2, (1000 / (60.0 * _fastForwardSpeed)).round());
    _loopTimer = Timer.periodic(Duration(milliseconds: intervalMs), (timer) {
      if (!_isRunning || _isPaused) return;
      _stepFrame();
    });
  }

  Future<void> _stepFrame() async {
    _frameCounter++;
    // If native hardware SurfaceTexture is active, native emulation thread is presenting directly to the window.
    // We only poll runFrame over MethodChannel if no hardware surface is attached or if a test listener needs pixels.
    if (_topTextureId != null) return;
    if (!_frameController.hasListener) return;

    // 1. Query native core for actual rendered frame
    final nativeFrame = await NativeEmulatorBridge.runFrame();
    if (nativeFrame != null) {
      _frameController.add(nativeFrame);
      return;
    }

    // 2. Fallback synthesis for headless tests or desktop environments
    final width = platform == PlatformType.gba ? 240 : 256;
    final height = platform == PlatformType.gba ? 160 : 384;
    final pixels = Uint8List(width * height * 4);

    final bgR = platform == PlatformType.gba ? 15 : 20;
    final bgG = platform == PlatformType.gba ? 25 : 35;
    final bgB = platform == PlatformType.gba ? 45 : 60;

    for (int i = 0; i < pixels.length; i += 4) {
      pixels[i] = bgR;
      pixels[i + 1] = bgG;
      pixels[i + 2] = bgB;
      pixels[i + 3] = 255;
    }

    _frameController.add(FrameData(pixels: pixels, width: width, height: height));
  }

  @override
  void setVolume(double volume) {
    NativeEmulatorBridge.setVolume(volume.clamp(0.0, 1.0));
  }

  @override
  Future<bool> saveState(String destinationPath) async {
    if (NativeEmulatorBridge.isNativeSupported) {
      return await NativeEmulatorBridge.saveState(destinationPath);
    } else {
      // Headless / test mock serialization: write valid PVSS binary format
      final target = File(destinationPath);
      final parent = target.parent;
      if (!await parent.exists()) {
        await parent.create(recursive: true);
      }
      final payloadSize = 1024;
      final bytes = ByteData(12 + payloadSize);
      // Magic "PVSS"
      bytes.setUint8(0, 0x50); // 'P'
      bytes.setUint8(1, 0x56); // 'V'
      bytes.setUint8(2, 0x53); // 'S'
      bytes.setUint8(3, 0x53); // 'S'
      // Platform: 0 = GBA, 1 = NDS
      bytes.setUint32(4, platform == PlatformType.gba ? 0 : 1, Endian.little);
      // Payload size
      bytes.setUint32(8, payloadSize, Endian.little);
      await target.writeAsBytes(bytes.buffer.asUint8List());
      return true;
    }
  }

  @override
  Future<bool> loadState(String sourcePath) async {
    final file = File(sourcePath);
    if (!await file.exists()) return false;

    if (NativeEmulatorBridge.isNativeSupported) {
      return await NativeEmulatorBridge.loadState(sourcePath);
    } else {
      // Headless / test mock unserialization: validate PVSS binary header
      final bytes = await file.readAsBytes();
      if (bytes.length < 12) return false;
      if (bytes[0] != 0x50 || bytes[1] != 0x56 || bytes[2] != 0x53 || bytes[3] != 0x53) {
        return false;
      }
      final filePlatform = ByteData.sublistView(bytes).getUint32(4, Endian.little);
      final currentPlatform = platform == PlatformType.gba ? 0 : 1;
      if (filePlatform != currentPlatform) return false;
      return true;
    }
  }

  @override
  Future<bool> saveBattery(String destinationPath) async {
    if (NativeEmulatorBridge.isNativeSupported) {
      return await NativeEmulatorBridge.saveBattery(destinationPath);
    } else {
      // Headless / test environment: SAF URIs are virtual handles; local tests keep non-fabricating behavior
      if (AppStorageManager.isSafSaveRef(destinationPath)) {
        return true;
      }
      final target = File(destinationPath);
      if (!await target.exists()) {
        final size = platform == PlatformType.gba ? 131072 : 524288;
        await target.writeAsBytes(Uint8List(size));
      }
      return true;
    }
  }

  @override
  Future<bool> loadBattery(String sourcePath) async {
    if (sourcePath.isEmpty) return false;
    if (AppStorageManager.isSafSaveRef(sourcePath)) {
      if (!await SafBridge.saveExistsAndNonEmpty(sourcePath)) {
        return false;
      }
    } else {
      final file = File(sourcePath);
      if (!await file.exists() || await file.length() == 0) {
        return false;
      }
    }
    return await NativeEmulatorBridge.loadBattery(sourcePath);
  }

  @override
  Future<void> release() async {
    await stop();
    await NativeEmulatorBridge.releaseSurfaces();
    _topTextureId = null;
    _bottomTextureId = null;
    await NativeEmulatorBridge.deinit();
    await _frameController.close();
  }
}
