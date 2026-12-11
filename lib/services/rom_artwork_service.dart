import 'dart:io';
import 'dart:typed_data';
import '../data/models/game.dart';
import '../data/models/platform_type.dart';
import '../data/storage/app_storage_manager.dart';

/// Generates, decodes, and caches persistent offline cover artwork PNGs for GBA and NDS ROMs.
/// - For Nintendo DS (.nds) ROMs: extracts the authentic embedded 32x32 4bpp icon & 16-color BGR555 palette
///   from the ROM header banner offset (0x68) and composites it onto a high-contrast cartridge card PNG.
/// - For GBA (.gba) ROMs and bannerless ROMs: synthesizes a crisp, deterministic offline cartridge artwork PNG
///   seeded by Game Code / SHA-256 hash.
class RomArtworkService {
  static final RomArtworkService _instance = RomArtworkService._internal();
  factory RomArtworkService() => _instance;
  RomArtworkService._internal();

  final AppStorageManager _storage = AppStorageManager();

  static const int _canvasSize = 128;

  /// Ensures [game] has an existing, valid offline artwork PNG on disk and returns its path.
  Future<String?> ensureArtworkForGame(
    Game game, {
    Future<Uint8List?> Function(int offset, int length)? readRange,
  }) async {
    try {
      // Preserve existing valid artwork file if present
      if (game.artworkPath != null && game.artworkPath!.isNotEmpty) {
        final existing = File(game.artworkPath!);
        if (await existing.exists() && await existing.length() > 0) {
          return existing.path;
        }
      }

      final targetFile = _storage.getGameArtworkFile(game.id);
      if (await targetFile.exists() && await targetFile.length() > 0) {
        return targetFile.path;
      }

      Uint8List? ndsIconRgba;
      if (game.platform == PlatformType.nds) {
        if (readRange != null) {
          ndsIconRgba = await extractNdsBannerIconFromReader(
            readRange: readRange,
            fileLength: game.fileSize,
          );
        } else if (!game.isSafUri && game.romPath.isNotEmpty) {
          final romFile = File(game.romPath);
          if (await romFile.exists()) {
            ndsIconRgba = await extractNdsBannerIconRgba(romFile);
          }
        }
      }

      final pngBytes = _renderCoverPng(
        game: game,
        ndsIcon32x32Rgba: ndsIconRgba,
      );

      await _storage.atomicWriteBytes(targetFile, pngBytes);
      return targetFile.path;
    } catch (_) {
      return null;
    }
  }

  /// Extracts the NDS 32x32 banner icon via byte-range reader (supports SAF URIs without full ROM load).
  Future<Uint8List?> extractNdsBannerIconFromReader({
    required Future<Uint8List?> Function(int offset, int length) readRange,
    required int fileLength,
  }) async {
    try {
      if (fileLength < 0x200) return null;
      final ptrBytes = await readRange(0x68, 4);
      if (ptrBytes == null || ptrBytes.length < 4) return null;
      final bannerOffset = ByteData.sublistView(ptrBytes).getUint32(0, Endian.little);
      if (bannerOffset < 0x200 || bannerOffset + 0x240 > fileLength) {
        return null;
      }
      final banner = await readRange(bannerOffset, 0x240);
      if (banner == null || banner.length < 0x240) return null;
      return decodeNdsBannerTileData(banner);
    } catch (_) {
      return null;
    }
  }

  /// Decodes the embedded 32x32 RGBA8888 icon from a Nintendo DS (.nds) ROM banner.
  /// Returns a 32*32*4 byte Uint8List, or null if no valid banner icon is found.
  Future<Uint8List?> extractNdsBannerIconRgba(File ndsRomFile) async {
    RandomAccessFile? raf;
    try {
      final fileLen = await ndsRomFile.length();
      if (fileLen < 0x200) return null;

      raf = await ndsRomFile.open(mode: FileMode.read);
      await raf.setPosition(0x68);
      final ptrBytes = await raf.read(4);
      if (ptrBytes.length < 4) return null;

      final bannerOffset = ByteData.sublistView(ptrBytes).getUint32(0, Endian.little);
      if (bannerOffset < 0x200 || bannerOffset + 0x240 > fileLen) {
        return null;
      }

      await raf.setPosition(bannerOffset);
      final banner = await raf.read(0x240);
      if (banner.length < 0x240) return null;

      return decodeNdsBannerTileData(banner);
    } catch (_) {
      return null;
    } finally {
      await raf?.close();
    }
  }

