import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import '../data/models/platform_type.dart';
import '../data/storage/app_storage_manager.dart';

class RomMetadata {
  final String title;
  final String? gameCode;
  final String? makerCode;
  final PlatformType platform;
  final String sha256Hash;
  final int fileSize;

  const RomMetadata({
    required this.title,
    this.gameCode,
    this.makerCode,
    required this.platform,
    required this.sha256Hash,
    required this.fileSize,
  });
}

class RomMetadataService {
  static final RomMetadataService _instance = RomMetadataService._internal();
  factory RomMetadataService() => _instance;
  RomMetadataService._internal();

  // Known Pokemon Game Code mappings for clean title display
  static const Map<String, String> _knownPokemonGames = {
    // GBA
    'AXVE': 'Pokémon Ruby (USA)',
    'AXVP': 'Pokémon Ruby (Europe)',
    'AXVJ': 'Pokémon Ruby (Japan)',
    'AXPE': 'Pokémon Sapphire (USA)',
    'AXPP': 'Pokémon Sapphire (Europe)',
    'AXPJ': 'Pokémon Sapphire (Japan)',
    'BPEE': 'Pokémon Emerald (USA)',
    'BPEP': 'Pokémon Emerald (Europe)',
    'BPEJ': 'Pokémon Emerald (Japan)',
    'BPRE': 'Pokémon FireRed (USA)',
    'BPRP': 'Pokémon FireRed (Europe)',
    'BPRJ': 'Pokémon FireRed (Japan)',
    'BPGE': 'Pokémon LeafGreen (USA)',
    'BPGP': 'Pokémon LeafGreen (Europe)',
    'BPGJ': 'Pokémon LeafGreen (Japan)',

    // NDS
    'ADAE': 'Pokémon Diamond (USA)',
    'ADAP': 'Pokémon Diamond (Europe)',
    'ADAJ': 'Pokémon Diamond (Japan)',
    'APAE': 'Pokémon Pearl (USA)',
    'APAP': 'Pokémon Pearl (Europe)',
    'APAJ': 'Pokémon Pearl (Japan)',
    'CPUE': 'Pokémon Platinum (USA)',
    'CPUP': 'Pokémon Platinum (Europe)',
    'CPUJ': 'Pokémon Platinum (Japan)',
    'IPKE': 'Pokémon HeartGold (USA)',
    'IPKP': 'Pokémon HeartGold (Europe)',
    'IPKJ': 'Pokémon HeartGold (Japan)',
    'IPGE': 'Pokémon SoulSilver (USA)',
    'IPGP': 'Pokémon SoulSilver (Europe)',
    'IPGJ': 'Pokémon SoulSilver (Japan)',
    'IRAE': 'Pokémon Black (USA)',
    'IRAP': 'Pokémon Black (Europe)',
    'IRAJ': 'Pokémon Black (Japan)',
    'IREA': 'Pokémon White (USA)',
    'IREP': 'Pokémon White (Europe)',
    'IREJ': 'Pokémon White (Japan)',
    'IREO': 'Pokémon Black 2 (USA)',
    'IRE2': 'Pokémon Black 2 (Europe)',
    'IRDO': 'Pokémon White 2 (USA)',
    'IRD2': 'Pokémon White 2 (Europe)',
  };

  /// Extracts metadata + fast partial fingerprint (reads at most ~128 KB instead of the whole ROM).
  Future<RomMetadata> parseFromReader({
    required String romDisplayName,
    required int fileSize,
    required Future<Uint8List?> Function(int offset, int length) readRange,
  }) async {
    final ext = p.extension(romDisplayName).toLowerCase();
    final PlatformType platform;
    if (ext == '.gba') {
      platform = PlatformType.gba;
    } else if (ext == '.nds') {
      platform = PlatformType.nds;
    } else {
      throw ArgumentError('Unsupported ROM file extension: $ext');
    }

    final headerBytes = await readRange(0, 512) ?? Uint8List(0);
    final tailOffset = fileSize > 65536 ? fileSize - 65536 : 0;
    final headChunk = await readRange(0, fileSize < 65536 ? fileSize : 65536) ?? Uint8List(0);
    final tailChunk = fileSize > 65536 ? (await readRange(tailOffset, 65536) ?? Uint8List(0)) : Uint8List(0);

    final sizeData = ByteData(8)..setInt64(0, fileSize, Endian.little);
    final fingerprintBuf = Uint8List(8 + headChunk.length + tailChunk.length)
      ..setRange(0, 8, sizeData.buffer.asUint8List())
      ..setRange(8, 8 + headChunk.length, headChunk)
      ..setRange(8 + headChunk.length, 8 + headChunk.length + tailChunk.length, tailChunk);
    final fingerprintHash = AppStorageManager().computeBytesSha256(fingerprintBuf);

    return _parseHeaderMetadata(
      headerBytes: headerBytes,
      fileName: romDisplayName,
      platform: platform,
      hash: fingerprintHash,
      fileSize: fileSize,
    );
  }

