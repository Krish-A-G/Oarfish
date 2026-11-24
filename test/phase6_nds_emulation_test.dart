import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:pokemon/data/models/platform_type.dart';
import 'package:pokemon/data/storage/app_storage_manager.dart';
import 'package:pokemon/features/emulator/emulator_adapter_impl.dart';
import 'package:pokemon/services/bios_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory testDir;
  late AppStorageManager storage;
  late BiosService biosService;

  setUp(() async {
    testDir = await Directory.systemTemp.createTemp('pokevault_nds_test_');
    SharedPreferences.setMockInitialValues({});
    storage = AppStorageManager();
    await storage.initialize(customBaseDir: testDir);

    biosService = BiosService();
    await biosService.initialize();
  });

  tearDown(() async {
    if (await testDir.exists()) {
      await testDir.delete(recursive: true);
    }
  });

  group('1. melonDS BIOS & Firmware Verification', () {
    test('Direct Boot is enabled by default and can be toggled', () async {
      expect(await biosService.isDirectBootEnabled(), isTrue);

      await biosService.setDirectBootEnabled(false);
      expect(await biosService.isDirectBootEnabled(), isFalse);

      await biosService.setDirectBootEnabled(true);
      expect(await biosService.isDirectBootEnabled(), isTrue);
    });

    test('Validates bios7.bin strictly against 16,384 bytes', () async {
      final validFile = File('${testDir.path}/bios7_valid.bin');
      await validFile.writeAsBytes(Uint8List(16384));

      final invalidFile = File('${testDir.path}/bios7_bad.bin');
      await invalidFile.writeAsBytes(Uint8List(8192));

      final validRes = await biosService.validateFile(validFile, BiosFileType.bios7);
      expect(validRes.isValid, isTrue);
      expect(validRes.fileSizeBytes, equals(16384));

      final invalidRes = await biosService.validateFile(invalidFile, BiosFileType.bios7);
      expect(invalidRes.isValid, isFalse);
      expect(invalidRes.errorMessage, contains('Invalid file size'));
    });

    test('Validates bios9.bin strictly against 4,096 bytes', () async {
      final validFile = File('${testDir.path}/bios9_valid.bin');
      await validFile.writeAsBytes(Uint8List(4096));

      final invalidFile = File('${testDir.path}/bios9_bad.bin');
      await invalidFile.writeAsBytes(Uint8List(2048));

      final validRes = await biosService.validateFile(validFile, BiosFileType.bios9);
      expect(validRes.isValid, isTrue);
      expect(validRes.fileSizeBytes, equals(4096));

      final invalidRes = await biosService.validateFile(invalidFile, BiosFileType.bios9);
      expect(invalidRes.isValid, isFalse);
      expect(invalidRes.errorMessage, contains('Invalid file size'));
    });

    test('Validates firmware.bin against 128KB, 256KB, or 512KB dumps', () async {
      final validFile256k = File('${testDir.path}/firmware_256.bin');
      await validFile256k.writeAsBytes(Uint8List(262144));

      final validRes = await biosService.validateFile(validFile256k, BiosFileType.firmware);
      expect(validRes.isValid, isTrue);
      expect(validRes.fileSizeBytes, equals(262144));

      final invalidFile = File('${testDir.path}/firmware_bad.bin');
      await invalidFile.writeAsBytes(Uint8List(100000));
      final invalidRes = await biosService.validateFile(invalidFile, BiosFileType.firmware);
      expect(invalidRes.isValid, isFalse);
    });

    test('Imports and deletes BIOS files in isolated directory', () async {
      final dummyArm7 = File('${testDir.path}/temp_arm7.bin');
      await dummyArm7.writeAsBytes(Uint8List(16384));

      expect(await biosService.isBiosPresent(BiosFileType.bios7), isFalse);

      await biosService.importBiosFile(BiosFileType.bios7, dummyArm7);
      expect(await biosService.isBiosPresent(BiosFileType.bios7), isTrue);

      await biosService.deleteBiosFile(BiosFileType.bios7);
      expect(await biosService.isBiosPresent(BiosFileType.bios7), isFalse);
    });
  });

  group('2. melonDS Core Adapter & Nintendo DS Architecture', () {
    test('Nintendo DS adapter initializes with melonds_libretro core identifier', () {
      final core = PokeVaultCoreAdapter(platform: PlatformType.nds);
      expect(core.coreIdentifier, equals('melonds_libretro'));
      expect(core.platform, equals(PlatformType.nds));
    });

    test('Nintendo DS generates 512KB Flash battery save fallback', () async {
      final core = PokeVaultCoreAdapter(platform: PlatformType.nds);
      final saveFile = File('${testDir.path}/SoulSilver.sav');

      await core.saveBattery(saveFile.path);

      expect(await saveFile.exists(), isTrue);
      expect(await saveFile.length(), equals(524288)); // Exactly 512 KB
    });

    test('GBA generates 128KB Flash battery save fallback', () async {
      final core = PokeVaultCoreAdapter(platform: PlatformType.gba);
      final saveFile = File('${testDir.path}/Emerald.sav');

      await core.saveBattery(saveFile.path);

      expect(await saveFile.exists(), isTrue);
      expect(await saveFile.length(), equals(131072)); // Exactly 128 KB
    });

    test('Touch coordinates and button input propagate accurately', () {
      final core = PokeVaultCoreAdapter(platform: PlatformType.nds);

      // Verify touch does not throw
      core.setTouch(128, 96, true);
      core.setTouch(0, 0, false);

      // Verify NDS X and Y buttons
      core.setInputKeys(EmulatorKeys.x | EmulatorKeys.y);
      expect(core.currentKeyMask & EmulatorKeys.x, isNot(0));
      expect(core.currentKeyMask & EmulatorKeys.y, isNot(0));
    });
  });
}