  /// Pure synchronous decoder for a 0x240-byte NDS banner block (4x4 tiles of 8x8 4bpp + BGR555 palette).
  @pragma('vm:prefer-inline')
  static Uint8List? decodeNdsBannerTileData(Uint8List banner) {
    if (banner.length < 0x240) return null;

    // Decode 16-entry BGR555 palette at 0x220..0x23F
    final paletteRgba = Uint8List(16 * 4);
    final bd = ByteData.sublistView(banner);
    bool hasOpaqueColor = false;
    for (int i = 0; i < 16; i++) {
      if (i == 0) {
        // Color index 0 is transparent in NDS 4bpp icons
        paletteRgba[0] = 0;
        paletteRgba[1] = 0;
        paletteRgba[2] = 0;
        paletteRgba[3] = 0;
        continue;
      }
      final bgr555 = bd.getUint16(0x220 + i * 2, Endian.little);
      final r5 = bgr555 & 0x1F;
      final g5 = (bgr555 >> 5) & 0x1F;
      final b5 = (bgr555 >> 10) & 0x1F;
      paletteRgba[i * 4 + 0] = (r5 << 3) | (r5 >> 2);
      paletteRgba[i * 4 + 1] = (g5 << 3) | (g5 >> 2);
      paletteRgba[i * 4 + 2] = (b5 << 3) | (b5 >> 2);
      paletteRgba[i * 4 + 3] = 0xFF;
      hasOpaqueColor = true;
    }
    if (!hasOpaqueColor) return null;

    // Decode 4x4 grid of 8x8 tiles (512 bytes starting at 0x20)
    final out = Uint8List(32 * 32 * 4);
    int nonTransparentPixels = 0;

    for (int tileY = 0; tileY < 4; tileY++) {
      for (int tileX = 0; tileX < 4; tileX++) {
        final tileOffset = 0x20 + ((tileY * 4 + tileX) * 32);
        for (int py = 0; py < 8; py++) {
          final rowOffset = tileOffset + py * 4;
          final y = tileY * 8 + py;
          for (int pxByte = 0; pxByte < 4; pxByte++) {
            final byteVal = banner[rowOffset + pxByte];
            final idx0 = byteVal & 0x0F;
            final idx1 = (byteVal >> 4) & 0x0F;

            final x0 = tileX * 8 + pxByte * 2;
            final dst0 = (y * 32 + x0) * 4;
            out[dst0 + 0] = paletteRgba[idx0 * 4 + 0];
            out[dst0 + 1] = paletteRgba[idx0 * 4 + 1];
            out[dst0 + 2] = paletteRgba[idx0 * 4 + 2];
            out[dst0 + 3] = paletteRgba[idx0 * 4 + 3];
            if (idx0 != 0) nonTransparentPixels++;

            final x1 = x0 + 1;
            final dst1 = (y * 32 + x1) * 4;
            out[dst1 + 0] = paletteRgba[idx1 * 4 + 0];
            out[dst1 + 1] = paletteRgba[idx1 * 4 + 1];
            out[dst1 + 2] = paletteRgba[idx1 * 4 + 2];
            out[dst1 + 3] = paletteRgba[idx1 * 4 + 3];
            if (idx1 != 0) nonTransparentPixels++;
          }
        }
      }
    }

    // Reject completely blank/uninitialized icons
    if (nonTransparentPixels < 8) return null;
    return out;
  }

