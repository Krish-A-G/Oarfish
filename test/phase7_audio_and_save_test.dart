import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:pokemon/data/database/app_database.dart';
import 'package:pokemon/data/models/game.dart';
import 'package:pokemon/data/models/platform_type.dart';
import 'package:pokemon/data/storage/app_storage_manager.dart';
import 'package:pokemon/features/emulator/emulator_adapter_impl.dart';
import 'package:pokemon/services/emulator_service.dart';
import 'package:pokemon/services/save_manager_service.dart';
import 'package:pokemon/services/save_slot_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory testDir;
  late AppStorageManager storage;
  late AppDatabase db;
  late SaveManagerService saveManager;
  late EmulatorService emulatorService;

  setUp(() async {
    testDir = await Directory.systemTemp.createTemp('pokevault_phase7_test_');
    SharedPreferences.setMockInitialValues({});
    storage = AppStorageManager();
    await storage.initialize(customBaseDir: testDir);

    db = AppDatabase();
    final testDb = await databaseFactoryFfi.openDatabase('${testDir.path}/test_pokevault.db');
    await db.initForTesting(testDb);

    saveManager = SaveManagerService();
    emulatorService = EmulatorService();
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

  group('1. DeSmuME / Lemuroid .dsv & .sav Save Validation', () {
    test('Validates standard 512KB NDS save (524,288 bytes)', () async {
      final saveFile = File('${testDir.path}/clean_pokemon.sav');
      await saveFile.writeAsBytes(Uint8List(524288));

      final result = await saveManager.validateSaveFile(saveFile, PlatformType.nds);
      expect(result.isValid, isTrue);
      expect(result.byteLength, equals(524288));
    });

    test('Validates DeSmuME/Lemuroid .dsv save with 32-byte footer (524,320 bytes)', () async {
      final dsvFile = File('${testDir.path}/storm_silver.dsv');
      await dsvFile.writeAsBytes(Uint8List(524320));

      final result = await saveManager.validateSaveFile(dsvFile, PlatformType.nds);
      expect(result.isValid, isTrue);
      expect(result.byteLength, equals(524320));
    });

    test('Rejects arbitrary non-standard corrupted file sizes for NDS', () async {
      final badFile = File('${testDir.path}/corrupt.sav');
      await badFile.writeAsBytes(Uint8List(12345));

      final result = await saveManager.validateSaveFile(badFile, PlatformType.nds);
      expect(result.isValid, isFalse);
      expect(result.errorMessage, contains('Unrecognized NDS save size'));
    });
  });

  group('2. DeSmuME Footer Detection and Stripping', () {
    test('Detects DeSmuME footer by byte pattern and size', () {
      final raw512k = Uint8List(524288);
      expect(saveManager.hasDesmumeFooter(raw512k), isFalse);

      final dsv512kPlus32 = Uint8List(524320);
      expect(saveManager.hasDesmumeFooter(dsv512kPlus32), isTrue);

      // Custom buffer ending with |-DESMUME SAVE-|
      final customFooter = Uint8List(100);
      const magic = [0x7C, 0x2D, 0x44, 0x45, 0x53, 0x4D, 0x55, 0x4D, 0x45, 0x20, 0x53, 0x41, 0x56, 0x45, 0x2D, 0x7C];
      for (int i = 0; i < magic.length; i++) {
        customFooter[customFooter.length - magic.length + i] = magic[i];
      }
      expect(saveManager.hasDesmumeFooter(customFooter), isTrue);
    });

    test('importSaveIntoSlot strips 32-byte footer yielding exact 524,288-byte clean raw save', () async {
      final game = Game(
        id: 'storm_silver_test',
        title: 'Pokemon Storm Silver',
        romPath: '${testDir.path}/storm_silver.nds',
        platform: PlatformType.nds,
        romHash: 'test_hash_nds_123',
        fileSize: 1048576,
        createdAt: DateTime.now(),
      );
      await db.insertGame(game);

      // Create a 524,320-byte simulated Lemuroid .dsv save
      // Fill payload with distinct marker bytes (0xAA) and footer with 0xBB
      final dsvBytes = Uint8List(524320);
      dsvBytes.fillRange(0, 524288, 0xAA);
      dsvBytes.fillRange(524288, 524320, 0xBB);

      // Put ASCII |-DESMUME SAVE-| in last 16 bytes
      const magic = [0x7C, 0x2D, 0x44, 0x45, 0x53, 0x4D, 0x55, 0x4D, 0x45, 0x20, 0x53, 0x41, 0x56, 0x45, 0x2D, 0x7C];
      for (int i = 0; i < magic.length; i++) {
        dsvBytes[dsvBytes.length - magic.length + i] = magic[i];
      }

      final sourceFile = File('${testDir.path}/input.dsv');
      await sourceFile.writeAsBytes(dsvBytes);

      // Import into Slot 1
      final imported = await saveManager.importSaveIntoSlot(
        gameId: game.id,
        slotNumber: 1,
        sourceSaveFile: sourceFile,
        platform: PlatformType.nds,
      );
      expect(imported, isTrue);

      final slot1 = await db.getSaveSlot(game.id, 1);
      expect(slot1, isNotNull);
      expect(slot1!.isOccupied, isTrue);

      final slot1File = File(slot1.batterySavePath);
      expect(await slot1File.exists(), isTrue);

      // CRITICAL CHECK: exact 524,288 bytes (stripped footer)
      final importedBytes = await slot1File.readAsBytes();
      expect(importedBytes.length, equals(524288));
      expect(importedBytes.first, equals(0xAA));
      expect(importedBytes.last, equals(0xAA));

      // Create Instance 2 explicitly (1-instance default in V2) and ensure it stays untouched
      final slot2 = await SaveSlotService().addInstance(game);
      expect(slot2.isOccupied, isFalse);
      expect(await File(slot2.batterySavePath).exists(), isFalse);
    });
  });

  group('3. Save Preservation: No Zero-Byte Overwrites', () {
    test('saveBattery does NOT destroy existing save files with blank zeroes', () async {
      final savePath = '${testDir.path}/existing_game.sav';
      final existingFile = File(savePath);

      // Pre-fill with user progress (0x42)
      final originalData = Uint8List(524288);
      originalData.fillRange(0, 524288, 0x42);
      await existingFile.writeAsBytes(originalData);

      final adapter = PokeVaultCoreAdapter(platform: PlatformType.nds);
      // In headless test mode, saveBattery will not overwrite an existing file
      final saveResult = await adapter.saveBattery(savePath);
      expect(saveResult, isTrue);

      final readBack = await existingFile.readAsBytes();
      expect(readBack.length, equals(524288));
      expect(readBack.every((b) => b == 0x42), isTrue,
          reason: 'User save progress was corrupted or overwritten with zeroes!');
    });
  });

  group('4. Audio Controls', () {
    test('EmulatorService audio mute state toggles reliably', () {
      expect(emulatorService.isMuted, isFalse);
      emulatorService.toggleMute();
      expect(emulatorService.isMuted, isTrue);
      emulatorService.toggleMute();
      expect(emulatorService.isMuted, isFalse);
    });
  });
}
