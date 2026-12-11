import 'control_layout_config.dart';

/// Per-game specific settings and layout profile.
/// Overrides global defaults when set; falls back to global settings when null.
class GameSettings {
  final String gameId;
  final ControlLayoutConfig? controlLayout;
  final Map<ControlLayoutMode, ControlLayoutConfig> controlLayoutsByMode;
  final ControlLayoutMode? controlLayoutMode; // null means inherit global default / profile
  final PovMappingMode? povMappingMode; // null means auto from game profile
  final double? movementDeadZone; // 0.05..0.40
  final double? movementSensitivity; // 0.5..2.0
  final double? povDeadZone; // 0.05..0.40
  final double? povSensitivity; // 0.5..2.0
  final double? audioVolume; // 0.0 to 1.0, null means use global
  final bool? isMuted; // null means use global (false)
  final double? fastForwardSpeed; // 1.0, 1.5, 2.0, 3.0, 4.0, 8.0, null means use global
  final String? orientation; // 'auto', 'portrait', 'landscape', null means use global
  final String? ndsScreenLayout; // 'vertical', 'horizontal', 'topOnly', 'bottomOnly'
  final String? screenScale; // 'fit', 'stretch', 'pixelPerfect'
  final bool? showTouchCalibration; // null = false

  const GameSettings({
    required this.gameId,
    this.controlLayout,
    this.controlLayoutsByMode = const {},
    this.controlLayoutMode,
    this.povMappingMode,
    this.movementDeadZone,
    this.movementSensitivity,
    this.povDeadZone,
    this.povSensitivity,
    this.audioVolume,
    this.isMuted,
    this.fastForwardSpeed,
    this.orientation,
    this.ndsScreenLayout,
    this.screenScale,
    this.showTouchCalibration,
  });

  bool get hasCustomControls => controlLayout != null || controlLayoutsByMode.isNotEmpty;

  ControlLayoutConfig getLayoutForMode(ControlLayoutMode mode) {
    final stored = controlLayoutsByMode[mode];
    if (stored != null) return stored;
    if (mode == ControlLayoutMode.classic && controlLayout != null) {
      return controlLayout!;
    }
    return ControlLayoutConfig.defaultsForMode(mode);
  }

  GameSettings withLayoutForMode(ControlLayoutMode mode, ControlLayoutConfig? config) {
    final updatedMap = Map<ControlLayoutMode, ControlLayoutConfig>.from(controlLayoutsByMode);
    if (config == null) {
      updatedMap.remove(mode);
    } else {
      updatedMap[mode] = config;
    }
    return copyWith(
      controlLayoutsByMode: updatedMap,
      controlLayout: mode == ControlLayoutMode.classic ? config : controlLayout,
      clearControlLayout: mode == ControlLayoutMode.classic && config == null,
    );
  }

  GameSettings copyWith({
    String? gameId,
    ControlLayoutConfig? controlLayout,
    bool clearControlLayout = false,
    Map<ControlLayoutMode, ControlLayoutConfig>? controlLayoutsByMode,
    ControlLayoutMode? controlLayoutMode,
    bool clearControlLayoutMode = false,
    PovMappingMode? povMappingMode,
    bool clearPovMappingMode = false,
    double? movementDeadZone,
    double? movementSensitivity,
    double? povDeadZone,
    double? povSensitivity,
    double? audioVolume,
    bool clearAudioVolume = false,
    bool? isMuted,
    bool clearIsMuted = false,
    double? fastForwardSpeed,
    bool clearFastForwardSpeed = false,
    String? orientation,
    bool clearOrientation = false,
    String? ndsScreenLayout,
    bool clearNdsScreenLayout = false,
    String? screenScale,
    bool clearScreenScale = false,
    bool? showTouchCalibration,
    bool clearShowTouchCalibration = false,
  }) {
    return GameSettings(
      gameId: gameId ?? this.gameId,
      controlLayout: clearControlLayout ? null : (controlLayout ?? this.controlLayout),
      controlLayoutsByMode: controlLayoutsByMode ?? this.controlLayoutsByMode,
      controlLayoutMode: clearControlLayoutMode ? null : (controlLayoutMode ?? this.controlLayoutMode),
      povMappingMode: clearPovMappingMode ? null : (povMappingMode ?? this.povMappingMode),
      movementDeadZone: movementDeadZone ?? this.movementDeadZone,
      movementSensitivity: movementSensitivity ?? this.movementSensitivity,
      povDeadZone: povDeadZone ?? this.povDeadZone,
      povSensitivity: povSensitivity ?? this.povSensitivity,
      audioVolume: clearAudioVolume ? null : (audioVolume ?? this.audioVolume),
      isMuted: clearIsMuted ? null : (isMuted ?? this.isMuted),
      fastForwardSpeed: clearFastForwardSpeed ? null : (fastForwardSpeed ?? this.fastForwardSpeed),
      orientation: clearOrientation ? null : (orientation ?? this.orientation),
      ndsScreenLayout: clearNdsScreenLayout ? null : (ndsScreenLayout ?? this.ndsScreenLayout),
      screenScale: clearScreenScale ? null : (screenScale ?? this.screenScale),
      showTouchCalibration: clearShowTouchCalibration ? null : (showTouchCalibration ?? this.showTouchCalibration),
    );
  }

