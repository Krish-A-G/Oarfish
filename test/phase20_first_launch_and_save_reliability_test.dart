import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pokemon/data/database/app_database.dart';
import 'package:pokemon/data/models/game.dart';
import 'package:pokemon/data/models/platform_type.dart';
import 'package:pokemon/data/models/save_backup.dart';
import 'package:pokemon/data/storage/app_storage_manager.dart';
import 'package:pokemon/services/backup_service.dart';
import 'package:pokemon/services/emulator_service.dart';
import 'package:pokemon/services/rom_folder_service.dart';
import 'package:pokemon/services/save_export_service.dart';
import 'package:pokemon/services/save_slot_service.dart';
import 'package:pokemon/services/settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Uint8List _gbaRom() {
  final data = Uint8List(4096);
  data.setRange(0xA0, 0xAC, ascii.encode('POKEMON EMER'));
  data.setRange(0xAC, 0xB0, ascii.encode('BPEE'));
  return data;
}

Uint8List _ndsRom() {
  final data = Uint8List(8192);
  data.setRange(0x00, 0x0C, ascii.encode('POKEMON PL  '));
  data.setRange(0x0C, 0x10, ascii.encode('CPUE'));
  return data;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory sandboxDir;
  late Directory appStorageDir;
  late Directory romFolder;
  late AppStorageManager storage;
  late AppDatabase db;
  late SettingsService settings;
  late RomFolderService folderService;
  late SaveSlotService slotService;
  late BackupService backupService;
  late EmulatorService emulatorService;

  const safChannel = MethodChannel('com.example.pokevault/saf');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    sandboxDir = await Directory.systemTemp.createTemp('oarfish_phase20_');
    appStorageDir = Directory(p.join(sandboxDir.path, 'app_internal'))..createSync(recursive: true);
    romFolder = Directory(p.join(sandboxDir.path, 'roms'))..createSync(recursive: true);

    storage = AppStorageManager();
    await storage.initialize(customBaseDir: appStorageDir);

    db = AppDatabase();
    final opened = await databaseFactoryFfi.openDatabase(
      p.join(appStorageDir.path, 'phase20.db'),
    );
    await db.initForTesting(opened);

    settings = SettingsService();
    await settings.setRomFolderUri(romFolder.path);
    await settings.setIncludeSubfolders(true);

    folderService = RomFolderService();
    slotService = SaveSlotService();
    backupService = BackupService();
    emulatorService = EmulatorService();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(safChannel, null);
    try {
      if (emulatorService.isRunning) {
        await emulatorService.quitWithoutSaving();
      }
      final database = await db.database;
      if (database.isOpen) {
        await database.close();
      }
      if (await sandboxDir.exists()) {
        await sandboxDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  group('Phase 20 Mandatory Regression Matrix (Cases A - Q)', () {
    test('A & B. Brand-new GBA (.sav) and DS (.dsv) games start & launch with no existing save file', () async {
      await File(p.join(romFolder.path, 'Pokemon Emerald.gba')).writeAsBytes(_gbaRom(), flush: true);
      await File(p.join(romFolder.path, 'Pokemon Platinum.nds')).writeAsBytes(_ndsRom(), flush: true);

      final scan = await folderService.scanLibrary();
      final gbaGame = scan.games.firstWhere((g) => g.platform == PlatformType.gba);
      final ndsGame = scan.games.firstWhere((g) => g.platform == PlatformType.nds);

      // Simulate pressing "Start" -> Emulator launch for GBA
      final gbaStartSlot = await slotService.startNewGame(game: gbaGame, slotNumber: 1);
      expect(gbaStartSlot.isOccupied, isFalse);
      expect(await emulatorService.launchGame(gbaGame, gbaStartSlot), isTrue);
      expect(emulatorService.sessionStartedAsNew, isTrue);
      expect(File(gbaStartSlot.batterySavePath).existsSync(), isFalse); // Never fabricated 0-byte file
      await emulatorService.quitWithSaving();

      // Simulate pressing "Start" -> Emulator launch for DS (the exact reported bug!)
      final ndsStartSlot = await slotService.startNewGame(game: ndsGame, slotNumber: 1);
      expect(ndsStartSlot.isOccupied, isFalse);
      expect(await emulatorService.launchGame(ndsGame, ndsStartSlot), isTrue);
      expect(emulatorService.sessionStartedAsNew, isTrue);
      expect(File(ndsStartSlot.batterySavePath).existsSync(), isFalse); // Never fabricated 0-byte .dsv
      await emulatorService.quitWithSaving();
    });

    test('B-SAF. Brand-new DS SAF game launches cleanly when readSafSaveWithStatus reports missing', () async {
      const treeUri = 'content://com.android.externalstorage.documents/tree/primary%3AROMs';
      const parentId = 'primary:ROMs';
      const romUri = 'content://com.android.externalstorage.documents/tree/primary%3AROMs/document/primary%3AROMs%2FPlatinum.nds';
      final safSaveRef = AppStorageManager.encodeSafSaveRef(
        treeUri: treeUri,
        parentDocId: parentId,
        fileName: 'Platinum 1I.dsv',
      );

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(safChannel, (call) async {
        if (call.method == 'checkFolderAccess') {
          return {'accessible': true, 'displayName': 'ROMs', 'rootDocId': parentId};
        }
        if (call.method == 'readSafSaveWithStatus') {
          return {'status': 'missing'};
        }
        if (call.method == 'readSafSave') {
          return null;
        }
        return null;
      });

      final ndsSafGame = Game(
        id: 'nds_saf_brand_new',
        title: 'Pokémon Platinum (USA)',
        platform: PlatformType.nds,
        romPath: romUri,
        romHash: 'hash_plat',
        fileSize: 8192,
        gameCode: 'CPUE',
        createdAt: DateTime.now(),
        romDisplayName: 'Platinum.nds',
        folderUri: treeUri,
        parentDocId: parentId,
        relativePath: 'Platinum.nds',
      );
      await db.insertGame(ndsSafGame);

      final startSlot = await slotService.startNewGame(game: ndsSafGame, slotNumber: 1);
      expect(startSlot.batterySavePath, equals(safSaveRef));
      expect(startSlot.isOccupied, isFalse);

      final launched = await emulatorService.launchGame(ndsSafGame, startSlot);
      expect(launched, isTrue);
      expect(emulatorService.sessionStartedAsNew, isTrue);
      await emulatorService.quitWithSaving();
    });

    test('C & D. Existing GBA (.sav) and DS (.dsv) saves load and resume progress', () async {
      await File(p.join(romFolder.path, 'Pokemon Emerald.gba')).writeAsBytes(_gbaRom(), flush: true);
      await File(p.join(romFolder.path, 'Pokemon Platinum.nds')).writeAsBytes(_ndsRom(), flush: true);

      final gbaBytes = Uint8List(131072)..fillRange(0, 131072, 0x5A);
      final ndsBytes = Uint8List(524288)..fillRange(0, 524288, 0x6B);
      await File(p.join(romFolder.path, 'Pokemon Emerald 1I.sav')).writeAsBytes(gbaBytes, flush: true);
      await File(p.join(romFolder.path, 'Pokemon Platinum 1I.dsv')).writeAsBytes(ndsBytes, flush: true);

      final scan = await folderService.scanLibrary();
      final gbaGame = scan.games.firstWhere((g) => g.platform == PlatformType.gba);
      final ndsGame = scan.games.firstWhere((g) => g.platform == PlatformType.nds);

      final gbaSlot = (await slotService.getSlotsForGame(gbaGame.id)).single;
      expect(gbaSlot.isOccupied, isTrue);
      expect(await emulatorService.launchGame(gbaGame, gbaSlot), isTrue);
      expect(emulatorService.hasSessionCheckpoint, isTrue);
      expect(emulatorService.sessionStartedAsNew, isFalse);
      await emulatorService.quitWithSaving();

      final ndsSlot = (await slotService.getSlotsForGame(ndsGame.id)).single;
      expect(ndsSlot.isOccupied, isTrue);
      expect(await emulatorService.launchGame(ndsGame, ndsSlot), isTrue);
      expect(emulatorService.hasSessionCheckpoint, isTrue);
      expect(emulatorService.sessionStartedAsNew, isFalse);
      await emulatorService.quitWithSaving();
    });

    test('E & F. Second save instance launches independently & empty Instance 2 never loads Instance 1 save', () async {
      await File(p.join(romFolder.path, 'Platinum.nds')).writeAsBytes(_ndsRom(), flush: true);
      final slot1Save = Uint8List(524288)..fillRange(0, 524288, 0x11);
      await File(p.join(romFolder.path, 'Platinum 1I.dsv')).writeAsBytes(slot1Save, flush: true);

      final game = (await folderService.scanLibrary()).games.single;
      final inst2 = await slotService.addInstance(game);
      expect(inst2.slotNumber, equals(2));
      expect(inst2.isOccupied, isFalse);
      expect(inst2.saveFileDisplayName, equals('Platinum 2I.dsv'));

      // Launch empty Instance 2 -> must start clean without loading Instance 1
      final startInst2 = await slotService.startNewGame(game: game, slotNumber: 2);
      expect(await emulatorService.launchGame(game, startInst2), isTrue);
      expect(emulatorService.sessionStartedAsNew, isTrue);
      expect(emulatorService.hasSessionCheckpoint, isFalse);
      expect(File(p.join(romFolder.path, 'Platinum 2I.dsv')).existsSync(), isFalse);
      await emulatorService.quitWithSaving();

      // Instance 1 save must remain 100% untouched
      expect(File(p.join(romFolder.path, 'Platinum 1I.dsv')).readAsBytesSync().first, equals(0x11));
    });

    test('G & H & I. Existing save is preserved on init, survives exit/relaunch & background checkpoint', () async {
      await File(p.join(romFolder.path, 'Platinum.nds')).writeAsBytes(_ndsRom(), flush: true);
      final game = (await folderService.scanLibrary()).games.single;
      final slot1 = (await slotService.getSlotsForGame(game.id)).single;

      // Launch fresh -> simulate core writing real battery data during gameplay -> background checkpoint -> exit
      await emulatorService.launchGame(game, slot1);
      final writtenBytes = Uint8List(524288)..fillRange(0, 524288, 0x3C);
      await File(slot1.batterySavePath).writeAsBytes(writtenBytes, flush: true);
      expect(await emulatorService.checkpointBatterySave(BackupType.autosave), isTrue);
      await emulatorService.quitWithSaving();

      // Verify DB promoted slot to occupied and save survives relaunch
      final reloadedSlot = (await slotService.getSlotsForGame(game.id)).single;
      expect(reloadedSlot.isOccupied, isTrue);
      expect(await emulatorService.launchGame(game, reloadedSlot), isTrue);
      expect(emulatorService.hasSessionCheckpoint, isTrue);
      expect(File(reloadedSlot.batterySavePath).readAsBytesSync().first, equals(0x3C));
      await emulatorService.quitWithSaving();
    });

    test('J. Revoked SAF permission or inaccessible folder fails closed and explains cleanly', () async {
      const treeUri = 'content://com.android.externalstorage.documents/tree/primary%3AROMs';
      const parentId = 'primary:ROMs';
      const romUri = 'content://com.android.externalstorage.documents/tree/primary%3AROMs/document/primary%3AROMs%2FPlatinum.nds';
      final safSaveRef = AppStorageManager.encodeSafSaveRef(
        treeUri: treeUri,
        parentDocId: parentId,
        fileName: 'Platinum 1I.dsv',
      );

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(safChannel, (call) async {
        if (call.method == 'checkFolderAccess') {
          return {'accessible': true, 'displayName': 'ROMs', 'rootDocId': parentId};
        }
        if (call.method == 'readSafSaveWithStatus') {
          return {
            'status': 'permissionDenied',
            'error': 'ROM folder permission was revoked. Please reselect your ROM folder.',
          };
        }
        return null;
      });

      final ndsSafGame = Game(
        id: 'nds_saf_revoked',
        title: 'Pokémon Platinum (USA)',
        platform: PlatformType.nds,
        romPath: romUri,
        romHash: 'hash_plat_rev',
        fileSize: 8192,
        gameCode: 'CPUE',
        createdAt: DateTime.now(),
        romDisplayName: 'Platinum.nds',
        folderUri: treeUri,
        parentDocId: parentId,
        relativePath: 'Platinum.nds',
      );
      await db.insertGame(ndsSafGame);
      final slot1 = (await slotService.getSlotsForGame(ndsSafGame.id)).single;
      expect(slot1.batterySavePath, equals(safSaveRef));

      await expectLater(
        () => emulatorService.launchGame(ndsSafGame, slot1),
        throwsA(isA<FileSystemException>()),
      );
      expect(emulatorService.isRunning, isFalse);
      expect(emulatorService.lastSaveError, contains('permission'));
    });

    test('K & L. Externally renamed/duplicated saves warn clearly & externally deleted save updates safely', () async {
      await File(p.join(romFolder.path, 'Platinum.nds')).writeAsBytes(_ndsRom(), flush: true);
      final game = (await folderService.scanLibrary()).games.single;

      // External creation of Instance 3 save + ambiguous duplicate extension for Instance 3
      await File(p.join(romFolder.path, 'Platinum 3I.dsv'))
          .writeAsBytes(Uint8List(524288)..fillRange(0, 524288, 0x71), flush: true);
      await File(p.join(romFolder.path, 'Platinum 3I.sav'))
          .writeAsBytes(Uint8List(524288)..fillRange(0, 524288, 0x72), flush: true);

      final refreshRes = await folderService.refreshInstancesForGame(game);
      expect(refreshRes.instances.map((s) => s.slotNumber).toList(), equals([1, 3]));
      expect(refreshRes.ambiguousWarnings, isNotEmpty);
      expect(refreshRes.instances.firstWhere((s) => s.slotNumber == 3).batterySavePath.endsWith('Platinum 3I.dsv'), isTrue);

      // External deletion of both files -> refresh marks Instance 3 empty without deleting instance 3 entry or crashing
      await File(p.join(romFolder.path, 'Platinum 3I.dsv')).delete();
      await File(p.join(romFolder.path, 'Platinum 3I.sav')).delete();
      final afterDelete = await folderService.refreshInstancesForGame(game);
      expect(afterDelete.instances.firstWhere((s) => s.slotNumber == 3).isOccupied, isFalse);

      // External deletion while DB still records occupied (deleted after opening details) -> fails closed cleanly
      await db.updateSaveSlot(
        afterDelete.instances.firstWhere((s) => s.slotNumber == 3).copyWith(isOccupied: true),
      );
      await expectLater(
        () => emulatorService.launchGame(
          game,
          afterDelete.instances.firstWhere((s) => s.slotNumber == 3).copyWith(isOccupied: true),
        ),
        throwsA(isA<FileSystemException>()),
      );
    });

    test('M. Corrupt or 0-byte save aborts cleanly and preserves previous valid backup', () async {
      await File(p.join(romFolder.path, 'Platinum.nds')).writeAsBytes(_ndsRom(), flush: true);
      final savePath = p.join(romFolder.path, 'Platinum 1I.dsv');
      final validBytes = Uint8List(524288)..fillRange(0, 524288, 0x9E);
      await File(savePath).writeAsBytes(validBytes, flush: true);

      final game = (await folderService.scanLibrary()).games.single;
      final slot1 = (await slotService.getSlotsForGame(game.id)).single;
      final backup = await backupService.createBackup(slotId: slot1.id, backupType: BackupType.manual);
      expect(backup, isNotNull);

      // Corrupt disk save to invalid byte length (123 bytes)
      await File(savePath).writeAsBytes(Uint8List(123), flush: true);
      await expectLater(
        () => emulatorService.launchGame(game, slot1),
        throwsA(isA<StateError>()),
      );

      // Corrupt save untouched (not overwritten with empty) AND backup still intact!
      expect(File(savePath).lengthSync(), equals(123));
      expect(File(backup!.backupPath).lengthSync(), equals(524288));
      expect(File(backup.backupPath).readAsBytesSync().first, equals(0x9E));
    });

    test('N & O. Import replaces only selected instance; Export -> Import roundtrip loads cleanly', () async {
      await File(p.join(romFolder.path, 'Platinum.nds')).writeAsBytes(_ndsRom(), flush: true);
      final save1 = Uint8List(524288)..fillRange(0, 524288, 0x1A);
      await File(p.join(romFolder.path, 'Platinum 1I.dsv')).writeAsBytes(save1, flush: true);

      final game = (await folderService.scanLibrary()).games.single;
      await slotService.addInstance(game);
      await slotService.addInstance(game);

      final extImport = File(p.join(sandboxDir.path, 'custom_ds.dsv'));
      final save2 = Uint8List(524288)..fillRange(0, 524288, 0x2B);
      await extImport.writeAsBytes(save2, flush: true);

      // Import into Instance 2 only
      final inst2 = await slotService.importSave(game: game, slotNumber: 2, saveFile: extImport);
      expect(File(p.join(romFolder.path, 'Platinum 1I.dsv')).readAsBytesSync().first, equals(0x1A));
      expect(File(p.join(romFolder.path, 'Platinum 2I.dsv')).readAsBytesSync().first, equals(0x2B));
      expect(File(p.join(romFolder.path, 'Platinum 3I.dsv')).existsSync(), isFalse);

      // Export Instance 2 -> delete Instance 2 -> re-import exported file -> launch
      final exportRes = await SaveExportService().exportSaveSlot(
        game: game,
        slot: inst2,
        pickerDelegate: ({required fileName, required bytes, dialogTitle}) async {
          final dest = File(p.join(sandboxDir.path, fileName));
          await dest.writeAsBytes(bytes, flush: true);
          return dest.path;
        },
      );
      expect(exportRes.isSuccess, isTrue);

      await File(inst2.batterySavePath).delete();
      final reimported = await slotService.importSave(
        game: game,
        slotNumber: 2,
        saveFile: File(exportRes.exportedPath!),
      );
      expect(await emulatorService.launchGame(game, reimported), isTrue);
      expect(emulatorService.hasSessionCheckpoint, isTrue);
      await emulatorService.quitWithSaving();
    });

    test('P & Q. Rapidly switching games & repeated launch/exit cycles do not mix saves or leak resources', () async {
      await File(p.join(romFolder.path, 'Pokemon Emerald.gba')).writeAsBytes(_gbaRom(), flush: true);
      await File(p.join(romFolder.path, 'Pokemon Platinum.nds')).writeAsBytes(_ndsRom(), flush: true);
      await File(p.join(romFolder.path, 'Pokemon Emerald 1I.sav'))
          .writeAsBytes(Uint8List(131072)..fillRange(0, 131072, 0xE1), flush: true);
      await File(p.join(romFolder.path, 'Pokemon Platinum 1I.dsv'))
          .writeAsBytes(Uint8List(524288)..fillRange(0, 524288, 0xD1), flush: true);

      final scan = await folderService.scanLibrary();
      final gba = scan.games.firstWhere((g) => g.platform == PlatformType.gba);
      final nds = scan.games.firstWhere((g) => g.platform == PlatformType.nds);
      final gbaSlot = (await slotService.getSlotsForGame(gba.id)).single;
      final ndsSlot = (await slotService.getSlotsForGame(nds.id)).single;

      // Repeated launch/switch/exit cycles
      for (int i = 0; i < 4; i++) {
        await emulatorService.launchGame(gba, gbaSlot);
        expect(emulatorService.runningGame?.id, equals(gba.id));
        expect(emulatorService.runningSlot?.batterySavePath, equals(gbaSlot.batterySavePath));

        // Direct switch without explicit exit first must serialize clean shutdown of previous core
        await emulatorService.launchGame(nds, ndsSlot);
        expect(emulatorService.runningGame?.id, equals(nds.id));
        expect(emulatorService.runningSlot?.batterySavePath, equals(ndsSlot.batterySavePath));

        expect(await emulatorService.quitWithSaving(), isTrue);
        expect(emulatorService.isRunning, isFalse);
        expect(emulatorService.core, isNull);
        expect(emulatorService.runningGame, isNull);
        expect(emulatorService.runningSlot, isNull);
      }

      // Neither save mixed bytes across rapid switching
      expect(File(gbaSlot.batterySavePath).readAsBytesSync().first, equals(0xE1));
      expect(File(ndsSlot.batterySavePath).readAsBytesSync().first, equals(0xD1));
    });
  });
}