  /// Parses ROM metadata from a given file using streaming chunked SHA-256
  Future<RomMetadata> parseRom(
    File file, {
    void Function(int bytesProcessed, int totalBytes)? onHashProgress,
  }) async {
    if (!await file.exists()) {
      throw FileSystemException('ROM file does not exist', file.path);
    }

    final ext = file.path.toLowerCase();
    final PlatformType platform;
    if (ext.endsWith('.gba')) {
      platform = PlatformType.gba;
    } else if (ext.endsWith('.nds')) {
      platform = PlatformType.nds;
    } else {
      throw ArgumentError('Unsupported ROM file extension: $ext');
    }

    final fileSize = await file.length();
    final sha256Hash = await AppStorageManager().computeSha256(
      file,
      onProgress: onHashProgress,
    );

    // Read header bytes (first 512 bytes is sufficient for both GBA and NDS)
    final raf = await file.open(mode: FileMode.read);
    final Uint8List headerBytes;
    try {
      headerBytes = await raf.read(512);
    } finally {
      await raf.close();
    }

    return _parseHeaderMetadata(
      headerBytes: headerBytes,
      fileName: file.path,
      platform: platform,
      hash: sha256Hash,
      fileSize: fileSize,
    );
  }

  RomMetadata _parseHeaderMetadata({
    required Uint8List headerBytes,
    required String fileName,
    required PlatformType platform,
    required String hash,
    required int fileSize,
  }) {
    String extractedTitle;
    String? gameCode;
    String? makerCode;

    if (platform == PlatformType.gba) {
      if (headerBytes.length >= 0xB2) {
        final titleBytes = headerBytes.sublist(0xA0, 0xAC);
        extractedTitle = _cleanAscii(titleBytes);
        final codeBytes = headerBytes.sublist(0xAC, 0xB0);
        gameCode = _cleanAscii(codeBytes);
        final makerBytes = headerBytes.sublist(0xB0, 0xB2);
        makerCode = _cleanAscii(makerBytes);
      } else {
        extractedTitle = _filenameWithoutExtension(fileName);
      }
    } else {
      if (headerBytes.length >= 0x12) {
        final titleBytes = headerBytes.sublist(0x00, 0x0C);
        extractedTitle = _cleanAscii(titleBytes);
        final codeBytes = headerBytes.sublist(0x0C, 0x10);
        gameCode = _cleanAscii(codeBytes);
        final makerBytes = headerBytes.sublist(0x10, 0x12);
        makerCode = _cleanAscii(makerBytes);
      } else {
        extractedTitle = _filenameWithoutExtension(fileName);
      }
    }

    String finalTitle = extractedTitle;
    if (gameCode != null && _knownPokemonGames.containsKey(gameCode)) {
      finalTitle = _knownPokemonGames[gameCode]!;
    } else if (finalTitle.trim().isEmpty) {
      finalTitle = _filenameWithoutExtension(fileName);
    }

    return RomMetadata(
      title: finalTitle,
      gameCode: gameCode,
      makerCode: makerCode,
      platform: platform,
      sha256Hash: hash,
      fileSize: fileSize,
    );
  }

  String _cleanAscii(Uint8List bytes) {
    final chars = <int>[];
    for (final b in bytes) {
      if (b >= 32 && b <= 126) {
        chars.add(b);
      } else if (b == 0) {
        break;
      }
    }
    return ascii.decode(chars).trim();
  }

  String _filenameWithoutExtension(String path) {
    final filename = path.split(Platform.pathSeparator).last;
    final dotIndex = filename.lastIndexOf('.');
    if (dotIndex != -1) {
      return filename.substring(0, dotIndex);
    }
    return filename;
  }
}
