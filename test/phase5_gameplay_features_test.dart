import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:pokemon/core/constants/app_constants.dart';
import 'package:pokemon/data/database/app_database.dart';
import 'package:pokemon/data/models/cheat_code.dart';
import 'package:pokemon/data/models/platform_type.dart';
import 'package:pokemon/data/models/save_backup.dart';
import 'package:pokemon/data/models/save_slot.dart';
import 'package:pokemon/data/storage/app_storage_manager.dart';
import 'package:pokemon/features/emulator/emulator_adapter_impl.dart';
import 'package:pokemon/services/backup_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory testDir;
  late AppStorageManager storage;
  late AppDatabase db;
  late BackupService backupService;

  setUp(() async {
    testDir = await Directory.systemTemp.createTemp('pokevault_feat_test_');
    storage = AppStorageManager();
    await storage.initialize(customBaseDir: testDir);

    db = AppDatabase();
    final testDb = await databaseFactoryFfi.openDatabase('${testDir.path}/features_test.db');
    await db.initForTesting(testDb);

    backupService = BackupService();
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

  group('1. Cheat Engine & Persistence', () {
    test('Persists and toggles Action Replay / GameShark cheats', () async {
      const dummyRomHash = 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';
      const cheat = CheatCode(
        id: 'cheat_1',
        gameHash: dummyRomHash,
        name: 'Infinite Master Balls',
        code: '02005230 0001',
        type: CheatType.actionReplay,
        isEnabled: true,
      );

      await db.insertCheat(cheat);
      final retrieved = await db.getCheatsForGame(dummyRomHash);
      expect(retrieved.length, equals(1));
      expect(retrieved.first.name, equals('Infinite Master Balls'));
      expect(retrieved.first.isEnabled, isTrue);

      // Toggle off
      final updated = retrieved.first.copyWith(isEnabled: false);
      await db.updateCheat(updated);
      final toggled = await db.getCheatsForGame(dummyRomHash);
      expect(toggled.first.isEnabled, isFalse);
    });
  });

  group('2. Fast-Forward Speed & Input Keymask', () {
    test('Fast-forward cycles speeds properly between 1x, 2x, and 4x', () {
      final core = PokeVaultCoreAdapter(platform: PlatformType.gba);
      expect(core.fastForwardSpeed, equals(1.0));

      core.setFastForward(2.0);
      expect(core.fastForwardSpeed, equals(2.0));

      core.setFastForward(4.0);
      expect(core.fastForwardSpeed, equals(4.0));

      // Clamps to max 8.0x
      core.setFastForward(16.0);
      expect(core.fastForwardSpeed, equals(8.0));
    });

    test('Input keymask bitfield math matches GBA and NDS specifications', () {
      final core = PokeVaultCoreAdapter(platform: PlatformType.nds);

      // Press A and B
      int mask = EmulatorKeys.a | EmulatorKeys.b;
      core.setInputKeys(mask);
      expect(core.currentKeyMask & EmulatorKeys.a, isNot(0));
      expect(core.currentKeyMask & EmulatorKeys.b, isNot(0));
      expect(core.currentKeyMask & EmulatorKeys.start, equals(0));

      // Press NDS X and Y
      mask |= (EmulatorKeys.x | EmulatorKeys.y);
      core.setInputKeys(mask);
      expect(core.currentKeyMask & EmulatorKeys.x, isNot(0));
      expect(core.currentKeyMask & EmulatorKeys.y, isNot(0));
    });
  });

  group('3. Backup & Safety Checkpoint Workflow', () {
    test('Checkpoints save before dangerous operations without overwriting backups', () async {
      await storage.ensureGameDirectories('game_1');
      final saveFile = storage.getSaveSlotFile('game_1', 2);
      final dummySaveBytes = Uint8List(AppConstants.gbaPokemonSaveSize);
      dummySaveBytes[0] = 0x42;
      await storage.atomicWriteBytes(saveFile, dummySaveBytes);

      final slot = SaveSlot(
        id: 'game_1_slot_2',
        gameId: 'game_1',
        slotNumber: 2,
        batterySavePath: saveFile.path,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
        isOccupied: true,
      );

      final database = await db.database;
      await database.insert('games', {
        'id': 'game_1',
        'title': 'Test Game',
        'platform': 'gba',
        'rom_path': '${testDir.path}/dummy.gba',
        'rom_hash': 'dummy_hash',
        'file_size': 1000,
        'created_at': DateTime.now().toIso8601String(),
        'is_in_library': 1,
      });

      await database.insert('save_slots', slot.toMap());

      final backup = await backupService.createBackup(
        slotId: 'game_1_slot_2',
        backupType: BackupType.manual,
      );

      expect(backup, isNotNull);
      expect(backup!.slotId, equals('game_1_slot_2'));
      expect(backup.fileSize, equals(AppConstants.gbaPokemonSaveSize));
      expect(await File(backup.filePath).exists(), isTrue);
    });
  });
}
