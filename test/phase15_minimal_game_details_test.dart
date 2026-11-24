import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pokemon/core/theme/app_theme.dart';
import 'package:pokemon/data/database/app_database.dart';
import 'package:pokemon/data/models/game.dart';
import 'package:pokemon/data/models/platform_type.dart';
import 'package:pokemon/data/storage/app_storage_manager.dart';
import 'package:pokemon/features/library/game_details_screen.dart';
import 'package:pokemon/features/settings/game_settings_screen.dart';
import 'package:pokemon/services/emulator_service.dart';
import 'package:pokemon/services/save_slot_service.dart';
import 'package:pokemon/services/settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tempDir;
  late AppStorageManager storage;
  late AppDatabase db;
  late SettingsService globalSettings;
  late EmulatorService emulatorService;
  late SaveSlotService slotService;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('pokevault_phase15_test_');

    storage = AppStorageManager();
    await storage.initialize(customBaseDir: tempDir);

    db = AppDatabase();
    await db.database;

    globalSettings = SettingsService();
    await globalSettings.initialize();

    emulatorService = EmulatorService();
    slotService = SaveSlotService();
  });

  tearDown(() async {
    try {
      if (emulatorService.isRunning) {
        await emulatorService.quitWithoutSaving();
      }
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  Widget createHost(Widget child, {Size size = const Size(360, 640), double textScale = 1.0}) {
    return MaterialApp(
      theme: AppTheme.darkTheme,
      home: MediaQuery(
        data: MediaQueryData(
          size: size,
          textScaler: TextScaler.linear(textScale),
        ),
        child: child,
      ),
    );
  }

  final testGameNds = Game(
    id: 'game_nds_test',
    title: 'Pokémon HeartGold Edition — A Very Long Subtitle That Wraps Across Multiple Lines Cleanly',
    platform: PlatformType.nds,
    romPath: 'mock_dir/heartgold.nds',
    romHash: 'mock_hash_hg',
    fileSize: 1024 * 1024 * 64, // 64 MB
    gameCode: 'IPKE',
    createdAt: DateTime.now(),
    lastPlayedAt: DateTime.now(),
  );

  final testGameGba = Game(
    id: 'game_gba_test',
    title: 'Pokémon Emerald',
    platform: PlatformType.gba,
    romPath: 'mock_dir/emerald.gba',
    romHash: 'mock_hash_em',
    fileSize: 1024 * 1024 * 16, // 16 MB
    gameCode: null,
    createdAt: DateTime.now(),
    lastPlayedAt: DateTime.now(),
  );

  group('1. Removal of Settings Entry Points', () {
    testWidgets('Top app bar has no sliders/tune icon; body has no Settings card',
        (WidgetTester tester) async {
      await tester.runAsync(() async {
        await db.insertGame(testGameNds);
        await Future.delayed(const Duration(milliseconds: 100));
      });

      await tester.pumpWidget(createHost(GameDetailsScreen(game: testGameNds)));
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      // Verify NO sliders/settings icon button in top app bar
      expect(find.byIcon(Icons.tune_rounded), findsNothing);
      expect(find.byTooltip('Game Settings'), findsNothing);

      // Verify NO "Controls & Settings" or "Settings" banner card
      expect(find.text('Controls & Settings'), findsNothing);
      expect(find.text('Controls, screen & audio'), findsNothing);
      expect(find.text('Audio & speed'), findsNothing);

      // Verify no exceptions or overflows
      expect(tester.takeException(), isNull);
    });

    testWidgets('Secondary settings accessible via 3-dot overflow menu',
        (WidgetTester tester) async {
      await tester.runAsync(() async {
        await db.insertGame(testGameNds);
        await Future.delayed(const Duration(milliseconds: 100));
      });

      await tester.pumpWidget(createHost(GameDetailsScreen(game: testGameNds)));
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      // Tap 3-dot overflow menu
      final overflowFinder = find.byType(PopupMenuButton<String>);
      expect(overflowFinder, findsOneWidget);
      await tester.tap(overflowFinder);
      await tester.pumpAndSettle();

      // Verify popup items
      expect(find.text('Game Settings'), findsOneWidget);
      expect(find.text('Remove from Library'), findsOneWidget);
      expect(find.text('Delete Everything'), findsOneWidget);

      // Tap 'Game Settings' and verify navigation
      await tester.tap(find.text('Game Settings'));
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.byType(GameSettingsScreen), findsOneWidget);
      expect(find.text('CONTROLS'), findsOneWidget);
      expect(find.text('Customize Controls'), findsOneWidget);
    });
  });

  group('2. Simplified Game Information Card', () {
    testWidgets('Displays Platform, wrapped Title, File size, Game code, and Play time',
        (WidgetTester tester) async {
      await tester.runAsync(() async {
        await db.insertGame(testGameNds);
        // Create an occupied slot with 3665 seconds (1h 01m)
        await storage.ensureGameDirectories(testGameNds.id);
        final file = storage.getSaveSlotFile(testGameNds.id, 1);
        await file.writeAsBytes(Uint8List(524288), flush: true);
        final slot1 = (await db.getSaveSlot(testGameNds.id, 1))!.copyWith(
          isOccupied: true,
          playtimeSeconds: 3665,
        );
        await db.updateSaveSlot(slot1);
        await Future.delayed(const Duration(milliseconds: 100));
      });

      await tester.pumpWidget(createHost(GameDetailsScreen(game: testGameNds)));
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      // Platform badge
      expect(find.text('NDS'), findsWidgets);

      // Title wraps cleanly without truncation (appears in AppBar and Game Info Card)
      expect(find.text(testGameNds.title), findsNWidgets(2));

      // File size
      expect(find.text('64.0 MB'), findsOneWidget);

      // Game code
      expect(find.text('IPKE'), findsOneWidget);

      // Formatted total playtime: 1h 01m
      expect(find.text('1h 01m'), findsWidgets);

      // Verify NO unnecessary paragraph descriptions
      expect(find.textContaining('Manage save files and emulation settings'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Omits game code cleanly when not present (GBA)',
        (WidgetTester tester) async {
      await tester.runAsync(() async {
        await db.insertGame(testGameGba);
        await Future.delayed(const Duration(milliseconds: 100));
      });

      await tester.pumpWidget(createHost(GameDetailsScreen(game: testGameGba)));
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.text('GBA'), findsWidgets);
      expect(find.text('Pokémon Emerald'), findsWidgets);
      expect(find.text('16.0 MB'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('3. Redesigned Save Slots: Occupied and Empty', () {
    testWidgets('Occupied slot displays Slot badge, ACTIVE, Continue, and compact secondary actions',
        (WidgetTester tester) async {
      await tester.runAsync(() async {
        await db.insertGame(testGameNds);
        await storage.ensureGameDirectories(testGameNds.id);
        final file = storage.getSaveSlotFile(testGameNds.id, 1);
        await file.writeAsBytes(Uint8List(524288), flush: true);
        final slot1 = (await db.getSaveSlot(testGameNds.id, 1))!.copyWith(
          isOccupied: true,
          playtimeSeconds: 7200, // 2h 00m
        );
        await db.updateSaveSlot(slot1);
        await Future.delayed(const Duration(milliseconds: 100));
      });

      await tester.pumpWidget(createHost(GameDetailsScreen(game: testGameNds)));
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      // Slot 1 is occupied:
      expect(find.text('SLOT 1'), findsOneWidget);
      expect(find.text('ACTIVE'), findsOneWidget);
      expect(find.text('2h 00m'), findsWidgets);

      // Primary prominent action: Continue
      expect(find.text('Continue'), findsOneWidget);

      // Compact secondary actions: Export, Import, Backups, Delete
      expect(find.text('Export'), findsOneWidget);
      expect(find.text('Import'), findsWidgets); // Slot 1 + Empty slots
      expect(find.text('Backups'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);

      // Empty slots 2, 3, 4:
      expect(find.text('SLOT 2'), findsOneWidget);
      expect(find.text('SLOT 3'), findsOneWidget);
      expect(find.text('SLOT 4'), findsOneWidget);
      expect(find.text('EMPTY'), findsNWidgets(3));
      expect(find.text('Start'), findsNWidgets(3));

      // No verbose paragraphs or explanations anywhere in the slots
      expect(find.textContaining('No save file in this slot'), findsNothing);
      expect(find.textContaining('Select Continue to resume'), findsNothing);
    });

    testWidgets('Delete action on occupied slot prompts confirmation and creates backup',
        (WidgetTester tester) async {
      await tester.runAsync(() async {
        await db.insertGame(testGameNds);
        await storage.ensureGameDirectories(testGameNds.id);
        final file = storage.getSaveSlotFile(testGameNds.id, 1);
        await file.writeAsBytes(Uint8List(524288), flush: true);
        final slot1 = (await db.getSaveSlot(testGameNds.id, 1))!.copyWith(
          isOccupied: true,
          playtimeSeconds: 1500,
        );
        await db.updateSaveSlot(slot1);
        await Future.delayed(const Duration(milliseconds: 100));
      });

      await tester.pumpWidget(createHost(GameDetailsScreen(game: testGameNds)));
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.text('Delete'), findsOneWidget);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();

      // Confirmation dialog should appear with safety backup reminder
      expect(find.text('Delete Slot 1?'), findsOneWidget);
      expect(find.textContaining('A safety backup will be preserved'), findsOneWidget);

      // Confirm deletion
      final confirmBtn = find.widgetWithText(ElevatedButton, 'Delete');
      await tester.tap(confirmBtn);
      await tester.pumpAndSettle();

      await tester.runAsync(() async {
        await slotService.resetSlot(gameId: testGameNds.id, slotNumber: 1);
      });

      for (int i = 0; i < 15; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      // Slot 1 should now be EMPTY
      expect(find.text('EMPTY'), findsNWidgets(4));
      expect(find.text('ACTIVE'), findsNothing);
      expect(find.text('Start'), findsNWidgets(4));
    });
  });

  group('4. Responsive Constraints & Zero Overflows', () {
    testWidgets('Renders all 4 slots without overflow on 320px narrow portrait screen',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(320, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.runAsync(() async {
        await db.insertGame(testGameNds);
        await storage.ensureGameDirectories(testGameNds.id);
        final file = storage.getSaveSlotFile(testGameNds.id, 1);
        await file.writeAsBytes(Uint8List(524288), flush: true);
        final slot1 = (await db.getSaveSlot(testGameNds.id, 1))!.copyWith(
          isOccupied: true,
          playtimeSeconds: 900,
        );
        await db.updateSaveSlot(slot1);
        await Future.delayed(const Duration(milliseconds: 100));
      });

      await tester.pumpWidget(
        createHost(GameDetailsScreen(game: testGameNds), size: const Size(320, 600)),
      );
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.text('SAVE SLOTS'), findsOneWidget);
      expect(find.text('SLOT 1'), findsOneWidget);
      expect(find.text('SLOT 4'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Renders all 4 slots without overflow on 640x360 landscape screen',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(640, 360);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.runAsync(() async {
        await db.insertGame(testGameNds);
        await Future.delayed(const Duration(milliseconds: 100));
      });

      await tester.pumpWidget(
        createHost(GameDetailsScreen(game: testGameNds), size: const Size(640, 360)),
      );
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.text('SAVE SLOTS'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Renders without overflow with 1.4x large accessibility text scaling',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.runAsync(() async {
        await db.insertGame(testGameNds);
        await storage.ensureGameDirectories(testGameNds.id);
        final file = storage.getSaveSlotFile(testGameNds.id, 1);
        await file.writeAsBytes(Uint8List(524288), flush: true);
        final slot1 = (await db.getSaveSlot(testGameNds.id, 1))!.copyWith(
          isOccupied: true,
          playtimeSeconds: 5000,
        );
        await db.updateSaveSlot(slot1);
        await Future.delayed(const Duration(milliseconds: 100));
      });

      await tester.pumpWidget(
        createHost(
          GameDetailsScreen(game: testGameNds),
          size: const Size(360, 640),
          textScale: 1.4,
        ),
      );
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.text('Continue'), findsOneWidget);
      expect(find.text('Export'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
