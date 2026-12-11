import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../data/models/control_layout_config.dart';
import 'native_emulator_bridge.dart';

class SettingsService extends ChangeNotifier {
  static final SettingsService _instance = SettingsService._internal();
  factory SettingsService() => _instance;
  SettingsService._internal();

  static const String _keyAudioVolume = 'setting_audio_volume';
  static const String _keyFastForwardSpeed = 'setting_fast_forward_speed';
  static const String _keyHapticsEnabled = 'setting_haptics_enabled';
  static const String _keyDefaultOrientation = 'setting_default_orientation';
  static const String _keyGameplayBrightness = 'setting_gameplay_brightness';
  static const String _keyControlLayout = 'setting_control_layout';
  static const String _keyDefaultControlLayoutMode = 'setting_default_control_layout_mode';
  static const String _keyHasCustomDefaultControlLayoutMode = 'setting_has_custom_default_control_layout_mode';
  static const String _keyRomFolderUri = 'setting_rom_folder_uri';
  static const String _keyIncludeSubfolders = 'setting_rom_include_subfolders';

  double _audioVolume = 1.0;
  double _defaultFastForwardSpeed = 1.0;
  bool _hapticsEnabled = true;
  String _defaultOrientation = 'auto'; // 'auto', 'portrait', 'landscape'
  double _gameplayBrightness = 1.0;
  ControlLayoutConfig _controlLayout = ControlLayoutConfig.defaults();
  ControlLayoutMode _defaultControlLayoutMode = ControlLayoutMode.classic;
  bool _hasCustomDefaultControlLayoutMode = false;
  String? _romFolderUri;
  bool _includeSubfolders = true;
  bool _isInitialized = false;

  bool get isInitialized => _isInitialized;
  double get audioVolume => _audioVolume;
  double get defaultFastForwardSpeed => _defaultFastForwardSpeed;
  bool get hapticsEnabled => _hapticsEnabled;
  String get defaultOrientation => _defaultOrientation;
  double get gameplayBrightness => _gameplayBrightness;
  ControlLayoutConfig get controlLayout => _controlLayout;
  ControlLayoutMode get defaultControlLayoutMode => _defaultControlLayoutMode;
  bool get hasCustomDefaultControlLayoutMode => _hasCustomDefaultControlLayoutMode;
  String? get romFolderUri => _romFolderUri;
  bool get includeSubfolders => _includeSubfolders;
  bool get hasRomFolder => _romFolderUri != null && _romFolderUri!.isNotEmpty;

  Future<void> initialize() async {
    if (_isInitialized) return;
    try {
      final prefs = await SharedPreferences.getInstance()
          .timeout(const Duration(milliseconds: 300));
      _audioVolume = prefs.getDouble(_keyAudioVolume)?.clamp(0.0, 1.0) ?? 1.0;
      _defaultFastForwardSpeed = prefs.getDouble(_keyFastForwardSpeed) ?? 1.0;
      _hapticsEnabled = prefs.getBool(_keyHapticsEnabled) ?? true;
      _defaultOrientation = prefs.getString(_keyDefaultOrientation) ?? 'auto';
      _gameplayBrightness = prefs.getDouble(_keyGameplayBrightness)?.clamp(0.2, 1.0) ?? 1.0;

      final modeStr = prefs.getString(_keyDefaultControlLayoutMode);
      _defaultControlLayoutMode = ControlLayoutMode.fromString(modeStr);
      _hasCustomDefaultControlLayoutMode = prefs.getBool(_keyHasCustomDefaultControlLayoutMode) ?? false;
      _romFolderUri = prefs.getString(_keyRomFolderUri);
      _includeSubfolders = prefs.getBool(_keyIncludeSubfolders) ?? true;

      final layoutJson = prefs.getString(_keyControlLayout);
      if (layoutJson != null && layoutJson.isNotEmpty) {
        try {
          final decoded = jsonDecode(layoutJson) as Map<String, dynamic>;
          _controlLayout = ControlLayoutConfig.fromJson(decoded);
        } catch (_) {
          _controlLayout = ControlLayoutConfig.defaults();
        }
      } else {
        _controlLayout = ControlLayoutConfig.defaults();
      }

      _isInitialized = true;
      applyOrientation();
      NativeEmulatorBridge.setVolume(_audioVolume);
      notifyListeners();
    } catch (_) {
      _isInitialized = true;
    }
  }

  Future<void> setAudioVolume(double volume) async {
    final clamped = volume.clamp(0.0, 1.0);
    _audioVolume = clamped;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_keyAudioVolume, clamped);
    NativeEmulatorBridge.setVolume(clamped);
    notifyListeners();
  }

  Future<void> setDefaultFastForwardSpeed(double speed) async {
    final validated =
        [1.0, 1.5, 2.0, 3.0, 4.0, 8.0].contains(speed) ? speed : 1.0;
    _defaultFastForwardSpeed = validated;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_keyFastForwardSpeed, validated);
    notifyListeners();
  }

  Future<void> setHapticsEnabled(bool enabled) async {
    _hapticsEnabled = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyHapticsEnabled, enabled);
    notifyListeners();
  }

  Future<void> setDefaultOrientation(String orientation) async {
    if (!['auto', 'portrait', 'landscape'].contains(orientation)) return;
    _defaultOrientation = orientation;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyDefaultOrientation, orientation);
    applyOrientation();
    notifyListeners();
  }

  Future<void> setDefaultControlLayoutMode(ControlLayoutMode mode) async {
    _defaultControlLayoutMode = mode;
    _hasCustomDefaultControlLayoutMode = true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyDefaultControlLayoutMode, mode.name);
    await prefs.setBool(_keyHasCustomDefaultControlLayoutMode, true);
    notifyListeners();
  }

  void applyOrientation() {
    switch (_defaultOrientation) {
      case 'portrait':
        SystemChrome.setPreferredOrientations([
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown,
        ]);
        break;
      case 'landscape':
        SystemChrome.setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
        break;
      case 'auto':
      default:
        SystemChrome.setPreferredOrientations([
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown,
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
        break;
    }
  }

  Future<void> setGameplayBrightness(double brightness) async {
    final clamped = brightness.clamp(0.2, 1.0);
    _gameplayBrightness = clamped;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_keyGameplayBrightness, clamped);
    notifyListeners();
  }

  Future<void> updateControlLayout(ControlLayoutConfig config) async {
    _controlLayout = config;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyControlLayout, jsonEncode(config.toJson()));
    notifyListeners();
  }

  Future<void> resetControlLayout() async {
    _controlLayout = ControlLayoutConfig.defaults();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyControlLayout);
    notifyListeners();
  }

  Future<void> setRomFolderUri(String? uri) async {
    _romFolderUri = (uri != null && uri.isNotEmpty) ? uri : null;
    final prefs = await SharedPreferences.getInstance();
    if (_romFolderUri == null) {
      await prefs.remove(_keyRomFolderUri);
    } else {
      await prefs.setString(_keyRomFolderUri, _romFolderUri!);
    }
    notifyListeners();
  }

  Future<void> setIncludeSubfolders(bool include) async {
    _includeSubfolders = include;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyIncludeSubfolders, include);
    notifyListeners();
  }
}
