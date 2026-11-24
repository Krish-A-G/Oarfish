import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:pokemon/data/database/app_database.dart';
import 'package:pokemon/data/models/game.dart';
import 'package:pokemon/data/models/platform_type.dart';
import 'package:pokemon/data/storage/app_storage_manager.dart';
import 'package:pokemon/services/bios_service.dart';
import 'package:pokemon/services/save_manager_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory testDir;
  late AppStorageManager storage;
  late AppDatabase db;
  late BiosService biosService;
  late SaveManagerService saveManager;

  setUp(() async {
    testDir = await Directory.systemTemp.createTemp('pokevault_phase8_test_');
    SharedPreferences.setMockInitialValues({});
    storage = AppStorageManager();
    await storage.initialize(customBaseDir: testDir);

    db = AppDatabase();
    final testDb = await databaseFactoryFfi.openDatabase('${testDir.path}/test_pokevault.db');
    await db.initForTesting(testDb);

    biosService = BiosService();
    saveManager = SaveManagerService();
  });

  tearDown(() async {
    final database = await db.database;
    if (database.isOpen) {
      await database.close();
    }
    if (await testDir.exists()) {
      await testDir.delete(recursive: true);
    }
  });

  group('1. melonDS CRC-16 Calculation & Verification', () {
    test('Calculates bit-reversed CRC-16 (polynomial 0xa001)', () {
      final sample = Uint8List.fromList([0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39]); // "123456789"
      final crc0 = BiosService.melonCrc16(sample, 0, sample.length, init: 0x0000);
      final crcFfff = BiosService.melonCrc16(sample, 0, sample.length, init: 0xffff);

      expect(crc0, isNonZero);
      expect(crcFfff, isNonZero);
      expect(crc0, isNot(equals(crcFfff)));
    });
  });

  group('2. DS Lite Clean Firmware Synthesis & Structure', () {
    test('Synthesizes 128KB clean DS Lite firmware with valid Wi-Fi calibration', () {
      final fw = BiosService.generateCleanFirmware();

      // Exactly 131,072 bytes (128 KiB)
      expect(fw.length, equals(131072));

      final byteData = ByteData.sublistView(fw);

      // User Settings Pointer at 0x20: 0x1FE00 / 8 = 0x3FC0
      expect(byteData.getUint16(0x20, Endian.little), equals(0x3fc0));

      // Wi-Fi Configuration Block at 0x2A
      final configLen = byteData.getUint16(0x2c, Endian.little);
      expect(configLen, equals(0x0138)); // 312 bytes
      expect(fw[0x2e], equals(0x00));
      expect(fw[0x2f], equals(0x05)); // DS Lite Wi-Fi ID

      // Console MAC: Nintendo OUI 00:09:BF
      expect(fw[0x36], equals(0x00));
      expect(fw[0x37], equals(0x09));
      expect(fw[0x38], equals(0xbf));
      expect(fw[0x39], equals(0x12));
      expect(fw[0x3a], equals(0x34));
      expect(fw[0x3b], equals(0x56));

      // Channels mask: 0x3FFE (channels 1..13 enabled)
      expect(byteData.getUint16(0x3c, Endian.little), equals(0x3ffe));

      // RF Chip Type: 0x03 (DS Lite Type 3)
      expect(fw[0x40], equals(0x03));

      // Verify Wi-Fi CRC16 calculation matches stored CRC16
      final storedWifiCrc = byteData.getUint16(0x2a, Endian.little);
      final calcWifiCrc = BiosService.melonCrc16(fw, 0x2c, configLen, init: 0x0000);
      expect(storedWifiCrc, equals(calcWifiCrc));
    });

    test('Synthesizes valid USER0 and USER1 settings with matching CRCs', () {
      final fw = BiosService.generateCleanFirmware();
      final byteData = ByteData.sublistView(fw);

      // USER0 at 0x1FE00
      expect(fw[0x1fe00], equals(0x05)); // Version
      expect(fw[0x1fe01], equals(0x01)); // Color
      expect(fw[0x1fe50], equals(0x00)); // Language English
      expect(byteData.getUint16(0x1fe70, Endian.little), equals(0x0001)); // Counter

      final storedU0Crc = byteData.getUint16(0x1fe72, Endian.little);
      final calcU0Crc = BiosService.melonCrc16(fw, 0x1fe00, 0x70, init: 0xffff);
      expect(storedU0Crc, equals(calcU0Crc));

      // USER1 at 0x1FF00
      expect(fw[0x1ff00], equals(0x05)); // Version
      expect(fw[0x1ff01], equals(0x01)); // Color
      expect(fw[0x1ff50], equals(0x00)); // Language English
      expect(byteData.getUint16(0x1ff70, Endian.little), equals(0x0001)); // Counter

      final storedU1Crc = byteData.getUint16(0x1ff72, Endian.little);
      final calcU1Crc = BiosService.melonCrc16(fw, 0x1ff00, 0x70, init: 0xffff);
      expect(storedU1Crc, equals(calcU1Crc));
    });

    test('verifyFirmwareIntegrity passes for clean firmware and rejects corrupted buffer', () {
      final cleanFw = BiosService.generateCleanFirmware();
      final cleanResult = BiosService.verifyFirmwareIntegrity(cleanFw);
      expect(cleanResult.isValid, isTrue);
      expect(cleanResult.isWifiCrcValid, isTrue);
      expect(cleanResult.isUser0CrcValid, isTrue);
      expect(cleanResult.isUser1CrcValid, isTrue);
      expect(cleanResult.errorMessage, isNull);

      // Dummy 0xFF firmware (what melonDS generated when firmware was missing)
      final dummy0xFF = Uint8List(131072);
      dummy0xFF.fillRange(0, 131072, 0xff);
      final dummyResult = BiosService.verifyFirmwareIntegrity(dummy0xFF);
      expect(dummyResult.isValid, isFalse);
      expect(dummyResult.isWifiCrcValid, isFalse);
      expect(dummyResult.errorMessage, contains('Firmware CRC validation failed'));
    });
  });

  group('3. BiosService ensureDefaultFirmware Lifecycle', () {
    test('Automatically creates valid firmware.bin on initialization', () async {
      final fwFile = biosService.getBiosFile(BiosFileType.firmware);
      expect(await fwFile.exists(), isFalse);

      await biosService.initialize();

      expect(await fwFile.exists(), isTrue);
      expect(await fwFile.length(), equals(131072));
      expect(await biosService.isBiosPresent(BiosFileType.firmware), isTrue);

      final bytes = await fwFile.readAsBytes();
      final integrity = BiosService.verifyFirmwareIntegrity(bytes);
      expect(integrity.isValid, isTrue);
    });

    test('Preserves custom imported firmware and does not overwrite it', () async {
      await biosService.initialize();

      // Simulate user importing a 256KB official firmware dump
      final customDump = Uint8List(262144);
      customDump.fillRange(0, 262144, 0xAA);
      final customFile = File('${testDir.path}/custom_firmware.bin');
      await customFile.writeAsBytes(customDump);

      await biosService.importBiosFile(BiosFileType.firmware, customFile);

      final currentFw = biosService.getBiosFile(BiosFileType.firmware);
      expect(await currentFw.length(), equals(262144));

      // Re-running ensureDefaultFirmware must NOT overwrite the custom firmware
      await biosService.ensureDefaultFirmware();
      expect(await currentFw.length(), equals(262144));
    });
  });

  group('4. Save Data Safety & Preservation with Firmware Synthesis', () {
    test('Firmware synthesis does not touch or corrupt existing save files', () async {
      final game = Game(
        id: 'storm_silver_slot_test',
        title: 'Pokemon Storm Silver',
        romPath: '${testDir.path}/storm_silver.nds',
        platform: PlatformType.nds,
        romHash: 'test_hash_storm_silver',
        fileSize: 1048576,
        createdAt: DateTime.now(),
      );
      await db.insertGame(game);

      // Create a 512KB mock save file (524,288 bytes)
      final originalSaveBytes = Uint8List(524288);
      for (int i = 0; i < 524288; i++) {
        originalSaveBytes[i] = (i ^ 0x5a) & 0xff;
      }
      final sourceSave = File('${testDir.path}/imported_storm_silver.sav');
      await sourceSave.writeAsBytes(originalSaveBytes);

      // Import into Slot 1
      await saveManager.importSaveIntoSlot(
        gameId: game.id,
        slotNumber: 1,
        sourceSaveFile: sourceSave,
        platform: PlatformType.nds,
      );

      final slot = await db.getSaveSlot(game.id, 1);
      expect(slot, isNotNull);
      final slotSaveFile = File(slot!.batterySavePath);
      expect(await slotSaveFile.exists(), isTrue);
      expect(await slotSaveFile.length(), equals(524288));

      // Initialize BiosService and ensure firmware is synthesized
      await biosService.initialize();

      // Verify the slot save was completely untouched
      final afterFwSaveBytes = await slotSaveFile.readAsBytes();
      expect(afterFwSaveBytes.length, equals(524288));
      expect(afterFwSaveBytes, equals(originalSaveBytes));
    });
  });
}
