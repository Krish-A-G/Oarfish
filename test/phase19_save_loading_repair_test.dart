import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pokemon/core/theme/app_theme.dart';
import 'package:pokemon/data/database/app_database.dart';
import 'package:pokemon/data/models/platform_type.dart';
import 'package:pokemon/data/storage/app_storage_manager.dart';
import 'package:pokemon/features/emulator/emulator_adapter_impl.dart';
import 'package:pokemon/features/library/game_details_screen.dart';
import 'package:pokemon/services/emulator_service.dart';
import 'package:pokemon/services/rom_folder_service.dart';
import 'package:pokemon/services/save_manager_service.dart';
import 'package:pokemon/services/save_slot_service.dart';
import 'package:pokemon/services/settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Uint8List _dummyGbaRom() {
  final data = Uint8List(4096);
  data.setRange(0xA0, 0xAC, ascii.encode('POKEMON EMER'));
  data.setRange(0xAC, 0xB0, ascii.encode('BPEE'));
  return data;
}

Uint8List _dummyNdsRom() {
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
  late SaveManagerService saveManager;
  late EmulatorService emulatorService;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    sandboxDir = await Directory.systemTemp.createTemp('oarfish_phase19_');
    appStorageDir = Directory(p.join(sandboxDir.path, 'app_internal'))..createSync(recursive: true);
    romFolder = Directory(p.join(sandboxDir.path, 'roms'))..createSync(recursive: true);

    storage = AppStorageManager();
    await storage.initialize(customBaseDir: appStorageDir);

    db = AppDatabase();
    final opened = await databaseFactoryFfi.openDatabase(
      p.join(appStorageDir.path, 'phase19.db'),
    );
    await db.initForTesting(opened);

    settings = SettingsService();
    await settings.setRomFolderUri(romFolder.path);
    await settings.setIncludeSubfolders(true);

    folderService = RomFolderService();
    slotService = SaveSlotService();
    saveManager = SaveManagerService();
    emulatorService = EmulatorService();
  });

  tearDown(() async {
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

  group('1. Critical Regression: SAF loadBattery & Safe Launch Ordering', () {
    test('PokeVaultCoreAdapter.loadBattery handles SAF safsave:: URIs without rejecting via File.exists()', () async {
      final safRef = AppStorageManager.encodeSafSaveRef(
        treeUri: 'content://com.android.externalstorage.documents/tree/primary%3AROMs',
        parentDocId: 'primary:ROMs',
        fileName: 'Pokemon Emerald 1I.sav',
      );
      final validSave = Uint8List(131072)..fillRange(0, 131072, 0x5A);
      final channelCalls = <String>[];

      const safChannel = MethodChannel('com.example.pokevault/saf');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(safChannel, (call) async {
        channelCalls.add('saf:${call.method}');
        if (call.method == 'readSafSave') {
          expect(call.arguments['safRef'], equals(safRef));
          return validSave;
        }
        return null;
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(safChannel, null));

      final adapter = PokeVaultCoreAdapter(platform: PlatformType.gba);
      // Previously, File('safsave::...').exists() returned false BEFORE reaching native bridge!
      final loaded = await adapter.loadBattery(safRef);
      expect(loaded, isTrue);
      expect(channelCalls, contains('saf:readSafSave'));
    });

    test('External Pokemon Emerald 1I.sav is discovered, validated, checkpointed, and loaded cleanly at launch', () async {
      await File(p.join(romFolder.path, 'Pokemon Emerald.gba')).writeAsBytes(_dummyGbaRom());
      final initialScan = await folderService.scanLibrary();
      final game = initialScan.games.single;
      expect((await slotService.getSlotsForGame(game.id)).single.isOccupied, isFalse);

      // User renames an existing valid GBA save to Pokemon Emerald 1I.sav beside ROM
      final userSaveBytes = Uint8List(131072);
      for (int i = 0; i < userSaveBytes.length; i++) {
        userSaveBytes[i] = (i * 13 + 7) & 0xFF;
      }
      final expectedSaveFile = File(p.join(romFolder.path, 'Pokemon Emerald 1I.sav'));
      await expectedSaveFile.writeAsBytes(userSaveBytes, flush: true);

      // Even BEFORE manual Refresh, launching Instance 1 must discover, validate, and load existing progress
      final staleDbSlot = (await slotService.getSlotsForGame(game.id)).single;
      final launched = await emulatorService.launchGame(game, staleDbSlot);
      expect(launched, isTrue);
      expect(emulatorService.hasSessionCheckpoint, isTrue);
      expect(emulatorService.sessionStartedAsNew, isFalse);

      // Original file on disk must be untouched byte-for-byte
      expect(await expectedSaveFile.readAsBytes(), equals(userSaveBytes));
      // DB row synced to occupied = true
      final syncedSlot = await db.getSaveSlot(game.id, 1);
      expect(syncedSlot!.isOccupied, isTrue);
      await emulatorService.quitWithSaving();
    });

    test('SaveSlotService.startNewGame NEVER silently deletes existing external save on disk', () async {
      await File(p.join(romFolder.path, 'Pokemon Emerald.gba')).writeAsBytes(_dummyGbaRom());
      final game = (await folderService.scanLibrary()).games.single;

      final existingSave = File(p.join(romFolder.path, 'Pokemon Emerald 1I.sav'));
      final payload = Uint8List(131072)..fillRange(0, 131072, 0x3C);
      await existingSave.writeAsBytes(payload, flush: true);

      // Even while DB still thinks Instance 1 is empty, startNewGame refuses to wipe disk save
      await expectLater(
        () => slotService.startNewGame(game: game, slotNumber: 1),
        throwsStateError,
      );
      expect(await existingSave.readAsBytes(), equals(payload));
      expect((await db.getSaveSlot(game.id, 1))!.isOccupied, isTrue);
    });

    testWidgets('GameDetailsScreen auto-discovers external Pokemon Emerald 1I.sav on open & shows Continue',
        (WidgetTester tester) async {
      final game = await tester.runAsync(() async {
        await File(p.join(romFolder.path, 'Pokemon Emerald.gba')).writeAsBytes(_dummyGbaRom());
        final g = (await folderService.scanLibrary()).games.single;
        // Drop external save AFTER initial library scan
        await File(p.join(romFolder.path, 'Pokemon Emerald 1I.sav'))
            .writeAsBytes(Uint8List(131072)..fillRange(0, 131072, 0x7E), flush: true);
        return g;
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: GameDetailsScreen(game: game!),
        ),
      );
      for (int i = 0; i < 15; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      // Immediately shows occupied Instance 1 with Continue (NO Start button that could wipe save!)
      expect(find.text('Continue'), findsOneWidget);
      expect(find.text('Export'), findsOneWidget);
      expect(find.text('Start'), findsNothing);
    });
  });

  group('2. GUI Import Verification & GBA/NDS Formats', () {
    test('Imports 131,088-byte GBA save with 16-byte RTC footer, strips footer cleanly, and verifies write', () async {
      await File(p.join(romFolder.path, 'Pokemon Emerald.gba')).writeAsBytes(_dummyGbaRom());
      final game = (await folderService.scanLibrary()).games.single;

      // 128 KB save + 16-byte RTC clock trailer
      final rtcSource = Uint8List(131088)..fillRange(0, 131072, 0xA5);
      rtcSource.fillRange(131072, 131088, 0xFF);
      final extFile = File(p.join(sandboxDir.path, 'emerald_with_rtc.sav'));
      await extFile.writeAsBytes(rtcSource, flush: true);

      final ok = await saveManager.importSaveIntoSlot(
        gameId: game.id,
        slotNumber: 1,
        sourceSaveFile: extFile,
        platform: PlatformType.gba,
      );
      expect(ok, isTrue);

      final destFile = File(p.join(romFolder.path, 'Pokemon Emerald 1I.sav'));
      final written = await destFile.readAsBytes();
      expect(written.length, equals(131072));
      expect(written.every((b) => b == 0xA5), isTrue);
    });

    test('Rejects importing into an actively running instance', () async {
      await File(p.join(romFolder.path, 'Pokemon Emerald.gba')).writeAsBytes(_dummyGbaRom());
      final game = (await folderService.scanLibrary()).games.single;
      final slot1 = (await slotService.getSlotsForGame(game.id)).single;

      await emulatorService.launchGame(game, slot1);

      final extFile = File(p.join(sandboxDir.path, 'live_conflict.sav'));
      await extFile.writeAsBytes(Uint8List(131072)..fillRange(0, 131072, 0x22), flush: true);

      await expectLater(
        () => saveManager.importSaveIntoSlot(
          gameId: game.id,
          slotNumber: 1,
          sourceSaveFile: extFile,
          platform: PlatformType.gba,
        ),
        throwsStateError,
      );
      await emulatorService.quitWithoutSaving();
    });
  });

  group('3. Safe Failure Handling & Rapid Game Switching', () {
    test('Refuses launch on 0-byte or corrupted save without overwriting existing file', () async {
      await File(p.join(romFolder.path, 'Pokemon Emerald.gba')).writeAsBytes(_dummyGbaRom());
      final game = (await folderService.scanLibrary()).games.single;
      final slot1 = (await slotService.getSlotsForGame(game.id)).single;

      // Case A: 0-byte save file
      final savFile = File(slot1.batterySavePath);
      await savFile.writeAsBytes(Uint8List(0), flush: true);
      await expectLater(() => emulatorService.launchGame(game, slot1), throwsStateError);
      expect(emulatorService.isRunning, isFalse);
      expect(savFile.lengthSync(), equals(0));

      // Case B: Corrupted size save file
      final badPayload = Uint8List(1234)..fillRange(0, 1234, 0x77);
      await savFile.writeAsBytes(badPayload, flush: true);
      await expectLater(() => emulatorService.launchGame(game, slot1), throwsStateError);
      expect(emulatorService.isRunning, isFalse);
      expect(await savFile.readAsBytes(), equals(badPayload));

      // Case C: Missing save file when slot marked occupied
      await savFile.delete();
      final occupiedMissing = slot1.copyWith(isOccupied: true);
      await db.updateSaveSlot(occupiedMissing);
      await expectLater(
        () => emulatorService.launchGame(game, occupiedMissing),
        throwsA(isA<FileSystemException>()),
      );
    });

    test('Rapidly switching between GBA and NDS games preserves both saves independently', () async {
      await File(p.join(romFolder.path, 'Pokemon Emerald.gba')).writeAsBytes(_dummyGbaRom());
      await File(p.join(romFolder.path, 'Pokemon Platinum.nds')).writeAsBytes(_dummyNdsRom());

      final games = (await folderService.scanLibrary()).games;
      final gba = games.firstWhere((g) => g.platform == PlatformType.gba);
      final nds = games.firstWhere((g) => g.platform == PlatformType.nds);

      final gbaSlot1 = (await slotService.getSlotsForGame(gba.id)).single;
      final ndsSlot1 = (await slotService.getSlotsForGame(nds.id)).single;

      final gbaData = Uint8List(131072)..fillRange(0, 131072, 0x11);
      final ndsData = Uint8List(524288)..fillRange(0, 524288, 0x22);
      await File(gbaSlot1.batterySavePath).writeAsBytes(gbaData, flush: true);
      await File(ndsSlot1.batterySavePath).writeAsBytes(ndsData, flush: true);

      await emulatorService.launchGame(gba, gbaSlot1);
      expect(emulatorService.runningGame?.id, equals(gba.id));

      // Switch immediately to NDS -> exits GBA cleanly first, launches NDS cleanly
      await emulatorService.launchGame(nds, ndsSlot1);
      expect(emulatorService.runningGame?.id, equals(nds.id));
      await emulatorService.quitWithSaving();

      expect(await File(gbaSlot1.batterySavePath).readAsBytes(), equals(gbaData));
      expect(await File(ndsSlot1.batterySavePath).readAsBytes(), equals(ndsData));
    });
  });
}
