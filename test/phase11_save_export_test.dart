import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pokemon/core/theme/app_theme.dart';
import 'package:pokemon/data/database/app_database.dart';
import 'package:pokemon/data/models/game.dart';
import 'package:pokemon/data/models/platform_type.dart';
import 'package:pokemon/data/models/save_slot.dart';
import 'package:pokemon/data/storage/app_storage_manager.dart';
import 'package:pokemon/features/emulator/emulator_adapter.dart';
import 'package:pokemon/features/library/game_details_screen.dart';
import 'package:pokemon/services/emulator_service.dart';
import 'package:pokemon/services/native_emulator_bridge.dart';
import 'package:pokemon/services/save_export_service.dart';
import 'package:pokemon/services/save_manager_service.dart';
import 'package:pokemon/services/save_slot_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Mock EmulatorCoreAdapter for testing live synchronization
class MockLiveEmulatorCore implements EmulatorCoreAdapter {
  bool _isRunning = true;
  bool _isPaused = false;
  Uint8List liveSram;
  bool saveBatteryCalled = false;
  String? lastSavedPath;

  MockLiveEmulatorCore({required this.liveSram});

  @override
  bool get isRunning => _isRunning;

  @override
  bool get isPaused => _isPaused;

  @override
  PlatformType get platform => PlatformType.nds;

  @override
  String get coreIdentifier => 'mock_melonds';

  @override
  String get coreVersion => '1.0';

  @override
  double get fastForwardSpeed => 1.0;

  @override
  int? get topTextureId => null;

  @override
  int? get bottomTextureId => null;

  @override
  Future<void> initialize({String? biosDir, String? saveDir, bool directBoot = true}) async {}

  @override
  Future<bool> loadRom(
    String romFilePath, {
    String? savPath,
    String? romDisplayName,
  }) async =>
      true;

  @override
  Future<void> start() async {
    _isRunning = true;
  }

  @override
  Future<void> pause() async {
    _isPaused = true;
  }

  @override
  Future<void> resume() async {
    _isPaused = false;
  }

  @override
  Future<void> reset() async {}

  @override
  Future<void> stop() async {
    _isRunning = false;
  }

  @override
  void setInputKeys(int keyMask) {}

  @override
  void setTouch(int x, int y, bool isTouching) {}

  @override
  void setFastForward(double multiplier) {}

  @override
  void setVolume(double volume) {}

  @override
  Future<bool> saveState(String destinationPath) async => true;

  @override
  Future<bool> loadState(String sourcePath) async => true;

  @override
  Future<bool> saveBattery(String destinationPath) async {
    saveBatteryCalled = true;
    lastSavedPath = destinationPath;
    final file = File(destinationPath);
    await file.writeAsBytes(liveSram, flush: true);
    return true;
  }

  @override
  Future<bool> loadBattery(String sourcePath) async => true;

  @override
  Future<void> release() async {
    _isRunning = false;
  }

  @override
  Stream<FrameData> get frameStream => const Stream.empty();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory testDir;
  late AppStorageManager storage;
  late AppDatabase db;
  late SaveExportService exportService;
  late SaveManagerService saveManagerService;
  late EmulatorService emulatorService;

  final testGameNds = Game(
    id: 'game_nds_test',
    title: 'Pokémon Storm Silver',
    romPath: '',
    romHash: 'romhash_storm_silver',
    platform: PlatformType.nds,
    fileSize: 67108864,
    createdAt: DateTime.now(),
    lastPlayedAt: DateTime.now(),
  );

  final testGameGba = Game(
    id: 'game_gba_test',
    title: 'Pokémon Emerald',
    romPath: '',
    romHash: 'romhash_emerald',
    platform: PlatformType.gba,
    fileSize: 16777216,
    createdAt: DateTime.now(),
    lastPlayedAt: DateTime.now(),
  );

  setUp(() async {
    testDir = await Directory.systemTemp.createTemp('pokevault_export_test_');
    storage = AppStorageManager();
    await storage.initialize(customBaseDir: testDir);

    db = AppDatabase();
    final testDb = await databaseFactoryFfi.openDatabase('${testDir.path}/export_test.db');
    await db.initForTesting(testDb);

    exportService = SaveExportService();
    saveManagerService = SaveManagerService();
    emulatorService = EmulatorService();

    await storage.ensureGameDirectories(testGameNds.id);
    await storage.ensureGameDirectories(testGameGba.id);
    await db.insertGame(testGameNds);
    await db.insertGame(testGameGba);
  });

