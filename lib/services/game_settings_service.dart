import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../data/models/control_layout_config.dart';
import '../data/models/game_settings.dart';
import 'settings_service.dart';

/// Centralized manager for per-game settings and per-game control layout persistence.
/// Ensures game-specific overrides take precedence over global defaults.
class GameSettingsService {
  static final GameSettingsService _instance = GameSettingsService._internal();
  factory GameSettingsService() => _instance;
  GameSettingsService._internal();

  static const String _keyPrefix = 'game_settings_';

  /// Loads the persisted settings for [gameId]. If not found, returns default configuration.
  Future<GameSettings> getSettings(String gameId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString('$_keyPrefix$gameId');
      if (jsonStr != null && jsonStr.isNotEmpty) {
        final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
        return GameSettings.fromJson(decoded);
      }
    } catch (e) {
      debugPrint('Failed to load settings for game $gameId: $e');
    }
    return GameSettings.defaults(gameId);
  }

  /// Persists the provided [settings] for its associated gameId.
  Future<void> saveSettings(GameSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('$_keyPrefix${settings.gameId}', jsonEncode(settings.toJson()));
  }

  /// Retrieves the control layout for [gameId], falling back to default layout if unconfigured.
  Future<ControlLayoutConfig> getControlLayout(String gameId) async {
    final settings = await getSettings(gameId);
    return settings.controlLayout ?? ControlLayoutConfig.defaults();
  }

  /// Persists a custom control layout specifically for [gameId].
  Future<void> saveControlLayout(String gameId, ControlLayoutConfig config) async {
    final settings = await getSettings(gameId);
    final updated = settings.copyWith(controlLayout: config);
    await saveSettings(updated);
  }

  /// Resets the control layout for [gameId] back to the default profile.
  Future<void> resetControlLayout(String gameId) async {
    final settings = await getSettings(gameId);
    final updated = settings.copyWith(controlLayout: ControlLayoutConfig.defaults());
    await saveSettings(updated);
  }

  /// Completely clears custom settings for [gameId], reverting to global defaults.
  Future<void> resetSettings(String gameId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('$_keyPrefix$gameId');
  }

  /// Resolves effective settings for [gameId] by merging per-game overrides with global defaults.
  /// Precedence rule: game-specific override takes priority; otherwise use global default.
  Future<ResolvedGameSettings> getResolvedSettings(
    String gameId, {
    SettingsService? globalSettings,
  }) async {
    final global = globalSettings ?? SettingsService();
    final gameSettings = await getSettings(gameId);

    final effectiveVolume = gameSettings.audioVolume ?? global.audioVolume;
    final effectiveMute = gameSettings.isMuted ?? false;
    final effectiveSpeed = gameSettings.fastForwardSpeed ?? global.defaultFastForwardSpeed;
    final effectiveOrientation = (gameSettings.orientation != null && gameSettings.orientation != 'auto')
        ? gameSettings.orientation!
        : global.defaultOrientation;
    final effectiveLayout = gameSettings.controlLayout ?? ControlLayoutConfig.defaults();
    final effectiveNdsLayout = gameSettings.ndsScreenLayout ?? 'vertical';
    final effectiveScale = gameSettings.screenScale ?? 'fit';
    final effectiveTouchCalibration = gameSettings.showTouchCalibration ?? false;

    return ResolvedGameSettings(
      gameId: gameId,
      audioVolume: effectiveVolume,
      isMuted: effectiveMute,
      fastForwardSpeed: effectiveSpeed,
      orientation: effectiveOrientation,
      controlLayout: effectiveLayout,
      ndsScreenLayout: effectiveNdsLayout,
      screenScale: effectiveScale,
      showTouchCalibration: effectiveTouchCalibration,
      rawGameSettings: gameSettings,
    );
  }
}

/// Resolved settings with precedence applied (per-game override -> global default fallback).
class ResolvedGameSettings {
  final String gameId;
  final double audioVolume;
  final bool isMuted;
  final double fastForwardSpeed;
  final String orientation;
  final ControlLayoutConfig controlLayout;
  final String ndsScreenLayout;
  final String screenScale;
  final bool showTouchCalibration;
  final GameSettings rawGameSettings;

  const ResolvedGameSettings({
    required this.gameId,
    required this.audioVolume,
    required this.isMuted,
    required this.fastForwardSpeed,
    required this.orientation,
    required this.controlLayout,
    required this.ndsScreenLayout,
    required this.screenScale,
    required this.showTouchCalibration,
    required this.rawGameSettings,
  });
}
