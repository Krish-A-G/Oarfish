import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import '../data/storage/app_storage_manager.dart';

enum BiosFileType {
  bios7,
  bios9,
  firmware;

  String get fileName {
    switch (this) {
      case BiosFileType.bios7:
        return 'bios7.bin';
      case BiosFileType.bios9:
        return 'bios9.bin';
      case BiosFileType.firmware:
        return 'firmware.bin';
    }
  }

  String get displayName {
    switch (this) {
      case BiosFileType.bios7:
        return 'ARM7 BIOS (bios7.bin)';
      case BiosFileType.bios9:
        return 'ARM9 BIOS (bios9.bin)';
      case BiosFileType.firmware:
        return 'Nintendo DS Firmware (firmware.bin)';
    }
  }

  int get expectedSize {
    switch (this) {
      case BiosFileType.bios7:
        return 16384; // Exactly 16 KB
      case BiosFileType.bios9:
        return 4096; // Exactly 4 KB
      case BiosFileType.firmware:
        return 262144; // Standard 256 KB (or 128KB/512KB)
    }
  }

  List<int> get validSizes {
    switch (this) {
      case BiosFileType.bios7:
        return const [16384];
      case BiosFileType.bios9:
        return const [4096];
      case BiosFileType.firmware:
        return const [131072, 262144, 524288];
    }
  }
}

class BiosValidationResult {
  final bool isValid;
  final String? errorMessage;
  final int fileSizeBytes;

  const BiosValidationResult({
    required this.isValid,
    this.errorMessage,
    required this.fileSizeBytes,
  });
}

class FirmwareIntegrityResult {
  final bool isValid;
  final bool isWifiCrcValid;
  final bool isUser0CrcValid;
  final bool isUser1CrcValid;
  final int storedWifiCrc;
  final int calculatedWifiCrc;
  final int storedUser0Crc;
  final int calculatedUser0Crc;
  final int storedUser1Crc;
  final int calculatedUser1Crc;
  final String? errorMessage;

  const FirmwareIntegrityResult({
    required this.isValid,
    required this.isWifiCrcValid,
    required this.isUser0CrcValid,
    required this.isUser1CrcValid,
    required this.storedWifiCrc,
    required this.calculatedWifiCrc,
    required this.storedUser0Crc,
    required this.calculatedUser0Crc,
    required this.storedUser1Crc,
    required this.calculatedUser1Crc,
    this.errorMessage,
  });
}

class BiosService {
  static final BiosService _instance = BiosService._internal();
  factory BiosService() => _instance;
  BiosService._internal();

  final AppStorageManager _storage = AppStorageManager();
  static const String _prefDirectBoot = 'melonds_direct_boot_enabled';

  Directory get biosDirectory =>
      Directory(p.join(_storage.baseDirectory.path, 'bios'));

  Future<void> initialize() async {
    if (!await biosDirectory.exists()) {
      await biosDirectory.create(recursive: true);
    }
    await ensureDefaultFirmware();
  }

  File getBiosFile(BiosFileType type) =>
      File(p.join(biosDirectory.path, type.fileName));

