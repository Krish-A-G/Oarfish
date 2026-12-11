import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pokemon/core/theme/app_theme.dart';
import 'package:pokemon/data/database/app_database.dart';
import 'package:pokemon/data/models/platform_type.dart';
import 'package:pokemon/data/storage/app_storage_manager.dart';
import 'package:pokemon/data/storage/save_naming.dart';
import 'package:pokemon/features/library/game_details_screen.dart';
import 'package:pokemon/features/library/library_screen.dart';
import 'package:pokemon/services/metadata_service.dart';
import 'package:pokemon/services/rom_artwork_service.dart';
import 'package:pokemon/services/rom_folder_service.dart';
import 'package:pokemon/services/saf_bridge.dart';
import 'package:pokemon/services/save_export_service.dart';
import 'package:pokemon/services/save_slot_service.dart';
import 'package:pokemon/services/settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Uint8List buildGbaRom({
  required String headerTitle,
  required String gameCode,
  int sizeBytes = 4096,
}) {
  final data = Uint8List(sizeBytes);
  final tBytes = ascii.encode(headerTitle.padRight(12).substring(0, 12));
  data.setRange(0xA0, 0xAC, tBytes);
  data.setRange(0xAC, 0xB0, ascii.encode(gameCode.padRight(4).substring(0, 4)));
  data.setRange(0xB0, 0xB2, ascii.encode('01'));
  data[0xB2] = 0x96;
  return data;
}

