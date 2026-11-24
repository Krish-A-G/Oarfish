import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pokemon/core/theme/app_motion.dart';
import 'package:pokemon/core/theme/app_theme.dart';
import 'package:pokemon/data/database/app_database.dart';
import 'package:pokemon/data/models/game.dart';
import 'package:pokemon/data/models/platform_type.dart';
import 'package:pokemon/data/models/save_slot.dart';
import 'package:pokemon/data/storage/app_storage_manager.dart';
import 'package:pokemon/features/emulator/emulator_screen.dart';
import 'package:pokemon/features/settings/settings_screen.dart';
import 'package:pokemon/main.dart';
import 'package:pokemon/services/rom_import_service.dart';
import 'package:pokemon/widgets/app_loading_indicator.dart';
import 'package:pokemon/widgets/import_progress_modal.dart';
import 'package:pokemon/widgets/pressable_scale.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory testDir;
  late AppStorageManager storage;
  late AppDatabase db;

  final testGame = Game(
    id: 'game_motion_test',
    title: 'Pokémon Platinum',
    romPath: '',
    romHash: 'romhash_platinum',
    platform: PlatformType.nds,
    fileSize: 134217728,
    createdAt: DateTime.now(),
    lastPlayedAt: DateTime.now(),
  );

  setUp(() async {
    testDir = await Directory.systemTemp.createTemp('pokevault_motion_test_');
    storage = AppStorageManager();
    await storage.initialize(customBaseDir: testDir);

    db = AppDatabase();
    final testDb = await databaseFactoryFfi.openDatabase('${testDir.path}/motion_test.db');
    await db.initForTesting(testDb);

    await storage.ensureGameDirectories(testGame.id);
    await db.insertGame(testGame);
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

  group('1. Motion Tokens & Route Transitions', () {
    test('Motion durations and curves match design guidelines', () {
      expect(AppMotion.durationFast, equals(const Duration(milliseconds: 140)));
      expect(AppMotion.durationMedium, equals(const Duration(milliseconds: 220)));
      expect(AppMotion.durationNavigation, equals(const Duration(milliseconds: 260)));
      expect(AppMotion.durationBootFade, equals(const Duration(milliseconds: 200)));

      expect(AppMotion.curveEnter, equals(Curves.easeOutCubic));
      expect(AppMotion.curveExit, equals(Curves.easeInCubic));
      expect(AppMotion.curveStandard, equals(Curves.easeInOutCubic));
    });

    test('AppMotion.createPageRoute builds route with slide and fade', () {
      final route = AppMotion.createPageRoute(
        page: const Scaffold(body: Text('Target Page')),
      );

      expect(route, isA<PageRouteBuilder>());
      expect(route.transitionDuration, equals(AppMotion.durationNavigation));
      expect(route.reverseTransitionDuration, equals(AppMotion.durationMedium));
    });
  });

  group('2. PressableScale Micro-Interaction Widget', () {
    testWidgets('Scales down on pointer down and returns to 1.0 on tap up', (WidgetTester tester) async {
      bool tapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: PressableScale(
                onTap: () => tapped = true,
                pressedScale: 0.95,
                child: const SizedBox(
                  width: 100,
                  height: 50,
                  child: Text('Press Me'),
                ),
              ),
            ),
          ),
        ),
      );

      final animatedScaleFinder = find.byType(AnimatedScale);
      expect(animatedScaleFinder, findsOneWidget);

      AnimatedScale animatedScale = tester.widget(animatedScaleFinder);
      expect(animatedScale.scale, equals(1.0));

      // Press down
      final gesture = await tester.startGesture(tester.getCenter(find.text('Press Me')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 140));

      animatedScale = tester.widget(animatedScaleFinder);
      expect(animatedScale.scale, equals(0.95));

      // Release
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 140));

      animatedScale = tester.widget(animatedScaleFinder);
      expect(animatedScale.scale, equals(1.0));
      expect(tapped, isTrue);
    });
  });

  group('3. Standardized Loading & Progress Components', () {
    testWidgets('AppLoadingIndicator renders with label and sublabel without overflow', (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: AppLoadingIndicator(
                size: LoadingSize.large,
                label: 'Loading Pokémon Storm Silver',
                sublabel: 'Reading save slot 1...',
              ),
            ),
          ),
        ),
      );

      expect(find.text('Loading Pokémon Storm Silver'), findsOneWidget);
      expect(find.text('Reading save slot 1...'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ImportProgressModal renders all stages without overflow', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      for (final stage in RomImportStage.values) {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            home: Scaffold(
              body: ImportProgressModal(
                stage: stage,
                statusText: 'Processing stage: ${stage.name}',
                fileName: 'Pokemon_Platinum.nds',
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('Pokemon_Platinum.nds'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });
  });

  group('4. Game Launch Booting Overlay Experience', () {
    testWidgets('EmulatorScreen displays boot overlay with minimal loading indicator', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final slot = SaveSlot(
        id: 'slot_motion_1',
        gameId: testGame.id,
        slotNumber: 1,
        batterySavePath: storage.getSaveSlotFile(testGame.id, 1).path,
        isOccupied: true,
        playtimeSeconds: 100,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: EmulatorScreen(game: testGame, slot: slot),
        ),
      );
      await tester.pump();

      // Boot overlay is visible during initialization
      expect(find.text('Pokémon Platinum'), findsWidgets);
      expect(find.text('Slot 1 • Initializing core...'), findsOneWidget);
      expect(find.byType(AppLoadingIndicator), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('5. Global Shell Navigation Motion', () {
    testWidgets('MainNavigationShell smoothly transitions between Library and Settings tabs', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(const PokeVaultApp());

      await tester.runAsync(() async {
        await Future.delayed(const Duration(milliseconds: 300));
      });
      await tester.pump();

      // Starts on Library tab
      expect(find.text('Oarfish'), findsOneWidget);

      // Tap Settings tab
      await tester.tap(find.text('Settings'));
      await tester.pump();
      await tester.pump(AppMotion.durationMedium);

      await tester.runAsync(() async {
        await Future.delayed(const Duration(milliseconds: 200));
      });
      await tester.pump();
      expect(find.byType(SettingsScreen), findsOneWidget);

      // Return to Library
      await tester.tap(find.text('Library'));
      await tester.pump();
      await tester.pump(AppMotion.durationMedium);

      await tester.runAsync(() async {
        await Future.delayed(const Duration(milliseconds: 200));
      });
      await tester.pump();
      expect(find.text('Oarfish'), findsOneWidget);

      expect(tester.takeException(), isNull);
    });
  });
}