  Future<bool> isDirectBootEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_prefDirectBoot) ?? true; // Default: direct boot is enabled
  }

  Future<void> setDirectBootEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefDirectBoot, enabled);
  }

  Future<BiosValidationResult> validateFile(File file, BiosFileType type) async {
    if (!await file.exists()) {
      return const BiosValidationResult(
        isValid: false,
        errorMessage: 'File does not exist on disk.',
        fileSizeBytes: 0,
      );
    }

    final length = await file.length();
    if (!type.validSizes.contains(length)) {
      return BiosValidationResult(
        isValid: false,
        errorMessage:
            'Invalid file size ($length bytes). Expected ${type.validSizes.join(" or ")} bytes.',
        fileSizeBytes: length,
      );
    }

    return BiosValidationResult(
      isValid: true,
      fileSizeBytes: length,
    );
  }

  Future<bool> importBiosFile(BiosFileType type, File sourceFile) async {
    await initialize();
    final validation = await validateFile(sourceFile, type);
    if (!validation.isValid) {
      throw ArgumentError(validation.errorMessage ?? 'Invalid BIOS file');
    }

    final targetFile = getBiosFile(type);
    await _storage.atomicCopyFile(sourceFile, targetFile);
    return true;
  }

  Future<bool> isBiosPresent(BiosFileType type) async {
    final file = getBiosFile(type);
    if (!await file.exists()) return false;
    final length = await file.length();
    return type.validSizes.contains(length);
  }

  Future<bool> hasAllFirmwareFiles() async {
    return await isBiosPresent(BiosFileType.bios7) &&
        await isBiosPresent(BiosFileType.bios9) &&
        await isBiosPresent(BiosFileType.firmware);
  }

  Future<void> deleteBiosFile(BiosFileType type) async {
    final file = getBiosFile(type);
    await _storage.safeDeleteFile(file);
  }

  // ---------------------------------------------------------------------------
  // Firmware Synthesis & CRC-16 Verification (Clean DS Lite 128KB Firmware)
  // ---------------------------------------------------------------------------

  /// Calculates CRC-16 using polynomial 0xa001 (bit-reversed standard 0x8005)
  /// as implemented by melonDS.
  static int melonCrc16(List<int> data, int offset, int length, {int init = 0}) {
    int crc = init & 0xffff;
    for (int i = 0; i < length; i++) {
      crc ^= data[offset + i];
      for (int bit = 0; bit < 8; bit++) {
        if ((crc & 1) != 0) {
          crc = ((crc >> 1) ^ 0xa001) & 0xffff;
        } else {
          crc = (crc >> 1) & 0xffff;
        }
      }
    }
    return crc & 0xffff;
  }

  /// Synthesizes a clean 128KB DS Lite firmware image with valid Wi-Fi calibration
  /// and user settings blocks.
  static Uint8List generateCleanFirmware() {
    const int fwSize = 131072; // 128 KiB clean DS Lite firmware
    final fw = Uint8List(fwSize);
    fw.fillRange(0, fwSize, 0xff);

    final byteData = ByteData.sublistView(fw);

    // 1. User settings pointer at 0x20: 0x1FE00 / 8 = 0x3FC0
    byteData.setUint16(0x20, 0x3fc0, Endian.little);

    // 2. Wi-Fi Configuration Block at 0x2A
    const int configLen = 0x0138; // 312 bytes (covers 0x2C to 0x163)
    byteData.setUint16(0x2c, configLen, Endian.little);
    fw[0x2e] = 0x00;
    fw[0x2f] = 0x05; // DS Lite Wi-Fi ID

    // Console MAC Address: 00:09:BF:12:34:56 (Nintendo OUI 00:09:BF)
    fw[0x36] = 0x00;
    fw[0x37] = 0x09;
    fw[0x38] = 0xbf;
    fw[0x39] = 0x12;
    fw[0x3a] = 0x34;
    fw[0x3b] = 0x56;

    // Enabled Channels: 1..13 (0x3FFE)
    byteData.setUint16(0x3c, 0x3ffe, Endian.little);
    byteData.setUint16(0x3e, 0xffff, Endian.little);

    // RF Chip Type: 0x03 (DS Lite Type 3)
    fw[0x40] = 0x03;
    fw[0x41] = 0x01;

    // BB / RF Calibration parameters for channels 1..14
    for (int ch = 0; ch < 14; ch++) {
      final offset = 0x42 + ch * 4;
      if (offset + 4 <= 0x164) {
        fw[offset + 0] = 0x05;
        fw[offset + 1] = 0x1b;
        fw[offset + 2] = 0x2c;
        fw[offset + 3] = 0x00;
      }
    }

    // Calculate Wi-Fi CRC16 over 0x2C .. 0x2C + configLen, init = 0x0000
    final wifiCrc = melonCrc16(fw, 0x2c, configLen, init: 0x0000);
    byteData.setUint16(0x2a, wifiCrc, Endian.little);

    // 3. User Settings Blocks (USER0 at 0x1FE00, USER1 at 0x1FF00)
    const userOffsets = [0x1fe00, 0x1ff00];
    const nickname = 'Oarfish';
    final nameUnits = nickname.codeUnits;

    for (final base in userOffsets) {
      fw.fillRange(base, base + 0x70, 0x00);
      fw[base + 0x00] = 0x05; // Version (DS Lite)
      fw[base + 0x01] = 0x01; // Color: Blue
      fw[base + 0x02] = 0x01; // Birth month: 1
      fw[base + 0x03] = 0x01; // Birth day: 1

      // Nickname UTF-16LE at 0x04
      for (int i = 0; i < nameUnits.length && i < 10; i++) {
        byteData.setUint16(base + 0x04 + (i * 2), nameUnits[i], Endian.little);
      }
      fw[base + 0x18] = nameUnits.length;

      // Message UTF-16LE at 0x1A
      for (int i = 0; i < nameUnits.length && i < 26; i++) {
        byteData.setUint16(base + 0x1a + (i * 2), nameUnits[i], Endian.little);
      }
      fw[base + 0x4e] = nameUnits.length;

      fw[base + 0x50] = 0x00; // Language: English (0)
      fw[base + 0x51] = 0x00; // Flags

      // Touch Calibration defaults
      byteData.setUint16(base + 0x58, 0x0000, Endian.little);
      byteData.setUint16(base + 0x5a, 0x0000, Endian.little);
      byteData.setUint16(base + 0x5c, 0x0fff, Endian.little);
      byteData.setUint16(base + 0x5e, 0x0fff, Endian.little);

      // Update counter at base + 0x70: 0x0001
      byteData.setUint16(base + 0x70, 0x0001, Endian.little);

      // User Settings CRC16 over 112 bytes (base .. base + 0x70), init = 0xFFFF
      final userCrc = melonCrc16(fw, base, 0x70, init: 0xffff);
      byteData.setUint16(base + 0x72, userCrc, Endian.little);
    }

    return fw;
  }

  /// Ensures that a valid 128KB clean DS Lite firmware exists in [biosDirectory].
  /// If [firmware.bin] is missing or corrupted (< 128KB), synthesizes a clean DS Lite firmware.
  Future<File> ensureDefaultFirmware() async {
    final file = getBiosFile(BiosFileType.firmware);
    if (await file.exists() && (await file.length()) >= 131072) {
      return file;
    }
    final cleanFwBytes = generateCleanFirmware();
    await _storage.atomicWriteBytes(file, cleanFwBytes);
    return file;
  }

  /// Validates the internal Wi-Fi and user settings CRC-16s of a firmware binary.
  static FirmwareIntegrityResult verifyFirmwareIntegrity(Uint8List fwBytes) {
    if (fwBytes.length < 131072) {
      return const FirmwareIntegrityResult(
        isValid: false,
        isWifiCrcValid: false,
        isUser0CrcValid: false,
        isUser1CrcValid: false,
        storedWifiCrc: 0,
        calculatedWifiCrc: 0,
        storedUser0Crc: 0,
        calculatedUser0Crc: 0,
        storedUser1Crc: 0,
        calculatedUser1Crc: 0,
        errorMessage: 'Firmware binary is smaller than 128 KB',
      );
    }

    final byteData = ByteData.sublistView(fwBytes);

    // Wi-Fi Check
    final int configLen = byteData.getUint16(0x2c, Endian.little);
    final int storedWifiCrc = byteData.getUint16(0x2a, Endian.little);
    final int calcWifiCrc = melonCrc16(fwBytes, 0x2c, configLen, init: 0x0000);
    final bool wifiOk = (storedWifiCrc == calcWifiCrc);

    // USER0 Check
    final int storedU0Crc = byteData.getUint16(0x1fe72, Endian.little);
    final int calcU0Crc = melonCrc16(fwBytes, 0x1fe00, 0x70, init: 0xffff);
    final bool u0Ok = (storedU0Crc == calcU0Crc);

    // USER1 Check
    final int storedU1Crc = byteData.getUint16(0x1ff72, Endian.little);
    final int calcU1Crc = melonCrc16(fwBytes, 0x1ff00, 0x70, init: 0xffff);
    final bool u1Ok = (storedU1Crc == calcU1Crc);

    final bool allOk = wifiOk && u0Ok && u1Ok;

    return FirmwareIntegrityResult(
      isValid: allOk,
      isWifiCrcValid: wifiOk,
      isUser0CrcValid: u0Ok,
      isUser1CrcValid: u1Ok,
      storedWifiCrc: storedWifiCrc,
      calculatedWifiCrc: calcWifiCrc,
      storedUser0Crc: storedU0Crc,
      calculatedUser0Crc: calcU0Crc,
      storedUser1Crc: storedU1Crc,
      calculatedUser1Crc: calcU1Crc,
      errorMessage: allOk ? null : 'Firmware CRC validation failed (Wi-Fi: $wifiOk, USER0: $u0Ok, USER1: $u1Ok)',
    );
  }
}
