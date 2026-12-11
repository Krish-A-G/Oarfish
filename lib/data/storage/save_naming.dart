import 'package:path/path.dart' as p;
import '../models/platform_type.dart';

class ParsedInstanceSave {
  final int instanceNumber;
  final String extension;

  const ParsedInstanceSave({
    required this.instanceNumber,
    required this.extension,
  });
}

/// Naming parser & builder for battery save files stored alongside ROMs.
///
/// Format: `<RomStem> <N>I.<ext>`
/// - GBA: `Pokemon Emerald 1I.sav`, `Pokemon Emerald 2I.sav`, ...
/// - NDS: `Pokemon Platinum 1I.dsv`, `Pokemon Platinum 2I.dsv`, ... (also recognizes `.sav`)
class RomSaveNaming {
  static final RegExp _suffixRegex = RegExp(r'^\s+([1-9][0-9]*)[iI]$');

  /// Extracts base filename without `.gba`/`.nds` extension, preserving spaces & special chars.
  static String romStemFromFilename(String romFilename) {
    final base = p.basename(romFilename);
    final dot = base.lastIndexOf('.');
    if (dot <= 0) return base;
    return base.substring(0, dot);
  }

  /// Canonical save extension required for newly created instance saves on [platform].
  static String preferredSaveExtension(PlatformType platform) {
    return platform == PlatformType.nds ? '.dsv' : '.sav';
  }

  /// Accepted external save extensions for [platform].
  static List<String> acceptedSaveExtensions(PlatformType platform) {
    return platform == PlatformType.nds ? const ['.dsv', '.sav'] : const ['.sav'];
  }

  /// Constructs `<RomStem> <N>I.<ext>` cleanly next to the ROM file.
  static String buildInstanceSaveFileName({
    required String romFilename,
    required int instanceNumber,
    required PlatformType platform,
    String? overrideExtension,
  }) {
    if (instanceNumber < 1) {
      throw ArgumentError('Instance number must be >= 1. Received: $instanceNumber');
    }
    final stem = romStemFromFilename(romFilename);
    var ext = overrideExtension ?? preferredSaveExtension(platform);
    if (!ext.startsWith('.')) ext = '.$ext';
    return '$stem ${instanceNumber}I$ext';
  }

  /// Parses an existing save filename inside the same directory as [romFilename].
  /// Returns null if it does not match `<RomStem> <N>I.<ext>`.
  static ParsedInstanceSave? parseInstanceSaveFileName({
    required String romFilename,
    required String candidateFilename,
    required PlatformType platform,
  }) {
    final baseCandidate = p.basename(candidateFilename);
    if (baseCandidate.startsWith('.')) return null;

    final ext = p.extension(baseCandidate).toLowerCase();
    if (!acceptedSaveExtensions(platform).contains(ext)) {
      return null;
    }

    final dot = baseCandidate.lastIndexOf('.');
    if (dot <= 0) return null;
    final body = baseCandidate.substring(0, dot);

    final romStem = romStemFromFilename(romFilename);
    if (romStem.isEmpty || body.length <= romStem.length + 2) {
      return null;
    }

    if (body.substring(0, romStem.length).toLowerCase() != romStem.toLowerCase()) {
      return null;
    }

    final trailing = body.substring(romStem.length);
    final match = _suffixRegex.firstMatch(trailing);
    if (match == null) return null;

    final instanceNum = int.tryParse(match.group(1) ?? '');
    if (instanceNum == null || instanceNum < 1) return null;

    return ParsedInstanceSave(
      instanceNumber: instanceNum,
      extension: ext,
    );
  }
}
