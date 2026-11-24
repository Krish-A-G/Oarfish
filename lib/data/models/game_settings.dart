import 'control_layout_config.dart';

/// Per-game specific settings and layout profile.
/// Overrides global defaults when set; falls back to global settings when null.
class GameSettings {
  final String gameId;
  final ControlLayoutConfig? controlLayout;
  final double? audioVolume; // 0.0 to 1.0, null means use global
  final bool? isMuted; // null means use global (false)
  final double? fastForwardSpeed; // 1.5, 2.0, 3.0, 4.0, 8.0, null means use global
  final String? orientation; // 'auto', 'portrait', 'landscape', null means use global
  final String? ndsScreenLayout; // 'vertical', 'horizontal', 'topOnly', 'bottomOnly'
  final String? screenScale; // 'fit', 'stretch', 'pixelPerfect'
  final bool? showTouchCalibration; // null = false

  const GameSettings({
    required this.gameId,
    this.controlLayout,
    this.audioVolume,
    this.isMuted,
    this.fastForwardSpeed,
    this.orientation,
    this.ndsScreenLayout,
    this.screenScale,
    this.showTouchCalibration,
  });

  bool get hasCustomControls => controlLayout != null;

  GameSettings copyWith({
    String? gameId,
    ControlLayoutConfig? controlLayout,
    bool clearControlLayout = false,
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
      audioVolume: clearAudioVolume ? null : (audioVolume ?? this.audioVolume),
      isMuted: clearIsMuted ? null : (isMuted ?? this.isMuted),
      fastForwardSpeed: clearFastForwardSpeed ? null : (fastForwardSpeed ?? this.fastForwardSpeed),
      orientation: clearOrientation ? null : (orientation ?? this.orientation),
      ndsScreenLayout: clearNdsScreenLayout ? null : (ndsScreenLayout ?? this.ndsScreenLayout),
      screenScale: clearScreenScale ? null : (screenScale ?? this.screenScale),
      showTouchCalibration: clearShowTouchCalibration ? null : (showTouchCalibration ?? this.showTouchCalibration),
    );
  }

  Map<String, dynamic> toJson() => {
        'gameId': gameId,
        if (controlLayout != null) 'controlLayout': controlLayout!.toJson(),
        if (audioVolume != null) 'audioVolume': audioVolume,
        if (isMuted != null) 'isMuted': isMuted,
        if (fastForwardSpeed != null) 'fastForwardSpeed': fastForwardSpeed,
        if (orientation != null) 'orientation': orientation,
        if (ndsScreenLayout != null) 'ndsScreenLayout': ndsScreenLayout,
        if (screenScale != null) 'screenScale': screenScale,
        if (showTouchCalibration != null) 'showTouchCalibration': showTouchCalibration,
      };

  factory GameSettings.fromJson(Map<String, dynamic> json) {
    ControlLayoutConfig? layout;
    if (json.containsKey('controlLayout') && json['controlLayout'] is Map) {
      layout = ControlLayoutConfig.fromJson(
        Map<String, dynamic>.from(json['controlLayout'] as Map),
      );
    }

    return GameSettings(
      gameId: json['gameId'] as String? ?? '',
      controlLayout: layout,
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
      controlLayout: ControlLayoutConfig.defaults(),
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
