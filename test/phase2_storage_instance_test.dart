import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:pokemon/core/constants/app_constants.dart';
import 'package:pokemon/data/database/app_database.dart';
import 'package:pokemon/data/models/platform_type.dart';
import 'package:pokemon/data/models/save_backup.dart';
import 'package:pokemon/data/storage/app_storage_manager.dart';
import 'package:pokemon/services/backup_service.dart';
import 'package:pokemon/services/rom_import_service.dart';
import 'package:pokemon/services/save_manager_service.dart';
import 'package:pokemon/services/save_slot_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory testDir;
  late AppStorageManager storage;
  late AppDatabase db;
  late SaveManagerService saveManager;
  late BackupService backupService;
  late SaveSlotService slotService;
  late RomImportService importService;

  setUp(() async {
    testDir = await Directory.systemTemp.createTemp('pokevault_test_');
    storage = AppStorageManager();
    await storage.initialize(customBaseDir: testDir);

    db = AppDatabase();
    final testDb = await databaseFactoryFfi.openDatabase('${testDir.path}/test_pokevault.db');
    await db.initForTesting(testDb);

    saveManager = SaveManagerService();
    backupService = BackupService();
    slotService = SaveSlotService();
    importService = RomImportService();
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

  group('1. Architecture & 1-Instance Seeding Tests', () {
    test('Every newly added game initially receives 1 save instance and can add dynamically', () async {
      final fakeGba = File('${testDir.path}/Emerald.gba');
      final dummyGbaHeader = Uint8List(512);
      const title = 'POKEMON EMER';
      dummyGbaHeader.setRange(0xA0, 0xA0 + title.length, ascii.encode(title));
      dummyGbaHeader.setRange(0xAC, 0xB0, ascii.encode('BPEE'));
      await fakeGba.writeAsBytes(dummyGbaHeader);

      final game = await importService.importRom(fakeGba);
      expect(game.title, equals('Pokémon Emerald (USA)'));
      expect(game.platform, equals(PlatformType.gba));

      final initialSlots = await slotService.getSlotsForGame(game.id);
      expect(initialSlots.length, equals(1));
      expect(initialSlots.first.slotNumber, equals(1));
      expect(initialSlots.first.isOccupied, isFalse);
      expect(initialSlots.first.playtimeSeconds, equals(0));
      expect(initialSlots.first.gameId, equals(game.id));

      // Can dynamically add instances 2, 3, 4 without cap
      await slotService.addInstance(game);
      await slotService.addInstance(game);
      await slotService.addInstance(game);
      final slots = await slotService.getSlotsForGame(game.id);
      expect(slots.map((s) => s.slotNumber).toList(), equals([1, 2, 3, 4]));
    });

    test('All 4 slots per game have isolated, distinct file paths', () async {
      final fakeGba = File('${testDir.path}/FireRed.gba');
      final dummyHeader = Uint8List(512);
      dummyHeader.setRange(0xA0, 0xA0 + 12, ascii.encode('POKEMON FIRE'));
      dummyHeader.setRange(0xAC, 0xB0, ascii.encode('BPRE'));
      await fakeGba.writeAsBytes(dummyHeader);
      final game = await importService.importRom(fakeGba);

      final savePaths = <String>{};
      final backupDirs = <String>{};

      for (int i = 1; i <= 4; i++) {
        final saveFile = storage.getSaveSlotFile(game.id, i).path;
        final backupDir = storage.getSaveSlotBackupDirectory(game.id, i).path;

        expect(savePaths.contains(saveFile), isFalse);
        expect(backupDirs.contains(backupDir), isFalse);

        savePaths.add(saveFile);
        backupDirs.add(backupDir);
      }

      expect(savePaths.length, equals(4));
      expect(backupDirs.length, equals(4));
    });
  });

  group('2. Save Format Validation Tests', () {
    test('Validates GBA save sizes strictly (128 KB)', () async {
      final validGbaFile = File('${testDir.path}/valid_gba.sav');
      await validGbaFile.writeAsBytes(Uint8List(AppConstants.gbaPokemonSaveSize));

      final resValid = await saveManager.validateSaveFile(validGbaFile, PlatformType.gba);
      expect(resValid.isValid, isTrue);
      expect(resValid.byteLength, equals(131072));

      final invalidGbaFile = File('${testDir.path}/invalid_gba.sav');
      await invalidGbaFile.writeAsBytes(Uint8List(12345));
      final resInvalid = await saveManager.validateSaveFile(invalidGbaFile, PlatformType.gba);
      expect(resInvalid.isValid, isFalse);
      expect(resInvalid.errorMessage, contains('Invalid GBA save size'));
    });

    test('Validates NDS save sizes strictly (512 KB)', () async {
      final validNdsFile = File('${testDir.path}/valid_nds.sav');
      await validNdsFile.writeAsBytes(Uint8List(AppConstants.ndsPokemonSaveSize));

      final resValid = await saveManager.validateSaveFile(validNdsFile, PlatformType.nds);
      expect(resValid.isValid, isTrue);
      expect(resValid.byteLength, equals(524288));
    });
  });

  group('3. Atomic Writing & Rolling Backups', () {
    test('Atomic write creates file and verifies data integrity', () async {
      final target = File('${testDir.path}/atomic_test.bin');
      final data = Uint8List.fromList([1, 2, 3, 4, 5, 42, 99]);
      await storage.atomicWriteBytes(target, data);

      expect(await target.exists(), isTrue);
      expect(await target.readAsBytes(), equals(data));
      final hash = await storage.computeSha256(target);
      expect(hash.length, equals(64));
    });

    test('Enforces rolling backup policy of max 5 backups per slot', () async {
      final fakeGba = File('${testDir.path}/Ruby.gba');
      final dummy = Uint8List(512);
      dummy.setRange(0xA0, 0xA0 + 12, ascii.encode('POKEMON RUBY'));
      dummy.setRange(0xAC, 0xB0, ascii.encode('AXVE'));
      await fakeGba.writeAsBytes(dummy);
      final game = await importService.importRom(fakeGba);

      final slot = await db.getSaveSlot(game.id, 1);
      final saveFile = File(slot!.batterySavePath);

      // Create 7 backups with differing content to avoid duplicate hash skip
      for (int i = 0; i < 7; i++) {
        await storage.atomicWriteBytes(saveFile, Uint8List.fromList([10, 20, 30, i]));
        await backupService.createBackup(
          slotId: slot.id,
          backupType: BackupType.autosave,
        );
      }

      final backups = await db.getBackupsForSlot(slot.id);
      expect(backups.length, equals(AppConstants.maxBackupsPerInstance)); // Max 5
    });
  });

  group('4. Save Slot Lifecycle & Independence Tests', () {
    test('Option A: Start New Game initializes clean instance without touching others', () async {
      final fakeGba = File('${testDir.path}/Sapphire.gba');
      final dummy = Uint8List(512);
      dummy.setRange(0xA0, 0xA0 + 12, ascii.encode('POKEMON SAPP'));
      dummy.setRange(0xAC, 0xB0, ascii.encode('AXPE'));
      await fakeGba.writeAsBytes(dummy);
      final game = await importService.importRom(fakeGba);

      await slotService.addInstance(game);
      final slot1 = await slotService.startNewGame(game: game, slotNumber: 1);
      expect(slot1.isOccupied, isFalse);
      expect(slot1.playtimeSeconds, equals(0));

      final slot2 = await db.getSaveSlot(game.id, 2);
      expect(slot2!.isOccupied, isFalse);
    });

    test('Option B: Import Existing Save validates and populates dynamic instance', () async {
      final fakeGba = File('${testDir.path}/LeafGreen.gba');
      final dummy = Uint8List(512);
      dummy.setRange(0xA0, 0xA0 + 12, ascii.encode('POKEMON LEAF'));
      dummy.setRange(0xAC, 0xB0, ascii.encode('BPGE'));
      await fakeGba.writeAsBytes(dummy);
      final game = await importService.importRom(fakeGba);

      await slotService.addInstance(game);
      await slotService.addInstance(game);

      final extSave = File('${testDir.path}/existing.sav');
      final dummySave = Uint8List(131072);
      dummySave[0] = 0x55;
      await extSave.writeAsBytes(dummySave);

      final slot3 = await slotService.importSave(game: game, slotNumber: 3, saveFile: extSave);
      expect(slot3.isOccupied, isTrue);

      final fileOnDisk = File(slot3.batterySavePath);
      expect(await fileOnDisk.exists(), isTrue);
      expect((await fileOnDisk.readAsBytes())[0], equals(0x55));
    });

    test('Multiple instances maintain strictly independent progress and playtime', () async {
      final fakeGba = File('${testDir.path}/Emerald_indep.gba');
      final dummy = Uint8List(512);
      dummy.setRange(0xA0, 0xA0 + 12, ascii.encode('POKEMON EMER'));
      dummy.setRange(0xAC, 0xB0, ascii.encode('BPEE'));
      await fakeGba.writeAsBytes(dummy);
      final game = await importService.importRom(fakeGba);

      await slotService.addInstance(game);
      await slotService.startNewGame(game: game, slotNumber: 1);
      await slotService.startNewGame(game: game, slotNumber: 2);

      // Record 1 hour on Slot 1
      await slotService.recordPlaytime(gameId: game.id, slotNumber: 1, additionalSeconds: 3600);

      final slot1 = await db.getSaveSlot(game.id, 1);
      final slot2 = await db.getSaveSlot(game.id, 2);

      expect(slot1!.playtimeSeconds, equals(3600));
      expect(slot1.formattedPlaytime, equals('1h 00m'));
      expect(slot2!.playtimeSeconds, equals(0));
      expect(slot2.formattedPlaytime, equals('0m 00s'));
    });

    test('Resetting a slot preserves safety backup and resets playtime', () async {
      final fakeGba = File('${testDir.path}/ResetTest.gba');
      final dummy = Uint8List(512);
      dummy.setRange(0xA0, 0xA0 + 12, ascii.encode('POKEMON EMER'));
      dummy.setRange(0xAC, 0xB0, ascii.encode('BPEE'));
      await fakeGba.writeAsBytes(dummy);
      final game = await importService.importRom(fakeGba);

      final slot1 = await slotService.startNewGame(game: game, slotNumber: 1);
      final saveFile = File(slot1.batterySavePath);
      await storage.atomicWriteBytes(saveFile, Uint8List(131072));

      await slotService.resetSlot(gameId: game.id, slotNumber: 1);

      final afterReset = await db.getSaveSlot(game.id, 1);
      expect(afterReset!.isOccupied, isFalse);
      expect(afterReset.playtimeSeconds, equals(0));

      final backups = await db.getBackupsForSlot(afterReset.id);
      expect(backups.length, equals(1));
      expect(backups.first.backupType, equals(BackupType.resetSafety));
    });
  });

  group('5. Library Deduplication & Removal vs Deletion Tests', () {
    test('Re-importing identical ROM deduplicates and does not recreate game', () async {
      final fakeGba = File('${testDir.path}/Dedup.gba');
      final dummy = Uint8List(512);
      dummy.setRange(0xA0, 0xA0 + 12, ascii.encode('POKEMON EMER'));
      dummy.setRange(0xAC, 0xB0, ascii.encode('BPEE'));
      await fakeGba.writeAsBytes(dummy);

      final game1 = await importService.importRom(fakeGba);
      final game2 = await importService.importRom(fakeGba);

      expect(game1.id, equals(game2.id));
      final allGames = await db.getAllGames();
      expect(allGames.length, equals(1));
    });

    test('Option A: Remove from Library sets is_in_library = 0, preserves ROM & saves', () async {
      final fakeGba = File('${testDir.path}/RemoveLib.gba');
      final dummy = Uint8List(512);
      dummy.setRange(0xA0, 0xA0 + 12, ascii.encode('POKEMON FIRE'));
      dummy.setRange(0xAC, 0xB0, ascii.encode('BPRE'));
      await fakeGba.writeAsBytes(dummy);
      final game = await importService.importRom(fakeGba);

      // Start a game in Slot 1
      final slot1 = await slotService.startNewGame(game: game, slotNumber: 1);
      final saveFile = File(slot1.batterySavePath);
      await storage.atomicWriteBytes(saveFile, Uint8List.fromList([1, 2, 3]));

      // Remove from Library
      await db.setGameInLibrary(game.id, false);

      final libraryGames = await db.getLibraryGames();
      expect(libraryGames.any((g) => g.id == game.id), isFalse);

      // Verify ROM and save files are preserved on disk
      expect(await File(game.romPath).exists(), isTrue);
      expect(await saveFile.exists(), isTrue);

      // Re-importing restores it to library with all saves intact
      final restored = await importService.importRom(fakeGba);
      expect(restored.id, equals(game.id));
      expect(restored.isInLibrary, isTrue);
      expect((await db.getLibraryGames()).length, equals(1));
    });

    test('Option B: Delete Everything permanently wipes files and database records', () async {
      final fakeGba = File('${testDir.path}/DeleteAll.gba');
      final dummy = Uint8List(512);
      dummy.setRange(0xA0, 0xA0 + 12, ascii.encode('POKEMON LEAF'));
      dummy.setRange(0xAC, 0xB0, ascii.encode('BPGE'));
      await fakeGba.writeAsBytes(dummy);
      final game = await importService.importRom(fakeGba);

      await storage.deleteGameFiles(game.id);
      await db.deleteGamePermanent(game.id);

      expect(await db.getGameById(game.id), isNull);
      expect(await storage.getGameDirectory(game.id).exists(), isFalse);
    });
  });
}
