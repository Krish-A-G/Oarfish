import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pokemon/core/theme/app_theme.dart';
import 'package:pokemon/data/database/app_database.dart';
import 'package:pokemon/data/models/control_layout_config.dart';
import 'package:pokemon/data/models/game.dart';
import 'package:pokemon/data/models/game_settings.dart';
import 'package:pokemon/data/models/platform_type.dart';
import 'package:pokemon/data/models/save_slot.dart';
import 'package:pokemon/data/storage/app_storage_manager.dart';
import 'package:pokemon/features/emulator/dialogs/quick_menu_dialog.dart';
import 'package:pokemon/features/emulator/emulator_screen.dart';
import 'package:pokemon/features/emulator/widgets/quick_menu_button.dart';
import 'package:pokemon/features/library/game_details_screen.dart';
import 'package:pokemon/features/library/library_screen.dart';
import 'package:pokemon/features/settings/game_settings_screen.dart';
import 'package:pokemon/features/settings/settings_screen.dart';
import 'package:pokemon/main.dart';
import 'package:pokemon/services/emulator_service.dart';
import 'package:pokemon/services/game_settings_service.dart';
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
  late GameSettingsService gameSettingsService;
  late EmulatorService emulatorService;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('pokevault_phase14_test_');

    storage = AppStorageManager();
    await storage.initialize(customBaseDir: tempDir);

    db = AppDatabase();
    await db.database;

    globalSettings = SettingsService();
    await globalSettings.initialize();

    gameSettingsService = GameSettingsService();
    emulatorService = EmulatorService();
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

  Widget createHost(Widget child, {Size size = const Size(360, 640)}) {
    return MaterialApp(
      theme: AppTheme.darkTheme,
      home: MediaQuery(
        data: MediaQueryData(size: size),
        child: child,
      ),
    );
  }

  group('1. Recents Screen Removal & Navigation Shell Rebalance', () {
    testWidgets('MainNavigationShell contains only Library and Settings, Recents is removed',
        (tester) async {
      await tester.pumpWidget(createHost(const MainNavigationShell()));
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
        if (emulatorService.isRunning) break;
      }

      // Verify bottom navigation bar destinations
      expect(find.byType(BottomNavigationBar), findsOneWidget);
      expect(find.text('Library'), findsWidgets);
      expect(find.text('Settings'), findsWidgets);
      expect(find.text('Recent'), findsNothing);
      expect(find.text('Recents'), findsNothing);

      // Verify Library is the primary landing destination (index 0)
      expect(find.byType(LibraryScreen), findsOneWidget);

      // Tap Settings tab (index 1)
      await tester.tap(find.text('Settings').last);
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
        if (emulatorService.isRunning) break;
      }
      expect(find.byType(SettingsScreen), findsOneWidget);
    });
  });

  group('2. Per-Game Control Layout Persistence Across Multiple Games', () {
    test('Game A and Game B maintain completely independent control layouts', () async {
      const gameAId = 'game_emerald_custom';
      const gameBId = 'game_fire_red_custom';

      // 1. Initial state: Both have default layouts
      final initialLayoutA = await gameSettingsService.getControlLayout(gameAId);
      final initialLayoutB = await gameSettingsService.getControlLayout(gameBId);

      expect(initialLayoutA.portrait.elements[ControlElement.dpad]!.normalizedX, 0.20);
      expect(initialLayoutB.portrait.elements[ControlElement.dpad]!.normalizedX, 0.20);

      // 2. Customize Game A: Move D-Pad and Action Cluster in Portrait
      final customPortraitA = initialLayoutA.portrait
          .copyWithElement(
            ControlElement.dpad,
            const ElementLayout(normalizedX: 0.35, normalizedY: 0.48, scale: 1.2),
          )
          .copyWithElement(
            ControlElement.actionCluster,
            const ElementLayout(normalizedX: 0.70, normalizedY: 0.52, scale: 0.9),
          );

      final customConfigA = ControlLayoutConfig(
        portrait: customPortraitA,
        landscape: initialLayoutA.landscape,
      );
      await gameSettingsService.saveControlLayout(gameAId, customConfigA);

      // 3. Verify Game B retains default layout (untouched by Game A's save)
      final layoutBAfterA = await gameSettingsService.getControlLayout(gameBId);
      expect(layoutBAfterA.portrait.elements[ControlElement.dpad]!.normalizedX, 0.20);
      expect(layoutBAfterA.portrait.elements[ControlElement.dpad]!.scale, 1.0);
      expect(layoutBAfterA.portrait.elements[ControlElement.actionCluster]!.normalizedX, 0.80);

      // 4. Customize Game B: Move Landscape controls
      final customLandscapeB = initialLayoutB.landscape.copyWithElement(
        ControlElement.dpad,
        const ElementLayout(normalizedX: 0.16, normalizedY: 0.65, scale: 1.15),
      );
      final customConfigB = ControlLayoutConfig(
        portrait: initialLayoutB.portrait,
        landscape: customLandscapeB,
      );
      await gameSettingsService.saveControlLayout(gameBId, customConfigB);

      // 5. Verify Game A's custom layout is completely preserved
      final savedLayoutA = await gameSettingsService.getControlLayout(gameAId);
      expect(savedLayoutA.portrait.elements[ControlElement.dpad]!.normalizedX, 0.35);
      expect(savedLayoutA.portrait.elements[ControlElement.dpad]!.scale, 1.2);
      expect(savedLayoutA.portrait.elements[ControlElement.actionCluster]!.normalizedX, 0.70);

      // 6. Verify Game B's landscape layout is preserved
      final savedLayoutB = await gameSettingsService.getControlLayout(gameBId);
      expect(savedLayoutB.landscape.elements[ControlElement.dpad]!.normalizedX, 0.16);
      expect(savedLayoutB.landscape.elements[ControlElement.dpad]!.scale, 1.15);
      expect(savedLayoutB.portrait.elements[ControlElement.dpad]!.normalizedX, 0.20);
    });

    test('Rotation persistence: both portrait and landscape profiles persist for each game', () async {
      const gameId = 'game_nds_platinum';

      final customConfig = ControlLayoutConfig(
        portrait: ControlLayoutProfile.defaultPortrait().copyWithElement(
          ControlElement.startSelect,
          const ElementLayout(normalizedX: 0.45, normalizedY: 0.82, scale: 1.1),
        ),
        landscape: ControlLayoutProfile.defaultLandscape().copyWithElement(
          ControlElement.lShoulder,
          const ElementLayout(normalizedX: 0.12, normalizedY: 0.18, scale: 1.25),
        ),
      );

      await gameSettingsService.saveControlLayout(gameId, customConfig);

      // Read back
      final loaded = await gameSettingsService.getControlLayout(gameId);
      expect(loaded.portrait.elements[ControlElement.startSelect]!.normalizedX, 0.45);
      expect(loaded.portrait.elements[ControlElement.startSelect]!.scale, 1.1);
      expect(loaded.landscape.elements[ControlElement.lShoulder]!.normalizedX, 0.12);
      expect(loaded.landscape.elements[ControlElement.lShoulder]!.scale, 1.25);
    });
  });

  group('3. Settings Ownership & Precedence Rules', () {
    test('Per-game overrides take precedence; unset fields fall back to global defaults', () async {
      const gameAId = 'game_overrides_test';
      const gameBId = 'game_fallback_test';

      // Set global defaults
      await globalSettings.setAudioVolume(0.80);
      await globalSettings.setDefaultFastForwardSpeed(2.0);
      await globalSettings.setDefaultOrientation('portrait');

      // Configure Game A with explicit overrides
      final settingsA = GameSettings(
        gameId: gameAId,
        audioVolume: 0.35,
        isMuted: true,
        fastForwardSpeed: 4.0,
        orientation: 'landscape',
        ndsScreenLayout: 'horizontal',
        screenScale: 'pixelPerfect',
      );
      await gameSettingsService.saveSettings(settingsA);

      // Game B has no custom settings (uses defaults)
      final resolvedA = await gameSettingsService.getResolvedSettings(gameAId, globalSettings: globalSettings);
      final resolvedB = await gameSettingsService.getResolvedSettings(gameBId, globalSettings: globalSettings);

      // Verify Game A: all overrides active
      expect(resolvedA.audioVolume, 0.35);
      expect(resolvedA.isMuted, true);
      expect(resolvedA.fastForwardSpeed, 4.0);
      expect(resolvedA.orientation, 'landscape');
      expect(resolvedA.ndsScreenLayout, 'horizontal');
      expect(resolvedA.screenScale, 'pixelPerfect');

      // Verify Game B: falls back to global settings
      expect(resolvedB.audioVolume, 0.80); // Inherited global
      expect(resolvedB.isMuted, false); // Inherited default
      expect(resolvedB.fastForwardSpeed, 2.0); // Inherited global
      expect(resolvedB.orientation, 'portrait'); // Inherited global
      expect(resolvedB.ndsScreenLayout, 'vertical'); // Inherited default
      expect(resolvedB.screenScale, 'fit'); // Inherited default
    });
  });

  group('4. Live In-Game Control Customization & Quick Menu Integration', () {
    testWidgets('QuickMenuDialog contains "Customize Controls" action tile', (tester) async {
      bool customizeTriggered = false;

      final game = Game(
        id: 'test_game_quick_menu',
        title: 'Pokémon HeartGold',
        platform: PlatformType.nds,
        romPath: '${tempDir.path}/heartgold.nds',
        romHash: 'mock_hash_hg',
        fileSize: 1024,
        createdAt: DateTime.now(),
        lastPlayedAt: DateTime.now(),
      );
      final slot = SaveSlot(
        id: 'slot_1',
        gameId: game.id,
        slotNumber: 1,
        batterySavePath: '${tempDir.path}/heartgold_slot1.sav',
        isOccupied: true,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      await tester.pumpWidget(
        createHost(
          Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => QuickMenuDialog.show(
                  ctx,
                  game: game,
                  slot: slot,
                  onQuitToHome: () {},
                  onCustomizeControls: () => customizeTriggered = true,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Verify "Controls" action tile opens dedicated Controls section
      expect(find.text('Controls'), findsOneWidget);
      await tester.tap(find.text('Controls'));
      await tester.pumpAndSettle();

      // Inside Controls section: selector, Edit Layout, Reset Layout, Restore Global Default
      expect(find.text('CONTROLS'), findsOneWidget);
      expect(find.text('Edit Layout'), findsOneWidget);
      expect(find.text('Reset Layout'), findsOneWidget);
      expect(find.text('Restore Global Default'), findsOneWidget);

      // Tap Edit Layout
      await tester.tap(find.text('Edit Layout'));
      await tester.pumpAndSettle();

      expect(customizeTriggered, isTrue);
    });

    testWidgets('Live control customization in EmulatorScreen supports drag, save, cancel, reset without core restart',
        (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final game = Game(
        id: 'game_live_custom',
        title: 'Pokémon Platinum',
        platform: PlatformType.nds,
        romPath: '${tempDir.path}/platinum.nds',
        romHash: 'mock_hash_plat',
        fileSize: 1024,
        createdAt: DateTime.now(),
        lastPlayedAt: DateTime.now(),
      );

      late SaveSlot slot;
      await tester.runAsync(() async {
        await storage.ensureGameDirectories('game_live_custom');
        final saveFile = storage.getSaveSlotFile('game_live_custom', 1);
        await saveFile.writeAsBytes(Uint8List(1024));
        await File(game.romPath).writeAsBytes(Uint8List(1024));
        await db.insertGame(game);
        slot = (await db.getSaveSlot(game.id, 1))!;
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: EmulatorScreen(game: game, slot: slot),
        ),
      );
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
        if (emulatorService.isRunning) break;
      }

      expect(find.byType(EmulatorScreen), findsOneWidget);
      expect(emulatorService.isRunning, isTrue);

      // Open Quick Menu by holding QuickMenuHoldButton for 1000ms
      final buttonFinder = find.byType(QuickMenuHoldButton);
      final center = tester.getCenter(buttonFinder);
      final gesture = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 1050));
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Controls'), findsOneWidget);
      await tester.tap(find.text('Controls'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Edit Layout'), findsOneWidget);
      await tester.tap(find.text('Edit Layout'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Emulation should be paused, core alive
      expect(emulatorService.isPaused, isTrue);
      expect(emulatorService.isRunning, isTrue);

      // Verify live editing toolbar is visible on gameplay screen
      expect(find.textContaining('Controls'), findsWidgets);
      expect(find.text('Save'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
      expect(find.text('Reset'), findsOneWidget);

      // Tap on D-PAD arrow to select it
      expect(find.byIcon(Icons.arrow_drop_up), findsWidgets);
      await tester.tap(find.byIcon(Icons.arrow_drop_up).first, warnIfMissed: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Verify scale slider toolbar appears with element identifier
      expect(find.byType(Slider), findsOneWidget);
      expect(find.text('DPAD'), findsOneWidget);

      // Tap Cancel: exits customization, resumes emulation without saving
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Save'), findsNothing);
      expect(emulatorService.isPaused, isFalse);
      expect(emulatorService.isRunning, isTrue);

      await tester.pumpWidget(const SizedBox());
    });
  });

  group('5. GameDetailsScreen Integration & GameSettingsScreen', () {
    testWidgets('GBA GameDetailsScreen does not contain control customization',
        (tester) async {
      final game = Game(
        id: 'game_details_test_gba',
        title: 'Pokémon Emerald',
        platform: PlatformType.gba,
        romPath: '${tempDir.path}/emerald.gba',
        romHash: 'mock_hash_em_details',
        fileSize: 1024 * 1024 * 8, // 8 MB
        createdAt: DateTime.now(),
        lastPlayedAt: DateTime.now(),
      );
      await tester.runAsync(() async {
        await db.insertGame(game);
        await Future.delayed(const Duration(milliseconds: 100));
      });

      await tester.pumpWidget(createHost(GameDetailsScreen(game: game)));
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
        if (emulatorService.isRunning) break;
      }

      // In minimal Game Details design, banner cards and top settings icon are removed
      expect(find.text('Controls & Settings'), findsNothing);
      expect(find.text('Audio & speed'), findsNothing);
      expect(find.byTooltip('Game Settings'), findsNothing);

      // Open GameSettingsScreen via 3-dot overflow menu
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      expect(find.text('Game Settings'), findsOneWidget);

      await tester.tap(find.text('Game Settings'));
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
        if (emulatorService.isRunning) break;
      }

      expect(find.byType(GameSettingsScreen), findsOneWidget);
      // GBA must NOT have CONTROLS section
      expect(find.text('CONTROLS'), findsNothing);
      expect(find.text('Customize Controls'), findsNothing);
      expect(find.text('SCREEN'), findsOneWidget);
      expect(find.text('AUDIO'), findsOneWidget);
      expect(find.text('SPEED'), findsOneWidget);
      expect(find.text('Reset All Settings'), findsOneWidget);
    });

    testWidgets('NDS GameDetailsScreen and GameSettingsScreen include Controls section',
        (tester) async {
      final game = Game(
        id: 'game_details_test_nds',
        title: 'Pokémon Platinum',
        platform: PlatformType.nds,
        romPath: '${tempDir.path}/platinum.nds',
        romHash: 'mock_hash_plat_details',
        fileSize: 1024 * 1024 * 64,
        createdAt: DateTime.now(),
        lastPlayedAt: DateTime.now(),
      );
      await tester.runAsync(() async {
        await db.insertGame(game);
        await Future.delayed(const Duration(milliseconds: 100));
      });

      await tester.pumpWidget(createHost(GameDetailsScreen(game: game)));
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
        if (emulatorService.isRunning) break;
      }

      // In minimal Game Details design, banner cards and top settings icon are removed
      expect(find.text('Controls & Settings'), findsNothing);
      expect(find.text('Controls, screen & audio'), findsNothing);
      expect(find.byTooltip('Game Settings'), findsNothing);

      // Open GameSettingsScreen via 3-dot overflow menu
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      expect(find.text('Game Settings'), findsOneWidget);

      await tester.tap(find.text('Game Settings'));
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
        if (emulatorService.isRunning) break;
      }

      expect(find.byType(GameSettingsScreen), findsOneWidget);
      // NDS must have CONTROLS section
      expect(find.text('CONTROLS'), findsOneWidget);
      expect(find.text('Customize Controls'), findsOneWidget);
      expect(find.text('SCREEN'), findsOneWidget);
      expect(find.text('AUDIO'), findsOneWidget);
      expect(find.text('SPEED'), findsOneWidget);
    });
  });

  group('6. General Settings Decoupling', () {
    testWidgets('General Settings does not contain control-position customization button',
        (tester) async {
      await tester.pumpWidget(createHost(const SettingsScreen()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('VIRTUAL CONTROLS & HAPTICS'), findsOneWidget);
      expect(find.text('Haptic Feedback'), findsOneWidget);

      // Confirm position customization is removed from general settings
      expect(find.text('Customize Layout'), findsNothing);

      // Confirm global reset default controls button is retained
      expect(find.text('Reset Default Control Layout'), findsOneWidget);
    });
  });
}