  /// Composites either the decoded NDS 32x32 icon or a crisp offline GBA/NDS cartridge graphic
  /// into a compact PNG file (192x192).
  Uint8List _renderCoverPng({
    required Game game,
    Uint8List? ndsIcon32x32Rgba,
  }) {
    const int w = _canvasSize;
    const int h = _canvasSize;
    final rgba = Uint8List(w * h * 4);
    final accent = _pickAccentColor(game);

    // 1. Subtle radial charcoal backdrop (#121216 -> #1B1B22)
    const int cx = w ~/ 2;
    const int cy = h ~/ 2;
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final dx = (x - cx) / cx;
        final dy = (y - cy) / cy;
        final dist = (dx * dx + dy * dy).clamp(0.0, 1.5);
        final glow = (1.0 - (dist / 1.5)).clamp(0.0, 1.0);

        final int r = (16 + accent[0] * 0.14 * glow).round().clamp(0, 255);
        final int g = (16 + accent[1] * 0.14 * glow).round().clamp(0, 255);
        final int b = (20 + accent[2] * 0.14 * glow).round().clamp(0, 255);

        final off = (y * w + x) * 4;
        rgba[off + 0] = r;
        rgba[off + 1] = g;
        rgba[off + 2] = b;
        rgba[off + 3] = 255;
      }
    }

    // 2. Subtle inner hairline border frame in accent color
    for (int i = 10; i < w - 10; i++) {
      _blendPixel(rgba, w, i, 10, accent[0], accent[1], accent[2], 95);
      _blendPixel(rgba, w, i, h - 11, accent[0], accent[1], accent[2], 95);
      _blendPixel(rgba, w, 10, i, accent[0], accent[1], accent[2], 95);
      _blendPixel(rgba, w, w - 11, i, accent[0], accent[1], accent[2], 95);
    }

    if (ndsIcon32x32Rgba != null) {
      // Composite authentic 32x32 DS ROM icon scaled cleanly 3x -> 96x96 centered
      const int scale = 3;
      const int iconSize = 32 * scale; // 96
      const int startX = (w - iconSize) ~/ 2;
      const int startY = (h - iconSize) ~/ 2;

      // Subtle card backing behind the icon
      for (int y = startY - 6; y < startY + iconSize + 6; y++) {
        for (int x = startX - 6; x < startX + iconSize + 6; x++) {
          _blendPixel(rgba, w, x, y, 255, 255, 255, 14);
        }
      }

      for (int sy = 0; sy < 32; sy++) {
        for (int sx = 0; sx < 32; sx++) {
          final srcOff = (sy * 32 + sx) * 4;
          final a = ndsIcon32x32Rgba[srcOff + 3];
          if (a == 0) continue;
          final ir = ndsIcon32x32Rgba[srcOff + 0];
          final ig = ndsIcon32x32Rgba[srcOff + 1];
          final ib = ndsIcon32x32Rgba[srcOff + 2];

          for (int dy = 0; dy < scale; dy++) {
            for (int dx = 0; dx < scale; dx++) {
              _blendPixel(rgba, w, startX + sx * scale + dx, startY + sy * scale + dy, ir, ig, ib, a);
            }
          }
        }
      }
    } else {
      // Deterministic minimalist cartridge silhouette artwork (for GBA & bannerless ROMs)
      const int cartLeft = 28;
      const int cartRight = w - 28;
      const int cartTop = 20;
      const int cartBottom = h - 20;

      // Cartridge shell base
      for (int y = cartTop; y < cartBottom; y++) {
        for (int x = cartLeft; x < cartRight; x++) {
          final isGrip = y < cartTop + 10 && (x < cartLeft + 10 || x > cartRight - 10);
          final colorR = isGrip ? 38 : (accent[0] * 0.85).round();
          final colorG = isGrip ? 38 : (accent[1] * 0.85).round();
          final colorB = isGrip ? 44 : (accent[2] * 0.85).round();
          _setPixel(rgba, w, x, y, colorR, colorG, colorB, 255);
        }
      }

      // Top horizontal grip ridges
      for (int ridge = 0; ridge < 3; ridge++) {
        final ry = cartTop + 4 + ridge * 3;
        for (int x = cartLeft + 12; x < cartRight - 12; x++) {
          _blendPixel(rgba, w, x, ry, 0, 0, 0, 90);
        }
      }

      // Center artwork sticker plate
      const int labelLeft = cartLeft + 10;
      const int labelRight = cartRight - 10;
      const int labelTop = cartTop + 20;
      const int labelBottom = cartBottom - 14;
      for (int y = labelTop; y < labelBottom; y++) {
        for (int x = labelLeft; x < labelRight; x++) {
          _setPixel(rgba, w, x, y, 20, 20, 25, 255);
        }
      }

      // Diagonal geometric stripe inside label seeded from ROM hash/code
      for (int y = labelTop + 4; y < labelBottom - 4; y++) {
        for (int x = labelLeft + 4; x < labelRight - 4; x++) {
          final band = ((x - labelLeft) + (y - labelTop)) % 28;
          if (band < 10) {
            _blendPixel(rgba, w, x, y, accent[0], accent[1], accent[2], 190);
          } else if (band < 14) {
            _blendPixel(rgba, w, x, y, 245, 241, 233, 60);
          }
        }
      }

      // Bottom directional triangle notch
      for (int dy = 0; dy < 8; dy++) {
        for (int dx = -dy; dx <= dy; dx++) {
          _blendPixel(rgba, w, cx + dx, cartBottom - 8 - dy, 245, 241, 233, 120);
        }
      }
    }

    return _encodeRgbaToPng(w, h, rgba);
  }

  List<int> _pickAccentColor(Game game) {
    final code = (game.gameCode ?? '').toUpperCase();
    if (code.startsWith('AXV')) return [214, 58, 58];   // Ruby Red
    if (code.startsWith('AXP')) return [46, 118, 214];  // Sapphire Blue
    if (code.startsWith('BPE')) return [46, 168, 92];   // Emerald Green
    if (code.startsWith('BPR')) return [232, 82, 42];   // FireRed Orange-Red
    if (code.startsWith('BPG')) return [76, 175, 80];   // LeafGreen
    if (code.startsWith('ADA')) return [92, 148, 224];  // Diamond Blue
    if (code.startsWith('APA')) return [216, 118, 178]; // Pearl Pink
    if (code.startsWith('CPU')) return [132, 152, 172]; // Platinum Steel
    if (code.startsWith('IPK')) return [242, 182, 44];  // HeartGold
    if (code.startsWith('IPG')) return [168, 184, 198]; // SoulSilver
    if (code.startsWith('IRA')) return [74, 78, 90];    // Black
    if (code.startsWith('IRE') || code.startsWith('IRD')) return [218, 224, 232]; // White

    // Deterministic fallback palette from ROM SHA-256 hash
    final seed = game.romHash.isNotEmpty ? game.romHash.codeUnits.fold(0, (a, b) => a + b) : game.title.hashCode;
    const palette = [
      [255, 138, 36], // Oarfish Orange
      [66, 165, 245], // Ocean Blue
      [102, 187, 106], // Leaf Green
      [239, 83, 80], // Crimson
      [171, 71, 188], // Violet
      [255, 202, 40], // Gold
    ];
    return palette[seed.abs() % palette.length];
  }

  void _setPixel(Uint8List buf, int w, int x, int y, int r, int g, int b, int a) {
    if (x < 0 || y < 0 || x >= _canvasSize || y >= _canvasSize) return;
    final off = (y * w + x) * 4;
    buf[off + 0] = r;
    buf[off + 1] = g;
    buf[off + 2] = b;
    buf[off + 3] = a;
  }

  void _blendPixel(Uint8List buf, int w, int x, int y, int r, int g, int b, int a) {
    if (x < 0 || y < 0 || x >= _canvasSize || y >= _canvasSize || a <= 0) return;
    final off = (y * w + x) * 4;
    if (a >= 255) {
      buf[off + 0] = r;
      buf[off + 1] = g;
      buf[off + 2] = b;
      buf[off + 3] = 255;
      return;
    }
    final alpha = a / 255.0;
    final inv = 1.0 - alpha;
    buf[off + 0] = (r * alpha + buf[off + 0] * inv).round().clamp(0, 255);
    buf[off + 1] = (g * alpha + buf[off + 1] * inv).round().clamp(0, 255);
    buf[off + 2] = (b * alpha + buf[off + 2] * inv).round().clamp(0, 255);
    buf[off + 3] = 255;
  }

  // Minimal compliant PNG encoder using dart:io zlib
  static Uint8List _encodeRgbaToPng(int width, int height, Uint8List rgba) {
    final rawScanlines = Uint8List(height * (1 + width * 4));
    for (int y = 0; y < height; y++) {
      final dstRow = y * (1 + width * 4);
      rawScanlines[dstRow] = 0; // Filter type 0 (None)
      rawScanlines.setRange(
        dstRow + 1,
        dstRow + 1 + width * 4,
        rgba,
        y * width * 4,
      );
    }

    final compressed = zlib.encode(rawScanlines);

    final out = BytesBuilder();
    // PNG signature
    out.add(const [137, 80, 78, 71, 13, 10, 26, 10]);

    // IHDR chunk
    final ihdr = ByteData(13)
      ..setUint32(0, width)
      ..setUint32(4, height)
      ..setUint8(8, 8) // bit depth
      ..setUint8(9, 6) // color type 6 = RGBA
      ..setUint8(10, 0)
      ..setUint8(11, 0)
      ..setUint8(12, 0);
    _writePngChunk(out, 'IHDR', ihdr.buffer.asUint8List());

    // IDAT chunk
    _writePngChunk(out, 'IDAT', compressed);

    // IEND chunk
    _writePngChunk(out, 'IEND', const []);

    return out.toBytes();
  }

  static void _writePngChunk(BytesBuilder out, String type, List<int> data) {
    final lenBytes = ByteData(4)..setUint32(0, data.length);
    out.add(lenBytes.buffer.asUint8List());

    final typeBytes = type.codeUnits;
    out.add(typeBytes);
    out.add(data);

    final crcInput = Uint8List(4 + data.length);
    crcInput.setRange(0, 4, typeBytes);
    if (data.isNotEmpty) {
      crcInput.setRange(4, 4 + data.length, data);
    }
    final crc = _crc32(crcInput);
    final crcBytes = ByteData(4)..setUint32(0, crc);
    out.add(crcBytes.buffer.asUint8List());
  }

  static final List<int> _crcTable = List<int>.generate(256, (n) {
    int c = n;
    for (int k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
    }
    return c;
  });

  static int _crc32(Uint8List bytes) {
    int c = 0xFFFFFFFF;
    for (final b in bytes) {
      c = _crcTable[(c ^ b) & 0xFF] ^ (c >>> 8);
    }
    return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }
}
