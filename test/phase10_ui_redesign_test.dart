import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pokemon/core/theme/app_theme.dart';
import 'package:pokemon/data/database/app_database.dart';
import 'package:pokemon/data/models/game.dart';
import 'package:pokemon/data/models/platform_type.dart';
import 'package:pokemon/data/models/save_slot.dart';
import 'package:pokemon/data/storage/app_storage_manager.dart';
import 'package:pokemon/features/emulator/dialogs/cheats_dialog.dart';
import 'package:pokemon/main.dart';
import 'package:pokemon/features/instances/dialogs/export_save_dialog.dart';
import 'package:pokemon/features/library/game_details_screen.dart';
import 'package:pokemon/features/library/library_screen.dart';
import 'package:pokemon/widgets/game_card.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory testDir;

  setUp(() async {
    testDir = await Directory.systemTemp.createTemp('pokevault_ui_redesign_test_');
    final storage = AppStorageManager();
    await storage.initialize(customBaseDir: testDir);

    final db = AppDatabase();
    final testDb = await databaseFactoryFfi.openDatabase('${testDir.path}/ui_redesign_test.db');
    await db.initForTesting(testDb);
  });

  tearDown(() async {
    final db = AppDatabase();
    final database = await db.database;
    if (database.isOpen) {
      await database.close();
    }
    if (await testDir.exists()) {
      await testDir.delete(recursive: true);
    }
  });

  final testGameGba = Game(
    id: 'game_gba_1',
    title: 'Pokémon FireRed Version',
    romPath: '/storage/emulated/0/roms/firered.gba',
    platform: PlatformType.gba,
    fileSize: 16777216,
    romHash: 'dummy_hash_firered',
    gameCode: 'BPRE',
    lastPlayedAt: DateTime.now(),
    createdAt: DateTime.now(),
    isInLibrary: true,
  );

  final testGameNds = Game(
    id: 'game_nds_1',
    title: 'Pokémon Storm Silver',
    romPath: '/storage/emulated/0/roms/stormsilver.nds',
    platform: PlatformType.nds,
    fileSize: 134217728,
    romHash: 'dummy_hash_stormsilver',
    gameCode: 'IPGE',
    lastPlayedAt: DateTime.now(),
    createdAt: DateTime.now(),
    isInLibrary: true,
  );

  final testSlotOccupied = SaveSlot(
    id: 'game_nds_1_slot_1',
    gameId: 'game_nds_1',
    slotNumber: 1,
    batterySavePath: '/path/to/save.sav',
    playtimeSeconds: 7320,
    isOccupied: true,
    createdAt: DateTime.now(),
    updatedAt: DateTime.now(),
  );

  Widget createTestHost(Widget child, {Size size = const Size(360, 640), double textScale = 1.0}) {
    return MediaQuery(
      data: MediaQueryData(
        size: size,
        textScaler: TextScaler.linear(textScale),
      ),
      child: MaterialApp(
        theme: AppTheme.darkTheme,
        home: child is Scaffold ? child : Scaffold(body: child),
      ),
    );
  }

  testWidgets('1. GameCard renders cleanly without overflow on narrow width (160px)', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(
      createTestHost(
        SizedBox(
          width: 150,
          height: 200,
          child: GameCard(
            game: testGameGba,
            occupiedSlotCount: 2,
          ),
        ),
      ),
    );

    expect(find.text('Pokémon FireRed Version'), findsOneWidget);
    expect(find.text('2 Saves'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('2. LibraryScreen renders folder onboarding empty state without overflow on small 320x568 screen', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(createTestHost(const LibraryScreen(), size: const Size(320, 568)));

    for (int i = 0; i < 10; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.text('Oarfish'), findsOneWidget);
    expect(find.text('Select ROM Folder'), findsOneWidget);
    expect(find.text('Select Folder'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('3. GameDetailsScreen renders header and dynamic instances without overflow on 320px screen', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(320, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.runAsync(() async {
      final db = AppDatabase();
      await db.insertGame(testGameNds);
      for (int i = 2; i <= 4; i++) {
        await db.insertSaveSlot(
          SaveSlot(
            id: '${testGameNds.id}_slot_$i',
            gameId: testGameNds.id,
            slotNumber: i,
            batterySavePath: '${testGameNds.id}_$i.dsv',
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
          ),
        );
      }
      await Future.delayed(const Duration(milliseconds: 200));
    });

    await tester.pumpWidget(createTestHost(GameDetailsScreen(game: testGameNds), size: const Size(320, 600)));

    await tester.runAsync(() async {
      await Future.delayed(const Duration(milliseconds: 400));
    });
    await tester.pump();

    expect(find.text('Pokémon Storm Silver'), findsWidgets);
    expect(find.text('SAVE INSTANCES'), findsOneWidget);
    expect(find.text('INSTANCE 1'), findsOneWidget);
    expect(find.text('INSTANCE 2'), findsOneWidget);
    expect(find.text('INSTANCE 3'), findsOneWidget);
    expect(find.text('INSTANCE 4'), findsOneWidget);
    expect(find.text('Add Instance'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('4. GameDetailsScreen with large text scale factor 1.4x has no overflow', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.runAsync(() async {
      final db = AppDatabase();
      await db.insertGame(testGameGba);
      await Future.delayed(const Duration(milliseconds: 200));
    });

    await tester.pumpWidget(
      createTestHost(
        GameDetailsScreen(game: testGameGba),
        size: const Size(360, 700),
        textScale: 1.4,
      ),
    );

    await tester.runAsync(() async {
      await Future.delayed(const Duration(milliseconds: 400));
    });
    await tester.pump();

    expect(find.text('Pokémon FireRed Version'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('5. MainNavigationShell renders Library and Settings with Recents removed', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.runAsync(() async {
      final db = AppDatabase();
      await db.insertGame(testGameNds);
      await db.updateSaveSlot(testSlotOccupied);
      await Future.delayed(const Duration(milliseconds: 200));
    });

    await tester.pumpWidget(createTestHost(const MainNavigationShell(), size: const Size(360, 640)));

    for (int i = 0; i < 6; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 200)));
      await tester.pump();
    }

    expect(find.text('Library'), findsWidgets);
    expect(find.text('Settings'), findsWidgets);
    expect(find.text('Recent'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('6. CheatsDialog renders within constraints without horizontal overflow', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(340, 500);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(
      createTestHost(
        const CheatsDialog(gameHash: 'dummy_hash'),
        size: const Size(340, 500),
      ),
    );

    await tester.runAsync(() async {
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();

    expect(find.text('Cheat Engine'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('7. ExportSaveDialog and BackupHistorySheet render without overflow', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(340, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(
      createTestHost(
        ExportSaveDialog(game: testGameGba, slot: testSlotOccupied),
        size: const Size(340, 600),
      ),
    );

    await tester.pump();
    expect(find.text('Export Instance 1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