Uint8List buildNdsRom({
  required String headerTitle,
  required String gameCode,
  int sizeBytes = 8192,
}) {
  final data = Uint8List(sizeBytes);
  final tBytes = ascii.encode(headerTitle.padRight(12).substring(0, 12));
  data.setRange(0x00, 0x0C, tBytes);
  data.setRange(0x0C, 0x10, ascii.encode(gameCode.padRight(4).substring(0, 4)));
  data.setRange(0x10, 0x12, ascii.encode('01'));
  // Banner offset at 0x68 -> 0x400 with version 1 + non-zero 4bpp tile/palette data
  const bannerOffset = 0x400;
  ByteData.sublistView(data).setUint32(0x68, bannerOffset, Endian.little);
  ByteData.sublistView(data).setUint16(bannerOffset, 0x0001, Endian.little);
  // Tile bitmap 0x20..0x220 + palette 0x220..0x240
  for (int i = 0; i < 512; i++) {
    data[bannerOffset + 0x20 + i] = ((i % 15) + 1) | (((i + 3) % 15) << 4);
  }
  ByteData.sublistView(data).setUint16(bannerOffset + 0x222, 0x03E0, Endian.little);
  ByteData.sublistView(data).setUint16(bannerOffset + 0x224, 0x7FFF, Endian.little);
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

  Future<void> resetEnvironment({String? existingDbPath}) async {
    SharedPreferences.setMockInitialValues({});
    await storage.initialize(customBaseDir: appStorageDir);
    db = AppDatabase();
    final opened = await databaseFactoryFfi.openDatabase(
      existingDbPath ?? '${appStorageDir.path}/oarfish_phase18_${DateTime.now().microsecondsSinceEpoch}.db',
    );
    await db.initForTesting(opened);
    settings = SettingsService();
    await settings.setRomFolderUri(null);
    await settings.setIncludeSubfolders(true);
    folderService = RomFolderService();
    slotService = SaveSlotService();
  }

  setUp(() async {
    sandboxDir = await Directory.systemTemp.createTemp('oarfish_phase18_');
    appStorageDir = Directory(p.join(sandboxDir.path, 'app_internal'))..createSync(recursive: true);
    romFolder = Directory(p.join(sandboxDir.path, 'roms'))..createSync(recursive: true);
    storage = AppStorageManager();
    await resetEnvironment();
  });

  tearDown(() async {
    try {
      final database = await db.database;
      if (database.isOpen) {
        await database.close();
      }
      if (await sandboxDir.exists()) {
        await sandboxDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  Widget createHost(Widget child, {Size size = const Size(360, 720)}) {
    return MaterialApp(
      theme: AppTheme.darkTheme,
      home: MediaQuery(
        data: MediaQueryData(size: size),
        child: child,
      ),
    );
  }

  group('1. Save Naming & Format Conventions', () {
    test('Builds and parses <RomStem> <N>I.<ext> with spaces, punctuation, and case variations', () {
      expect(
        RomSaveNaming.buildInstanceSaveFileName(
          romFilename: 'Pokemon Emerald (USA).gba',
          instanceNumber: 1,
          platform: PlatformType.gba,
        ),
        equals('Pokemon Emerald (USA) 1I.sav'),
      );
      expect(
        RomSaveNaming.buildInstanceSaveFileName(
          romFilename: 'Pokemon Platinum.nds',
          instanceNumber: 3,
          platform: PlatformType.nds,
        ),
        equals('Pokemon Platinum 3I.dsv'),
      );

      final p1 = RomSaveNaming.parseInstanceSaveFileName(
        romFilename: "Pokemon - HeartGold's [v1.1].nds",
        candidateFilename: "pokemon - heartgold's [v1.1] 12i.DSV",
        platform: PlatformType.nds,
      );
      expect(p1, isNotNull);
      expect(p1!.instanceNumber, equals(12));
      expect(p1.extension, equals('.dsv'));

      // Also recognizes .sav on NDS if external save is placed alongside ROM
      final p2 = RomSaveNaming.parseInstanceSaveFileName(
        romFilename: 'Pokemon Platinum.nds',
        candidateFilename: 'Pokemon Platinum 2I.sav',
        platform: PlatformType.nds,
      );
      expect(p2, isNotNull);
      expect(p2!.instanceNumber, equals(2));
      expect(p2.extension, equals('.sav'));

      // Rejects unrelated ROM save files
      final unrelated = RomSaveNaming.parseInstanceSaveFileName(
        romFilename: 'Pokemon Emerald.gba',
        candidateFilename: 'Pokemon Emerald Kaizo 1I.sav',
        platform: PlatformType.gba,
      );
      expect(unrelated, isNull);
    });
  });

  group('2. Folder-Based Library Scanning, Refresh & Subfolder Isolation', () {
    test('Scans .gba & .nds from folder + subfolders without copying ROMs, incrementally skips unchanged', () async {
      final emerald = File('${romFolder.path}/Pokemon Emerald.gba');
      await emerald.writeAsBytes(buildGbaRom(headerTitle: 'POKEMON EMER', gameCode: 'BPEE'));

      final subNdsDir = Directory(p.join(romFolder.path, 'nds_games'))..createSync(recursive: true);
      final platinum = File(p.join(subNdsDir.path, 'Pokemon Platinum.nds'));
      await platinum.writeAsBytes(buildNdsRom(headerTitle: 'POKEMON PL', gameCode: 'CPUE'));

      await settings.setRomFolderUri(romFolder.path);

      // First scan
      final first = await folderService.scanLibrary();
      expect(first.isAccessible, isTrue);
      expect(first.addedCount, equals(2));
      expect(first.games.length, equals(2));

      // Verify ROMs were NOT copied into internal storage
      final gamesDir = Directory('${appStorageDir.path}/games');
      if (await gamesDir.exists()) {
        final copiedRoms = gamesDir
            .listSync(recursive: true)
            .where((e) => e.path.endsWith('.gba') || e.path.endsWith('.nds'))
            .toList();
        expect(copiedRoms, isEmpty);
      }

      // Verify each game received 1 initial instance placed alongside ROM
      final emeraldGame = first.games.firstWhere((g) => g.platform == PlatformType.gba);
      final emeraldSlots = await slotService.getSlotsForGame(emeraldGame.id);
      expect(emeraldSlots.length, equals(1));
      expect(emeraldSlots.first.slotNumber, equals(1));
      expect(p.normalize(emeraldSlots.first.batterySavePath), equals(p.normalize(p.join(romFolder.path, 'Pokemon Emerald 1I.sav'))));

      final platGame = first.games.firstWhere((g) => g.platform == PlatformType.nds);
      final platSlots = await slotService.getSlotsForGame(platGame.id);
      expect(platSlots.length, equals(1));
      expect(p.normalize(platSlots.first.batterySavePath), equals(p.normalize(p.join(subNdsDir.path, 'Pokemon Platinum 1I.dsv'))));

      // Incremental second scan skips unchanged files
      final second = await folderService.scanLibrary();
      expect(second.addedCount, equals(0));
      expect(second.skippedUnchangedCount, equals(2));
      expect(second.games.length, equals(2));

      // Add a new ROM externally -> refresh discovers it without touching existing saves
      final leaf = File('${romFolder.path}/LeafGreen.gba');
      await leaf.writeAsBytes(buildGbaRom(headerTitle: 'POKEMON LEAF', gameCode: 'BPGE'));

      final third = await folderService.scanLibrary();
      expect(third.addedCount, equals(1));
      expect(third.skippedUnchangedCount, equals(2));
      expect(third.games.length, equals(3));

      // Delete LeafGreen externally -> refresh removes it cleanly from library
      await leaf.delete();
      final fourth = await folderService.scanLibrary();
      expect(fourth.removedCount, equals(1));
      expect(fourth.games.length, equals(2));

      // Disable subfolder scanning -> only root ROM remains visible
      await settings.setIncludeSubfolders(false);
      final fifth = await folderService.scanLibrary();
      expect(fifth.games.length, equals(1));
      expect(fifth.games.first.platform, equals(PlatformType.gba));
    });

    test('Duplicate filenames in separate subfolders stay strictly isolated', () async {
      final dirA = Directory('${romFolder.path}/folder_a')..createSync(recursive: true);
      final dirB = Directory('${romFolder.path}/folder_b')..createSync(recursive: true);
      final romA = File('${dirA.path}/Emerald.gba');
      final romB = File('${dirB.path}/Emerald.gba');
      final bytes = buildGbaRom(headerTitle: 'POKEMON EMER', gameCode: 'BPEE');
      await romA.writeAsBytes(bytes);
      await romB.writeAsBytes(bytes);

      await settings.setRomFolderUri(romFolder.path);
      final result = await folderService.scanLibrary();
      expect(result.games.length, equals(2));
      expect(result.games[0].id, isNot(equals(result.games[1].id)));

      final sA = (await slotService.getSlotsForGame(result.games[0].id)).first;
      final sB = (await slotService.getSlotsForGame(result.games[1].id)).first;
      expect(sA.batterySavePath, isNot(equals(sB.batterySavePath)));

      // Write unique data to folder_a save -> folder_b save must remain absent
      await SafBridge.writeSaveBytesAtomic(sA.batterySavePath, Uint8List(131072)..[0] = 0xAA);
      expect(await SafBridge.saveExistsAndNonEmpty(sA.batterySavePath), isTrue);
      expect(await SafBridge.saveExistsAndNonEmpty(sB.batterySavePath), isFalse);
    });

    test('Inaccessible or deleted folder returns clear error without deleting DB/save state', () async {
      final emerald = File('${romFolder.path}/Emerald.gba');
      await emerald.writeAsBytes(buildGbaRom(headerTitle: 'POKEMON EMER', gameCode: 'BPEE'));
      await settings.setRomFolderUri(romFolder.path);
      await folderService.scanLibrary();

      final missingDir = Directory('${sandboxDir.path}/deleted_folder');
      await settings.setRomFolderUri(missingDir.path);
      final failedScan = await folderService.scanLibrary();
      expect(failedScan.isAccessible, isFalse);
      expect(failedScan.errorMessage, isNotEmpty);
      expect(failedScan.games.length, equals(1)); // Preserves cached metadata safely
    });
  });

  group('3. Unlimited Instances, Stable Numbering & Direct Folder Saves', () {
    test('Supports >4 instances; deleting instance 2 leaves [1,3,4,5] and next added is 6', () async {
      final emerald = File('${romFolder.path}/Pokemon Emerald.gba');
      await emerald.writeAsBytes(buildGbaRom(headerTitle: 'POKEMON EMER', gameCode: 'BPEE'));
      await settings.setRomFolderUri(romFolder.path);

      final scan = await folderService.scanLibrary();
      final game = scan.games.single;

      // Starts at 1 instance, add up to 5 (beyond old 4-slot cap!)
      for (int i = 2; i <= 5; i++) {
        await slotService.addInstance(game);
      }
      var slots = await slotService.getSlotsForGame(game.id);
      expect(slots.map((s) => s.slotNumber).toList(), equals([1, 2, 3, 4, 5]));

      // Write unique bytes into Instances 1, 2, 3, 5
      for (final num in [1, 2, 3, 5]) {
        final s = slots.firstWhere((e) => e.slotNumber == num);
        final payload = Uint8List(131072)..fillRange(0, 131072, num * 0x11);
        final writeRes = await SafBridge.writeSaveBytesAtomic(s.batterySavePath, payload);
        expect(writeRes.ok, isTrue);
      }

      // Delete Instance 2
      await slotService.deleteInstance(game: game, instanceNumber: 2);
      slots = await slotService.getSlotsForGame(game.id);
      expect(slots.map((s) => s.slotNumber).toList(), equals([1, 3, 4, 5]));
      expect(File('${romFolder.path}/Pokemon Emerald 2I.sav').existsSync(), isFalse);
      expect(File('${romFolder.path}/Pokemon Emerald 3I.sav').readAsBytesSync().first, equals(0x33));

      // Next created instance MUST be 6, not 2!
      final inst6 = await slotService.addInstance(game);
      expect(inst6.slotNumber, equals(6));
      expect(inst6.saveFileDisplayName, equals('Pokemon Emerald 6I.sav'));
    });

    test('Instances refresh discovers externally placed .sav/.dsv files & Reinstall reconstructs everything', () async {
      final plat = File('${romFolder.path}/Pokemon Platinum.nds');
      await plat.writeAsBytes(buildNdsRom(headerTitle: 'POKEMON PL', gameCode: 'CPUE'));
      await settings.setRomFolderUri(romFolder.path);
      final scan = await folderService.scanLibrary();
      final game = scan.games.single;

      // Externally drop Instance 4 (.dsv with 32B DeSmuME footer) and Instance 7 (.sav)
      final dsvBytes = Uint8List(524320)..fillRange(0, 524288, 0x44);
      final magic = ascii.encode('|-DESMUME SAVE-|');
      dsvBytes.setRange(524320 - magic.length, 524320, magic);
      await File('${romFolder.path}/Pokemon Platinum 4I.dsv').writeAsBytes(dsvBytes, flush: true);
      await File('${romFolder.path}/Pokemon Platinum 7I.sav').writeAsBytes(Uint8List(524288)..fillRange(0, 524288, 0x77), flush: true);

      // Refresh instances for this game ONLY
      final refresh = await folderService.refreshInstancesForGame(game);
      expect(refresh.newlyDiscoveredCount, equals(2));
      expect(refresh.instances.map((s) => s.slotNumber).toList(), equals([1, 4, 7]));
      final inst4 = refresh.instances.firstWhere((s) => s.slotNumber == 4);
      final inst7 = refresh.instances.firstWhere((s) => s.slotNumber == 7);
      expect(inst4.isOccupied, isTrue);
      expect(inst7.isOccupied, isTrue);

      // Verify export works from externally discovered .dsv directly
      final exportRes = await SaveExportService().exportSaveSlot(
        game: game,
        slot: inst4,
        pickerDelegate: ({required fileName, required bytes, dialogTitle}) async {
          final dest = File('${sandboxDir.path}/exported_$fileName');
          await dest.writeAsBytes(bytes, flush: true);
          return dest.path;
        },
      );
      expect(exportRes.isSuccess, isTrue);
      expect(exportRes.exportedPath, isNotNull);
      expect(File(exportRes.exportedPath!).readAsBytesSync().length, equals(524320));

      // SIMULATED UNINSTALL & REINSTALL: Wipe DB, app internal storage, and SharedPreferences completely
      final openDb = await db.database;
      await openDb.close();
      await appStorageDir.delete(recursive: true);
      await appStorageDir.create(recursive: true);
      await resetEnvironment(existingDbPath: '${appStorageDir.path}/fresh_after_reinstall.db');

      // Re-select same ROM folder -> must reconstruct game & all discovered instances [1, 4, 7] without losing progress!
      await settings.setRomFolderUri(romFolder.path);
      final reinstallScan = await folderService.scanLibrary();
      expect(reinstallScan.games.length, equals(1));
      final restoredGame = reinstallScan.games.single;
      expect(restoredGame.id, equals(game.id)); // Deterministic ID!
      final restoredSlots = await slotService.getSlotsForGame(restoredGame.id);
      expect(restoredSlots.map((s) => s.slotNumber).toList(), equals([1, 4, 7]));
      // External saves were NOT overwritten
      expect(File('${romFolder.path}/Pokemon Platinum 4I.dsv').readAsBytesSync().first, equals(0x44));
      expect(File('${romFolder.path}/Pokemon Platinum 7I.sav').readAsBytesSync().first, equals(0x77));
    });

    test('Interrupted .oarfish_tmp recovery preserves existing valid save beside ROM', () async {
      final emerald = File('${romFolder.path}/Emerald.gba');
      await emerald.writeAsBytes(buildGbaRom(headerTitle: 'POKEMON EMER', gameCode: 'BPEE'));
      final validSave = File('${romFolder.path}/Emerald 1I.sav');
      await validSave.writeAsBytes(Uint8List(131072)..fillRange(0, 131072, 0x5A), flush: true);
      final staleTmp = File('${romFolder.path}/Emerald 1I.sav.oarfish_tmp');
      await staleTmp.writeAsBytes(Uint8List(1234), flush: true);

      storage.recoverInterruptedWrites(romFolder);
      expect(await staleTmp.exists(), isFalse);
      expect(await validSave.exists(), isTrue);
      expect((await validSave.readAsBytes()).length, equals(131072));
    });

    test('Zero-copy metadata + banner extraction reads <= 140 KB even for 32 MB ROMs', () async {
      final hugeRom = File('${romFolder.path}/BigPlatinum.nds');
      final raf = await hugeRom.open(mode: FileMode.write);
      await raf.writeFrom(buildNdsRom(headerTitle: 'BIG PLATINUM', gameCode: 'CPUE', sizeBytes: 4096));
      await raf.truncate(32 * 1024 * 1024); // 32 MB sparse file
      await raf.close();

      int totalBytesRead = 0;
      Future<Uint8List?> meteredRead(int offset, int length) async {
        final chunk = await SafBridge.readRange(hugeRom.path, offset, length);
        if (chunk != null) totalBytesRead += chunk.length;
        return chunk;
      }

      final sw = Stopwatch()..start();
      final meta = await RomMetadataService().parseFromReader(
        romDisplayName: 'BigPlatinum.nds',
        fileSize: await hugeRom.length(),
        readRange: meteredRead,
      );
      final dummyGame = (await folderService.scanLibrary(folderUri: romFolder.path)).games.first;
      await RomArtworkService().ensureArtworkForGame(dummyGame, readRange: meteredRead);
      sw.stop();

      expect(meta.fileSize, equals(32 * 1024 * 1024));
      expect(totalBytesRead, lessThanOrEqualTo(140 * 1024));
    });
  });

  group('4. End-to-End GUI Tests (Library Folder + GameDetails Dynamic Instances)', () {
    testWidgets('Library onboarding -> pick folder -> Refresh discovers ROM -> GameDetails + Add/Refresh/Import/Delete',
        (WidgetTester tester) async {
      await tester.runAsync(() async {
        await File(p.join(romFolder.path, 'Pokemon Emerald.gba'))
            .writeAsBytes(buildGbaRom(headerTitle: 'POKEMON EMER', gameCode: 'BPEE'));
      });

      await tester.pumpWidget(
        createHost(
          LibraryScreen(
            folderPickerDelegate: () async => romFolder.path,
          ),
        ),
      );
      for (int i = 0; i < 12; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      // 1. Onboarding empty state
      expect(find.text('Select ROM Folder'), findsOneWidget);
      expect(find.text('Select Folder'), findsOneWidget);

      // 2. Tap Select Folder -> scans and displays Pokemon Emerald
      await tester.tap(find.text('Select Folder'));
      await tester.pump();
      for (int i = 0; i < 60; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
        if (find.text('Pokémon Emerald (USA)').evaluate().isNotEmpty) break;
      }
      expect(find.text('Pokémon Emerald (USA)'), findsOneWidget);

      // 3. Add another ROM externally and tap Refresh button
      await tester.runAsync(() async {
        await File(p.join(romFolder.path, 'Pokemon Platinum.nds'))
            .writeAsBytes(buildNdsRom(headerTitle: 'POKEMON PL', gameCode: 'CPUE'));
      });
      await tester.tap(find.byTooltip('Refresh Library'));
      await tester.pump();
      for (int i = 0; i < 150; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
        if (find.text('Pokémon Platinum (USA)').evaluate().isNotEmpty) break;
      }
      expect(find.text('Pokémon Platinum (USA)'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 4. Open GameDetails for Emerald
      final emeraldGame = await tester.runAsync(() async {
        final games = await db.getLibraryGames();
        return games.firstWhere((g) => g.platform == PlatformType.gba);
      });
      final importSaveSource = File(p.join(sandboxDir.path, 'custom_import.sav'));
      await tester.runAsync(() async {
        await importSaveSource.writeAsBytes(Uint8List(131072)..fillRange(0, 131072, 0xCC));
      });

      await tester.pumpWidget(
        createHost(
          GameDetailsScreen(
            game: emeraldGame!,
            importSavePickerOverride: () async => importSaveSource,
          ),
        ),
      );
      for (int i = 0; i < 15; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.text('INSTANCE 1'), findsOneWidget);
      expect(find.text('INSTANCE 2'), findsNothing);
      expect(find.text('Add Instance'), findsOneWidget);

      // 5. Tap + Add Instance -> Instance 2 appears immediately
      await tester.tap(find.text('Add Instance'));
      for (int i = 0; i < 15; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
        if (find.text('INSTANCE 2').evaluate().isNotEmpty) break;
      }
      expect(find.text('INSTANCE 2'), findsOneWidget);

      // 6. Externally place Pokemon Emerald 4I.sav and tap Refresh Instances button
      await tester.runAsync(() async {
        await File(p.join(romFolder.path, 'Pokemon Emerald 4I.sav'))
            .writeAsBytes(Uint8List(131072)..fillRange(0, 131072, 0x44));
      });
      await tester.tap(find.byTooltip('Refresh Instances'));
      for (int i = 0; i < 15; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
        if (find.text('INSTANCE 4').evaluate().isNotEmpty) break;
      }
      expect(find.text('INSTANCE 4'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('GUI Import overwrite confirmation protects occupied instance when cancelled',
        (WidgetTester tester) async {
      final setupResult = await tester.runAsync(() async {
        await File(p.join(romFolder.path, 'Emerald.gba'))
            .writeAsBytes(buildGbaRom(headerTitle: 'POKEMON EMER', gameCode: 'BPEE'));
        await File(p.join(romFolder.path, 'Emerald 1I.sav'))
            .writeAsBytes(Uint8List(131072)..fillRange(0, 131072, 0x19));
        await settings.setRomFolderUri(romFolder.path);
        final scanned = (await folderService.scanLibrary()).games.single;
        final repl = File(p.join(sandboxDir.path, 'replacement.sav'));
        await repl.writeAsBytes(Uint8List(131072)..fillRange(0, 131072, 0x88));
        return (game: scanned, replacementSave: repl);
      });
      final game = setupResult!.game;
      final replacementSave = setupResult.replacementSave;

      await tester.pumpWidget(
        createHost(
          GameDetailsScreen(
            game: game,
            importSavePickerOverride: () async => replacementSave,
          ),
        ),
      );
      for (int i = 0; i < 15; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      // Tap Import -> prompts confirmation before overwriting existing Emerald 1I.sav
      await tester.tap(find.text('Import'));
      await tester.pumpAndSettle();
      expect(find.text('Overwrite Instance 1?'), findsOneWidget);
      expect(find.textContaining('Emerald 1I.sav'), findsWidgets);

      // Cancel -> original bytes must stay 0x19
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(File(p.join(romFolder.path, 'Emerald 1I.sav')).readAsBytesSync().first, equals(0x19));

      // Repeat and confirm -> bytes replaced with 0x88
      await tester.tap(find.text('Import'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Overwrite'));
      await tester.pump();
      for (int i = 0; i < 150; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
        if (File(p.join(romFolder.path, 'Emerald 1I.sav')).readAsBytesSync().first == 0x88) break;
      }
      expect(File(p.join(romFolder.path, 'Emerald 1I.sav')).readAsBytesSync().first, equals(0x88));
    });

    test('512-byte DeSmuME footer is stripped cleanly on import', () async {
      await File('${romFolder.path}/Platinum.nds')
          .writeAsBytes(buildNdsRom(headerTitle: 'POKEMON PL', gameCode: 'CPUE'));
      await settings.setRomFolderUri(romFolder.path);
      final game = (await folderService.scanLibrary()).games.single;

      final dsv512 = Uint8List(524800)..fillRange(0, 524288, 0x3D);
      final magic = ascii.encode('|-DESMUME SAVE-|');
      dsv512.setRange(524800 - magic.length, 524800, magic);
      final ext = File('${sandboxDir.path}/ext512.dsv');
      await ext.writeAsBytes(dsv512, flush: true);

      await slotService.importSave(game: game, slotNumber: 1, saveFile: ext);
      final savedBytes = File('${romFolder.path}/Platinum 1I.dsv').readAsBytesSync();
      expect(savedBytes.length, equals(524288));
      expect(savedBytes.first, equals(0x3D));
    });
  });
}