  Map<String, dynamic> toJson() {
    final layoutsJson = <String, dynamic>{};
    controlLayoutsByMode.forEach((mode, cfg) {
      layoutsJson[mode.name] = cfg.toJson();
    });

    return {
      'gameId': gameId,
      if (controlLayout != null) 'controlLayout': controlLayout!.toJson(),
      if (layoutsJson.isNotEmpty) 'controlLayoutsByMode': layoutsJson,
      if (controlLayoutMode != null) 'controlLayoutMode': controlLayoutMode!.name,
      if (povMappingMode != null) 'povMappingMode': povMappingMode!.name,
      if (movementDeadZone != null) 'movementDeadZone': movementDeadZone,
      if (movementSensitivity != null) 'movementSensitivity': movementSensitivity,
      if (povDeadZone != null) 'povDeadZone': povDeadZone,
      if (povSensitivity != null) 'povSensitivity': povSensitivity,
      if (audioVolume != null) 'audioVolume': audioVolume,
      if (isMuted != null) 'isMuted': isMuted,
      if (fastForwardSpeed != null) 'fastForwardSpeed': fastForwardSpeed,
      if (orientation != null) 'orientation': orientation,
      if (ndsScreenLayout != null) 'ndsScreenLayout': ndsScreenLayout,
      if (screenScale != null) 'screenScale': screenScale,
      if (showTouchCalibration != null) 'showTouchCalibration': showTouchCalibration,
    };
  }

  factory GameSettings.fromJson(Map<String, dynamic> json) {
    ControlLayoutConfig? layout;
    if (json.containsKey('controlLayout') && json['controlLayout'] is Map) {
      layout = ControlLayoutConfig.fromJson(
        Map<String, dynamic>.from(json['controlLayout'] as Map),
        mode: ControlLayoutMode.classic,
      );
    }

    final layoutsByMode = <ControlLayoutMode, ControlLayoutConfig>{};
    if (json['controlLayoutsByMode'] is Map) {
      final rawMap = Map<String, dynamic>.from(json['controlLayoutsByMode'] as Map);
      for (final mode in ControlLayoutMode.values) {
        if (rawMap[mode.name] is Map) {
          layoutsByMode[mode] = ControlLayoutConfig.fromJson(
            Map<String, dynamic>.from(rawMap[mode.name] as Map),
            mode: mode,
          );
        }
      }
    }
    if (layout != null && !layoutsByMode.containsKey(ControlLayoutMode.classic)) {
      layoutsByMode[ControlLayoutMode.classic] = layout;
    }

    return GameSettings(
      gameId: json['gameId'] as String? ?? '',
      controlLayout: layout,
      controlLayoutsByMode: layoutsByMode,
      controlLayoutMode: json['controlLayoutMode'] != null
          ? ControlLayoutMode.fromString(json['controlLayoutMode'] as String?)
          : null,
      povMappingMode: json['povMappingMode'] != null
          ? PovMappingMode.fromString(json['povMappingMode'] as String?)
          : null,
      movementDeadZone: (json['movementDeadZone'] as num?)?.toDouble(),
      movementSensitivity: (json['movementSensitivity'] as num?)?.toDouble(),
      povDeadZone: (json['povDeadZone'] as num?)?.toDouble(),
      povSensitivity: (json['povSensitivity'] as num?)?.toDouble(),
      audioVolume: (json['audioVolume'] as num?)?.toDouble(),
      isMuted: json['isMuted'] as bool?,
      fastForwardSpeed: (json['fastForwardSpeed'] as num?)?.toDouble(),
      orientation: json['orientation'] as String?,
      ndsScreenLayout: json['ndsScreenLayout'] as String?,
      screenScale: json['screenScale'] as String?,
      showTouchCalibration: json['showTouchCalibration'] as bool?,
    );
  }

  factory GameSettings.defaults(String gameId) {
    return GameSettings(
      gameId: gameId,
      controlLayout: null,
      controlLayoutsByMode: const {},
      controlLayoutMode: null,
      povMappingMode: null,
      movementDeadZone: null,
      movementSensitivity: null,
      povDeadZone: null,
      povSensitivity: null,
      audioVolume: null, // Inherit global volume
      isMuted: null, // Inherit global
      fastForwardSpeed: null, // Inherit global speed
      orientation: null, // Inherit global orientation
      ndsScreenLayout: 'vertical',
      screenScale: 'fit',
      showTouchCalibration: false,
    );
  }
}