  tearDown(() async {
    emulatorService.clearRunningForTesting();
    final database = await db.database;
    if (database.isOpen) {
      await database.close();
    }
    if (await testDir.exists()) {
      await testDir.delete(recursive: true);
    }
  });

  group('1. Dynamic Filename Generation', () {
    test('Sanitizes and normalizes game titles into standard .sav names', () {
      expect(
        SaveExportService.generateExportFileName(
          gameTitle: 'Pokémon Storm Silver',
          slotNumber: 1,
        ),
        equals('Pokemon_Storm_Silver_Slot_1.sav'),
      );

      expect(
        SaveExportService.generateExportFileName(
          gameTitle: 'Pokémon Emerald (GBA)',
          slotNumber: 2,
        ),
        equals('Pokemon_Emerald_GBA_Slot_2.sav'),
      );

      expect(
        SaveExportService.generateExportFileName(
          gameTitle: '   Fire Red: 2026 Edition!   ',
          slotNumber: 4,
        ),
        equals('Fire_Red_2026_Edition_Slot_4.sav'),
      );

      expect(
        SaveExportService.generateExportFileName(
          gameTitle: '???',
          slotNumber: 3,
        ),
        equals('Pokemon_Game_Slot_3.sav'),
      );
    });
  });

  group('2. Battery Save Export & Byte Integrity', () {
    test('1-3. Exports occupied Slot 1, verifies exact expected size and byte-for-byte equality', () async {
      // 1. Prepare 512KB NDS save file with deterministic test payload
      final slotFile = storage.getSaveSlotFile(testGameNds.id, 1);
      final rawSaveBytes = Uint8List(524288); // 512 KiB
      for (int i = 0; i < rawSaveBytes.length; i++) {
        rawSaveBytes[i] = (i % 256);
      }
      await slotFile.writeAsBytes(rawSaveBytes, flush: true);

      final slot = (await db.getSaveSlot(testGameNds.id, 1))!.copyWith(
        isOccupied: true,
        playtimeSeconds: 3600,
      );
      await db.updateSaveSlot(slot);

      Uint8List? capturedBytes;
      String? capturedFileName;

      final result = await exportService.exportSaveSlot(
        game: testGameNds,
        slot: slot,
        pickerDelegate: ({required fileName, required bytes, dialogTitle}) async {
          capturedBytes = bytes;
          capturedFileName = fileName;
          // Simulate SAF saving to a destination path
          final exportDest = File('${testDir.path}/$fileName');
          await exportDest.writeAsBytes(bytes);
          return exportDest.path;
        },
      );

      // Verify result status
      expect(result.isSuccess, isTrue);
      expect(result.fileName, equals('Pokemon_Storm_Silver_Slot_1.sav'));
      expect(capturedFileName, equals('Pokemon_Storm_Silver_Slot_1.sav'));

      // Verify size matches expected standard NDS save (524,288 bytes)
      expect(result.byteCount, equals(524288));
      expect(capturedBytes, isNotNull);
      expect(capturedBytes!.length, equals(524288));

      // Verify byte-for-byte comparison against internal save
      expect(capturedBytes, equals(rawSaveBytes));
      final sourceHash = await storage.computeSha256(slotFile);
      final exportedHash = storage.computeBytesSha256(capturedBytes!);
      expect(exportedHash, equals(sourceHash));
    });

    test('4. Exports all four instances independently with strict instance isolation', () async {
      final slotService = SaveSlotService();
      for (int i = 2; i <= 4; i++) {
        await slotService.addInstance(testGameNds);
      }

      final slots = <SaveSlot>[];
      final slotPayloads = <int, Uint8List>{};

      for (int slotNum = 1; slotNum <= 4; slotNum++) {
        final existing = (await db.getSaveSlot(testGameNds.id, slotNum))!;
        final slotFile = File(existing.batterySavePath);
        await slotFile.parent.create(recursive: true);
        // Each instance gets unique fill byte (0x11, 0x22, 0x33, 0x44)
        final payload = Uint8List(524288);
        final markerByte = slotNum * 0x11;
        payload.fillRange(0, payload.length, markerByte);
        await slotFile.writeAsBytes(payload, flush: true);
        slotPayloads[slotNum] = payload;

        final slot = existing.copyWith(
          isOccupied: true,
          playtimeSeconds: slotNum * 1000,
        );
        await db.updateSaveSlot(slot);
        slots.add(slot);
      }

      // Export each instance independently and verify payload isolation
      for (final slot in slots) {
        Uint8List? exportedBytes;
        final result = await exportService.exportSaveSlot(
          game: testGameNds,
          slot: slot,
          pickerDelegate: ({required fileName, required bytes, dialogTitle}) async {
            exportedBytes = bytes;
            return '/mock/path/$fileName';
          },
        );

        expect(result.isSuccess, isTrue);
        expect(exportedBytes, isNotNull);
        expect(exportedBytes!.length, equals(524288));

        // Ensure this export contains ONLY this instance's payload
        final expectedFill = slot.slotNumber * 0x11;
        expect(exportedBytes![0], equals(expectedFill));
        expect(exportedBytes![524287], equals(expectedFill));
        expect(exportedBytes, equals(slotPayloads[slot.slotNumber]));
      }
    });

    test('5. Handles user cancellation without error or data alteration', () async {
      final slotFile = storage.getSaveSlotFile(testGameNds.id, 1);
      final initialBytes = Uint8List(524288)..fillRange(0, 524288, 0xAA);
      await slotFile.writeAsBytes(initialBytes, flush: true);

      final slot = (await db.getSaveSlot(testGameNds.id, 1))!.copyWith(
        isOccupied: true,
        playtimeSeconds: 500,
      );
      await db.updateSaveSlot(slot);

      // Picker delegate returns null when user cancels
      final result = await exportService.exportSaveSlot(
        game: testGameNds,
        slot: slot,
        pickerDelegate: ({required fileName, required bytes, dialogTitle}) async => null,
      );

      expect(result.isCancelled, isTrue);
      expect(result.isSuccess, isFalse);
      expect(result.status, equals(SaveExportStatus.cancelled));

      // Internal save file remains intact
      final currentBytes = await slotFile.readAsBytes();
      expect(currentBytes, equals(initialBytes));
    });

    test('6. Exports safely while game is running by synchronizing with emulator thread', () async {
      final slotFile = storage.getSaveSlotFile(testGameNds.id, 1);
      // Disk currently has old save
      final oldDiskBytes = Uint8List(524288)..fillRange(0, 524288, 0x10);
      await slotFile.writeAsBytes(oldDiskBytes, flush: true);

      final slot = (await db.getSaveSlot(testGameNds.id, 1))!.copyWith(
        isOccupied: true,
        playtimeSeconds: 500,
      );
      await db.updateSaveSlot(slot);

      // In-memory SRAM has new progress (0x99)
      final liveSram = Uint8List(524288)..fillRange(0, 524288, 0x99);
      final mockCore = MockLiveEmulatorCore(liveSram: liveSram);

      // Register live running game in EmulatorService
      emulatorService.setRunningForTesting(testGameNds, slot, mockCore);
      expect(emulatorService.isSlotRunning(testGameNds.id, 1), isTrue);

      Uint8List? exportedBytes;
      final result = await exportService.exportSaveSlot(
        game: testGameNds,
        slot: slot,
        pickerDelegate: ({required fileName, required bytes, dialogTitle}) async {
          exportedBytes = bytes;
          return '/mock/path/$fileName';
        },
      );

      // Verify safe synchronization occurred: saveBattery was called on core before export
      expect(mockCore.saveBatteryCalled, isTrue);
      expect(mockCore.lastSavedPath, equals(slotFile.path));

      // Verify the exported bytes contain the up-to-date in-memory data
      expect(result.isSuccess, isTrue);
      expect(exportedBytes, isNotNull);
      expect(exportedBytes![0], equals(0x99));
      expect(exportedBytes, equals(liveSram));
    });

    test('7-8. Re-imports exported file and verifies game recognizes existing progress', () async {
      // 1. Create original save data
      final originalBytes = Uint8List(524288);
      for (int i = 0; i < 524288; i++) {
        originalBytes[i] = (i * 7) % 256;
      }

      final slotFile = storage.getSaveSlotFile(testGameNds.id, 1);
      await slotFile.writeAsBytes(originalBytes, flush: true);

      final slot = (await db.getSaveSlot(testGameNds.id, 1))!.copyWith(
        isOccupied: true,
        playtimeSeconds: 7200,
      );
      await db.updateSaveSlot(slot);

      // 2. Export file
      late File exportedFile;
      final exportResult = await exportService.exportSaveSlot(
        game: testGameNds,
        slot: slot,
        pickerDelegate: ({required fileName, required bytes, dialogTitle}) async {
          exportedFile = File('${testDir.path}/$fileName');
          await exportedFile.writeAsBytes(bytes);
          return exportedFile.path;
        },
      );
      expect(exportResult.isSuccess, isTrue);

      // 3. Create Instance 2 and import exported file into instance 2
      await SaveSlotService().addInstance(testGameNds);
      final importSuccess = await saveManagerService.importSaveIntoSlot(
        gameId: testGameNds.id,
        slotNumber: 2,
        sourceSaveFile: exportedFile,
        platform: PlatformType.nds,
      );
      expect(importSuccess, isTrue);

      // 4. Verify game progress loads identically in instance 2
      final slot2 = (await db.getSaveSlot(testGameNds.id, 2))!;
      final importedSlotFile = File(slot2.batterySavePath);
      expect(await importedSlotFile.exists(), isTrue);
      expect(await importedSlotFile.length(), equals(524288));

      final importedBytes = await importedSlotFile.readAsBytes();
      expect(importedBytes, equals(originalBytes));

      final validation = await saveManagerService.validateSaveFile(
        importedSlotFile,
        PlatformType.nds,
      );
      expect(validation.isValid, isTrue);
    });

    test('9. Error handling: rejects empty, non-existent, and invalid save files gracefully', () async {
      final slotService = SaveSlotService();
      await slotService.addInstance(testGameNds);
      await slotService.addInstance(testGameNds);
      await slotService.addInstance(testGameNds);

      // Empty instance
      final emptySlot = (await db.getSaveSlot(testGameNds.id, 3))!;

      final emptyResult = await exportService.exportSaveSlot(
        game: testGameNds,
        slot: emptySlot,
      );
      expect(emptyResult.isFailure, isTrue);
      expect(emptyResult.errorMessage, contains('Cannot export an empty'));

      // Occupied instance but missing file on disk
      final missingFileSlot = (await db.getSaveSlot(testGameNds.id, 4))!.copyWith(
        isOccupied: true,
        batterySavePath: '${testDir.path}/non_existent.sav',
      );
      final missingResult = await exportService.exportSaveSlot(
        game: testGameNds,
        slot: missingFileSlot,
      );
      expect(missingResult.isFailure, isTrue);
      expect(missingResult.errorMessage, contains('not found'));

      // 0-byte file
      final zeroByteFile = storage.getSaveSlotFile(testGameNds.id, 4);
      await zeroByteFile.parent.create(recursive: true);
      await zeroByteFile.writeAsBytes(Uint8List(0), flush: true);
      final zeroByteSlot = (await db.getSaveSlot(testGameNds.id, 4))!.copyWith(
        isOccupied: true,
        batterySavePath: zeroByteFile.path,
      );
      final zeroResult = await exportService.exportSaveSlot(
        game: testGameNds,
        slot: zeroByteSlot,
      );
      expect(zeroResult.isFailure, isTrue);
      expect(zeroResult.errorMessage, contains('0 bytes'));
    });
  });

  group('3. UI Integration & Save Slot Actions', () {
    testWidgets('Occupied slot displays Export Save button; empty slot does not', (WidgetTester tester) async {
      await tester.runAsync(() async {
        final slot1File = storage.getSaveSlotFile(testGameNds.id, 1);
        await slot1File.writeAsBytes(Uint8List(524288), flush: true);
        final slot1 = (await db.getSaveSlot(testGameNds.id, 1))!.copyWith(
          isOccupied: true,
          playtimeSeconds: 1200,
        );
        await db.updateSaveSlot(slot1);
        await SaveSlotService().addInstance(testGameNds);
        await Future.delayed(const Duration(milliseconds: 100));
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: GameDetailsScreen(game: testGameNds),
        ),
      );

      await tester.runAsync(() async {
        await Future.delayed(const Duration(milliseconds: 300));
      });
      await tester.pump();

      // "Export" must be visible on occupied slot
      expect(find.text('Export'), findsOneWidget);
      expect(find.text('Continue'), findsOneWidget);
      expect(find.text('Import'), findsWidgets);

      // Verify empty slot options
      expect(find.text('Start'), findsWidgets);
    });
  });
}
