import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../data/models/control_layout_config.dart';
import '../data/models/game.dart';
import '../data/models/game_settings.dart';
import 'game_profile_service.dart';
import 'settings_service.dart';

/// Centralized manager for per-game settings and per-game control layout persistence.
/// Ensures game-specific overrides take precedence over global defaults.
class GameSettingsService {
  static final GameSettingsService _instance = GameSettingsService._internal();
  factory GameSettingsService() => _instance;
  GameSettingsService._internal();

  static const String _keyPrefix = 'game_settings_';
  final GameProfileService _profileService = GameProfileService();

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

  /// Retrieves the control layout for [gameId] and [mode], falling back to mode defaults if unconfigured.
  Future<ControlLayoutConfig> getControlLayout(
    String gameId, {
    ControlLayoutMode mode = ControlLayoutMode.classic,
  }) async {
    final settings = await getSettings(gameId);
    return settings.getLayoutForMode(mode);
  }

  /// Persists a custom control layout specifically for [gameId] and [mode] without touching other modes.
  Future<void> saveControlLayout(
    String gameId,
    ControlLayoutConfig config, {
    ControlLayoutMode mode = ControlLayoutMode.classic,
  }) async {
    final settings = await getSettings(gameId);
    final updated = settings.withLayoutForMode(mode, config);
    await saveSettings(updated);
  }

  /// Persists the selected control layout mode (classic, dualJoystick, povJoystick) for [gameId].
  /// Pass null to clear the per-game override and revert to global default.
  Future<void> saveControlLayoutMode(String gameId, ControlLayoutMode? mode) async {
    final settings = await getSettings(gameId);
    final updated = mode == null
        ? settings.copyWith(clearControlLayoutMode: true)
        : settings.copyWith(controlLayoutMode: mode);
    await saveSettings(updated);
  }

  /// Resets the control layout for [gameId] (for [mode], or all modes when [resetAllModes] is true).
  Future<void> resetControlLayout(
    String gameId, {
    ControlLayoutMode? mode,
    bool resetAllModes = false,
  }) async {
    final settings = await getSettings(gameId);
    GameSettings updated;
    if (resetAllModes || mode == null) {
      updated = settings.copyWith(
        clearControlLayout: true,
        controlLayoutsByMode: const {},
      );
    } else {
      updated = settings.withLayoutForMode(mode, null);
    }
    await saveSettings(updated);
  }

  /// Completely clears custom settings for [gameId], reverting to global defaults.
  Future<void> resetSettings(String gameId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('$_keyPrefix$gameId');
  }

  /// Resolves effective settings for [gameId] by merging per-game overrides with global defaults
  /// and metadata-based game profile recommendations.
  ///
  /// Precedence rule for ControlLayoutMode:
  /// 1. Explicit per-game override (`gameSettings.controlLayoutMode`)
  /// 2. User-configured Global Default (`global.defaultControlLayoutMode`) when explicitly set
  /// 3. Confident ROM header metadata profile (`GameProfileService`)
  /// 4. Global fallback default
  Future<ResolvedGameSettings> getResolvedSettings(
    String gameId, {
    SettingsService? globalSettings,
    Game? game,
  }) async {
    final global = globalSettings ?? SettingsService();
    final gameSettings = await getSettings(gameId);

    final recommendation = game != null ? _profileService.getRecommendation(game) : null;

    ControlLayoutMode effectiveLayoutMode;
    bool isUsingPerGameLayoutMode = gameSettings.controlLayoutMode != null;
    if (isUsingPerGameLayoutMode) {
      effectiveLayoutMode = gameSettings.controlLayoutMode!;
    } else if (global.hasCustomDefaultControlLayoutMode || recommendation == null || !recommendation.isConfident) {
      effectiveLayoutMode = global.defaultControlLayoutMode;
    } else {
      effectiveLayoutMode = recommendation.layoutMode;
    }

    final effectivePovMode = gameSettings.povMappingMode ??
        (recommendation?.povMode ?? PovMappingMode.shoulderAndFace);

    final effectiveVolume = gameSettings.audioVolume ?? global.audioVolume;
    final effectiveMute = gameSettings.isMuted ?? false;
    final effectiveSpeed = gameSettings.fastForwardSpeed ?? global.defaultFastForwardSpeed;
    final effectiveOrientation = (gameSettings.orientation != null && gameSettings.orientation != 'auto')
        ? gameSettings.orientation!
        : global.defaultOrientation;
    final resolvedLayoutsByMode = <ControlLayoutMode, ControlLayoutConfig>{
      for (final mode in ControlLayoutMode.values) mode: gameSettings.getLayoutForMode(mode),
    };
    final effectiveLayout = resolvedLayoutsByMode[effectiveLayoutMode]!;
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
      controlLayoutsByMode: resolvedLayoutsByMode,
      controlLayoutMode: effectiveLayoutMode,
      isUsingPerGameLayoutMode: isUsingPerGameLayoutMode,
      recommendedLayoutMode: recommendation?.isConfident == true ? recommendation!.layoutMode : null,
      povMappingMode: effectivePovMode,
      movementDeadZone: (gameSettings.movementDeadZone ?? 0.18).clamp(0.05, 0.45),
      movementSensitivity: (gameSettings.movementSensitivity ?? 1.0).clamp(0.5, 2.0),
      povDeadZone: (gameSettings.povDeadZone ?? 0.20).clamp(0.05, 0.45),
      povSensitivity: (gameSettings.povSensitivity ?? 1.0).clamp(0.5, 2.0),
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
  final Map<ControlLayoutMode, ControlLayoutConfig> controlLayoutsByMode;
  final ControlLayoutMode controlLayoutMode;
  final bool isUsingPerGameLayoutMode;
  final ControlLayoutMode? recommendedLayoutMode;
  final PovMappingMode povMappingMode;
  final double movementDeadZone;
  final double movementSensitivity;
  final double povDeadZone;
  final double povSensitivity;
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
    required this.controlLayoutsByMode,
    required this.controlLayoutMode,
    required this.isUsingPerGameLayoutMode,
    required this.recommendedLayoutMode,
    required this.povMappingMode,
    required this.movementDeadZone,
    required this.movementSensitivity,
    required this.povDeadZone,
    required this.povSensitivity,
    required this.ndsScreenLayout,
    required this.screenScale,
    required this.showTouchCalibration,
    required this.rawGameSettings,
  });

  ControlLayoutConfig layoutForMode(ControlLayoutMode mode) =>
      controlLayoutsByMode[mode] ?? ControlLayoutConfig.defaultsForMode(mode);
}
