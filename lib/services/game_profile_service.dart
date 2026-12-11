import '../data/models/control_layout_config.dart';
import '../data/models/game.dart';
import '../data/models/platform_type.dart';

class GameControlRecommendation {
  final ControlLayoutMode layoutMode;
  final PovMappingMode povMode;
  final bool isConfident;
  final String reason;

  const GameControlRecommendation({
    required this.layoutMode,
    required this.povMode,
    required this.isConfident,
    required this.reason,
  });
}

/// Recommends control profiles based on hardware platform and ROM header Game Codes
/// (avoiding fragile filename matching). Falls back to user global default if unrecognized.
class GameProfileService {
  static final GameProfileService _instance = GameProfileService._internal();
  factory GameProfileService() => _instance;
  GameProfileService._internal();

  // Confident 4-char ROM Header Game Code mappings (first 3 chars match regional variants)
  static const Map<String, ControlLayoutMode> _codeRecommendations = {
    // 3D / Free-Camera NDS Titles
    'ASM': ControlLayoutMode.dualJoystick, // Super Mario 64 DS
    'AMH': ControlLayoutMode.povJoystick,  // Metroid Prime Hunters
    'YBO': ControlLayoutMode.povJoystick,  // Golden Sun: Dark Dawn
    'AOK': ControlLayoutMode.povJoystick,  // Kingdom Hearts 358/2 Days
    'BK9': ControlLayoutMode.povJoystick,  // Kingdom Hearts Re:coded
    'AQE': ControlLayoutMode.povJoystick,  // Dragon Quest IX

    // Traditional 2D / Grid-Based GBA & NDS Titles
    'AXV': ControlLayoutMode.classic, // Ruby
    'AXP': ControlLayoutMode.classic, // Sapphire
    'BPE': ControlLayoutMode.classic, // Emerald
    'BPR': ControlLayoutMode.classic, // FireRed
    'BPG': ControlLayoutMode.classic, // LeafGreen
    'ADA': ControlLayoutMode.classic, // Diamond
    'APA': ControlLayoutMode.classic, // Pearl
    'CPU': ControlLayoutMode.classic, // Platinum
    'IPK': ControlLayoutMode.classic, // HeartGold
    'IPG': ControlLayoutMode.classic, // SoulSilver
    'IRA': ControlLayoutMode.classic, // Black
    'IRE': ControlLayoutMode.classic, // White
    'IRD': ControlLayoutMode.classic, // White 2
  };

  static const Map<String, PovMappingMode> _povModeRecommendations = {
    'AMH': PovMappingMode.touchscreenDrag, // Metroid Prime Hunters
    'ASM': PovMappingMode.shoulderAndFace, // SM64DS camera via L/R + X/Y
    'YBO': PovMappingMode.shoulderAndFace,
    'AOK': PovMappingMode.shoulderAndFace,
    'BK9': PovMappingMode.shoulderAndFace,
    'AQE': PovMappingMode.shoulderAndFace,
  };

  /// Inspects [game] metadata (primarily 4-char ROM `gameCode` and `platform`).
  /// Returns `isConfident: false` when unknown so caller falls back cleanly to global default.
  GameControlRecommendation getRecommendation(Game game) {
    final code = game.gameCode?.trim().toUpperCase();
    if (code != null && code.length >= 3) {
      final prefix = code.substring(0, 3);
      if (_codeRecommendations.containsKey(prefix)) {
        final mode = _codeRecommendations[prefix]!;
        final povMode = _povModeRecommendations[prefix] ?? PovMappingMode.shoulderAndFace;
        return GameControlRecommendation(
          layoutMode: mode,
          povMode: povMode,
          isConfident: true,
          reason: 'Matched ROM header ID $code',
        );
      }
    }

    // GBA titles without special override default confidently to Classic directional controls
    if (game.platform == PlatformType.gba) {
      return const GameControlRecommendation(
        layoutMode: ControlLayoutMode.classic,
        povMode: PovMappingMode.shoulderAndFace,
        isConfident: true,
        reason: 'GBA directional profile',
      );
    }

    // Unknown/homebrew/unclassified NDS ROM -> defer cleanly to user's global default
    return const GameControlRecommendation(
      layoutMode: ControlLayoutMode.classic,
      povMode: PovMappingMode.shoulderAndFace,
      isConfident: false,
      reason: 'Uses global default layout',
    );
  }
}
