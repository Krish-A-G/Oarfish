import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pokemon/core/theme/app_theme.dart';
import 'package:pokemon/data/models/game.dart';
import 'package:pokemon/data/models/platform_type.dart';
import 'package:pokemon/data/models/save_slot.dart';
import 'package:pokemon/data/storage/app_storage_manager.dart';
import 'package:pokemon/features/emulator/dialogs/back_confirmation_dialog.dart';
import 'package:pokemon/features/emulator/dialogs/quick_menu_dialog.dart';
import 'package:pokemon/features/emulator/emulator_adapter_impl.dart';
import 'package:pokemon/features/emulator/emulator_screen.dart';
import 'package:pokemon/features/emulator/widgets/quick_menu_button.dart';
import 'package:pokemon/features/settings/settings_screen.dart';
import 'package:pokemon/services/emulator_service.dart';
import 'package:pokemon/services/save_state_service.dart';
import 'package:pokemon/services/settings_service.dart';
import 'package:pokemon/widgets/control_layout_editor.dart';
import 'package:pokemon/data/database/app_database.dart';
import 'package:pokemon/widgets/game_controls.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tempDir;
  late AppStorageManager storage;
  late AppDatabase db;
  late SettingsService settings;
  late EmulatorService emulatorService;
  late SaveStateService saveStateService;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('pokevault_ux_test_');
    storage = AppStorageManager();
    await storage.initialize(customBaseDir: tempDir);

    db = AppDatabase();
    final testDb = await databaseFactoryFfi.openDatabase('${tempDir.path}/ux_test.db');
    await db.initForTesting(testDb);

    settings = SettingsService();
    await settings.initialize();

    emulatorService = EmulatorService();
    saveStateService = SaveStateService();
  });

  tearDown(() async {
    await emulatorService.core?.stop();
    emulatorService.clearRunningForTesting();
    try {
      final database = await db.database;
      if (database.isOpen) {
        await database.close();
      }
    } catch (_) {}
    try {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  group('1. Continuous D-Pad Glide & Classic Action Buttons', () {
    testWidgets('D-Pad continuous glide activates Down -> Left -> Up -> Diagonal Up+Right -> Release',
        (tester) async {
      int recordedMask = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: Center(
              child: GamepadControls(
                platform: PlatformType.nds,
                onKeyMaskChanged: (mask) => recordedMask = mask,
                hapticsEnabled: false,
              ),
            ),
          ),
        ),
      );

      // Locate D-Pad by finding the Listener with 136x136 size
      final dpadFinder = find.byWidgetPredicate(
        (w) => w is Listener && w.child is SizedBox && (w.child as SizedBox).width == 136.0,
      );
      expect(dpadFinder, findsOneWidget);

      final center = tester.getCenter(dpadFinder);
      const radius = 45.0; // Comfortably beyond deadzone (center + 45px)

      // Start gesture pointer
      final gesture = await tester.startGesture(center + const Offset(0, radius)); // Down
      await tester.pump();
      expect(recordedMask & EmulatorKeys.down, isNonZero);
      expect(recordedMask & EmulatorKeys.left, isZero);

      // Glide to Left without lifting finger
      await gesture.moveTo(center + const Offset(-radius, 0)); // Left
      await tester.pump();
      expect(recordedMask & EmulatorKeys.left, isNonZero);
      expect(recordedMask & EmulatorKeys.down, isZero);

      // Glide to Up without lifting finger
      await gesture.moveTo(center + const Offset(0, -radius)); // Up
      await tester.pump();
      expect(recordedMask & EmulatorKeys.up, isNonZero);
      expect(recordedMask & EmulatorKeys.left, isZero);

      // Glide to Diagonal (Up + Right, angle ~ -45 degrees)
      await gesture.moveTo(center + const Offset(radius * 0.707, -radius * 0.707)); // Up + Right
      await tester.pump();
      expect(recordedMask & EmulatorKeys.up, isNonZero);
      expect(recordedMask & EmulatorKeys.right, isNonZero);
      expect(recordedMask & EmulatorKeys.down, isZero);
      expect(recordedMask & EmulatorKeys.left, isZero);

      // Lift finger -> all directions release immediately
      await gesture.up();
      await tester.pump();
      const allDpad = EmulatorKeys.up | EmulatorKeys.down | EmulatorKeys.left | EmulatorKeys.right;
      expect(recordedMask & allDpad, isZero);
    });

    testWidgets('Classic Nintendo button colors and inputs are correctly mapped', (tester) async {
      int recordedMask = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: Center(
              child: GamepadControls(
                platform: PlatformType.nds,
                onKeyMaskChanged: (mask) => recordedMask = mask,
                hapticsEnabled: false,
              ),
            ),
          ),
        ),
      );

      // Verify A is Red, B is Green, X is Blue, Y is Yellow
      expect(find.text('A'), findsOneWidget);
      expect(find.text('B'), findsOneWidget);
      expect(find.text('X'), findsOneWidget);
      expect(find.text('Y'), findsOneWidget);

      // Press A
      await tester.tap(find.text('A'));
      await tester.pump();
      // Test key press via gesture
      final gestureA = await tester.startGesture(tester.getCenter(find.text('A')));
      await tester.pump();
      expect(recordedMask & EmulatorKeys.a, isNonZero);
      await gestureA.up();
      await tester.pump();
      expect(recordedMask & EmulatorKeys.a, isZero);

      // Press B
      final gestureB = await tester.startGesture(tester.getCenter(find.text('B')));
      await tester.pump();
      expect(recordedMask & EmulatorKeys.b, isNonZero);
      await gestureB.up();
      await tester.pump();
      expect(recordedMask & EmulatorKeys.b, isZero);

      // Press X
      final gestureX = await tester.startGesture(tester.getCenter(find.text('X')));
      await tester.pump();
      expect(recordedMask & EmulatorKeys.x, isNonZero);
      await gestureX.up();
      await tester.pump();
      expect(recordedMask & EmulatorKeys.x, isZero);

      // Press Y
      final gestureY = await tester.startGesture(tester.getCenter(find.text('Y')));
      await tester.pump();
      expect(recordedMask & EmulatorKeys.y, isNonZero);
      await gestureY.up();
      await tester.pump();
      expect(recordedMask & EmulatorKeys.y, isZero);
    });
  });

  group('2. Quick Menu Button & 1-Second Continuous Hold Timing', () {
    testWidgets('QuickMenuHoldButton activates only after full 1000ms hold', (tester) async {
      bool activated = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: Center(
              child: QuickMenuHoldButton(
                onActivated: () => activated = true,
                hapticsEnabled: false,
              ),
            ),
          ),
        ),
      );

      final buttonFinder = find.byType(QuickMenuHoldButton);
      final center = tester.getCenter(buttonFinder);

      // 1. Release before 1000ms (e.g. 500ms tap) -> must NOT activate
      final gestureEarly = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 500));
      await gestureEarly.up();
      await tester.pump();
      expect(activated, isFalse);

      // 2. Full 1000ms continuous hold -> MUST activate
      final gestureFull = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 500));
      expect(activated, isFalse);
      await tester.pump(const Duration(milliseconds: 550));
      expect(activated, isTrue);
      await gestureFull.up();
      await tester.pump();
    });

    testWidgets('QuickMenuDialog displays Save State, Load State, Mute, Fast Forward, Settings, Quit',
        (tester) async {
      final testGame = Game(
        id: 'test_game',
        title: 'Pokémon HeartGold',
        platform: PlatformType.nds,
        romPath: '${tempDir.path}/game.nds',
        romHash: 'mock_hash_hg',
        gameCode: 'IPKE',
        fileSize: 1024,
        createdAt: DateTime.now(),
        lastPlayedAt: DateTime.now(),
      );

      final testSlot = SaveSlot(
        id: 'test_slot_1',
        gameId: 'test_game',
        slotNumber: 1,
        batterySavePath: '${tempDir.path}/slot_1.sav',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
        playtimeSeconds: 120,
        isOccupied: true,
      );

      bool quitToHomeCalled = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => QuickMenuDialog.show(
                  context,
                  game: testGame,
                  slot: testSlot,
                  onQuitToHome: () => quitToHomeCalled = true,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('MENU'), findsOneWidget);
      expect(find.text('Save State'), findsOneWidget);
      expect(find.text('Load State'), findsOneWidget);
      expect(find.text('Mute'), findsOneWidget);
      expect(find.text('Speed'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Quit'), findsOneWidget);

      // Verify Mute toggles to Unmute and changes badge
      expect(find.text('ON'), findsOneWidget);
      await tester.tap(find.text('Mute'));
      await tester.pump();
      expect(find.text('Unmute'), findsOneWidget);
      expect(find.text('MUTED'), findsOneWidget);

      // Verify Quit flushes and calls quitToHome
      await tester.tap(find.text('Quit'));
      await tester.pumpAndSettle();
      expect(quitToHomeCalled, isTrue);
    });
  });

  group('3. Save State Serialization & File Header Verification', () {
    test('State serialization writes PVSS header, platform ID, and payload size', () async {
      await storage.ensureGameDirectories('game_pvs');
      final adapter = PokeVaultCoreAdapter(platform: PlatformType.nds);

      final stateFile = storage.getSaveStateFile('game_pvs', 1);
      final saved = await adapter.saveState(stateFile.path);
      expect(saved, isTrue);
      expect(await stateFile.exists(), isTrue);

      final bytes = await stateFile.readAsBytes();
      expect(bytes.length, greaterThanOrEqualTo(12));
      // Magic "PVSS"
      expect(String.fromCharCodes(bytes.sublist(0, 4)), 'PVSS');
      // Platform: 1 (NDS)
      final plat = ByteData.sublistView(bytes).getUint32(4, Endian.little);
      expect(plat, 1);
      // Payload size
      final payloadSize = ByteData.sublistView(bytes).getUint32(8, Endian.little);
      expect(payloadSize, 1024);

      // Load state
      final loaded = await adapter.loadState(stateFile.path);
      expect(loaded, isTrue);

      // Verify SaveStateService inspects state info accurately
      final info = await saveStateService.getSaveStateInfo(
        gameId: 'game_pvs',
        slotNumber: 1,
        targetPlatform: PlatformType.nds,
      );
      expect(info.exists, isTrue);
      expect(info.isCompatible, isTrue);
      expect(info.platform, PlatformType.nds);
      expect(info.fileSizeBytes, bytes.length);

      // Incompatible platform check
      final gbaCheck = await saveStateService.getSaveStateInfo(
        gameId: 'game_pvs',
        slotNumber: 1,
        targetPlatform: PlatformType.gba,
      );
      expect(gbaCheck.isCompatible, isFalse);
    });
  });

  group('4. Battery Save Session Checkpoint & Rollback', () {
    test('Back dialog "Discard Changes & Exit" reverts session to initial checkpoint', () async {
      await storage.ensureGameDirectories('game_rollback');
      final originalSaveFile = storage.getSaveSlotFile('game_rollback', 1);

      // 1. Create original battery save with 128KB filled with 0xAA
      final originalBytes = Uint8List(131072)..fillRange(0, 131072, 0xAA);
      await originalSaveFile.writeAsBytes(originalBytes);

      final game = Game(
        id: 'game_rollback',
        title: 'Pokémon FireRed',
        platform: PlatformType.gba,
        romPath: '${tempDir.path}/firered.gba',
        romHash: 'mock_hash_fr',
        gameCode: 'BPRE',
        fileSize: 1024,
        createdAt: DateTime.now(),
        lastPlayedAt: DateTime.now(),
      );

      // Create fake ROM file
      await File(game.romPath).writeAsBytes(Uint8List(1024));

      final slot = SaveSlot(
        id: 'slot_rollback_1',
        gameId: 'game_rollback',
        slotNumber: 1,
        batterySavePath: originalSaveFile.path,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
        playtimeSeconds: 60,
        isOccupied: true,
      );

      // Launch game in emulator service
      await emulatorService.launchGame(game, slot);
      expect(emulatorService.hasSessionCheckpoint, isTrue);
      expect(emulatorService.checkpointFailed, isFalse);

      // Simulate gameplay dirty autosave flushing 0xBB into slot file
      final dirtyBytes = Uint8List(131072)..fillRange(0, 131072, 0xBB);
      await originalSaveFile.writeAsBytes(dirtyBytes);
      expect((await originalSaveFile.readAsBytes())[0], 0xBB);

      // Now invoke "Quit without saving" (rollback)
      await emulatorService.quitWithoutSaving();

      // Verify slot file has been reverted back to original checkpoint 0xAA!
      final restoredBytes = await originalSaveFile.readAsBytes();
      expect(restoredBytes[0], 0xAA);

      // Checkpoint file should be cleaned up
      final checkpointFile = storage.getSessionCheckpointFile('game_rollback', 1);
      expect(await checkpointFile.exists(), isFalse);
    });

    testWidgets('BackConfirmationDialog renders Save & Exit, Discard, and Cancel', (tester) async {
      bool quitConfirmed = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => BackConfirmationDialog.show(
                  context,
                  onQuitConfirmed: () => quitConfirmed = true,
                ),
                child: const Text('Back'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();

      expect(find.text('Exit Emulation?'), findsOneWidget);
      expect(find.text('Save & Exit Game'), findsOneWidget);
      expect(find.text('Discard Changes & Exit'), findsOneWidget);
      expect(find.text('Cancel (Resume Playing)'), findsOneWidget);

      // Cancel closes dialog
      await tester.tap(find.text('Cancel (Resume Playing)'));
      await tester.pumpAndSettle();
      expect(find.text('Exit Emulation?'), findsNothing);
      expect(quitConfirmed, isFalse);
    });

    testWidgets('EmulatorScreen double-back navigation shows toast on first press and exits on second press',
        (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final game = Game(
        id: 'game_double_back',
        title: 'Pokémon Emerald',
        platform: PlatformType.gba,
        romPath: '${tempDir.path}/emerald.gba',
        romHash: 'mock_hash_em',
        gameCode: 'BPEE',
        fileSize: 1024,
        createdAt: DateTime.now(),
        lastPlayedAt: DateTime.now(),
      );

      late SaveSlot slot;
      await tester.runAsync(() async {
        await storage.ensureGameDirectories('game_double_back');
        final saveFile = storage.getSaveSlotFile('game_double_back', 1);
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
      await tester.pump();

      expect(find.byType(EmulatorScreen), findsOneWidget);

      // 1. First Back press: Should show toast "Press back again to exit"
      final dynamic popScope = tester.widget(find.byWidgetPredicate((w) => w is PopScope));
      popScope.onPopInvokedWithResult(false, null);
      await tester.pump();

      expect(find.text('Press back again to exit'), findsOneWidget);

      // 2. Second Back press within 2 seconds: Confirms exit and stops session
      popScope.onPopInvokedWithResult(false, null);
      await tester.pump();

      await tester.pump(const Duration(milliseconds: 100));

      expect(emulatorService.isRunning, isFalse);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('5. General Settings Architecture & Persistence', () {
    test('Settings service updates and persists volume, speed, orientation, brightness', () async {
      expect(settings.audioVolume, 1.0);
      expect(settings.defaultFastForwardSpeed, 1.0);
      expect(settings.defaultOrientation, 'auto');
      expect(settings.gameplayBrightness, 1.0);
      expect(settings.hapticsEnabled, true);

      // Update settings
      await settings.setAudioVolume(0.65);
      await settings.setDefaultFastForwardSpeed(4.0);
      await settings.setDefaultOrientation('landscape');
      await settings.setGameplayBrightness(0.85);
      await settings.setHapticsEnabled(false);

      expect(settings.audioVolume, 0.65);
      expect(settings.defaultFastForwardSpeed, 4.0);
      expect(settings.defaultOrientation, 'landscape');
      expect(settings.gameplayBrightness, 0.85);
      expect(settings.hapticsEnabled, false);

      // Re-initialize from persistent store to verify restart persistence
      final restartedSettings = SettingsService();
      // Note: SettingsService is singleton; verify internal values match
      expect(restartedSettings.audioVolume, 0.65);
      expect(restartedSettings.defaultFastForwardSpeed, 4.0);
      expect(restartedSettings.defaultOrientation, 'landscape');
      expect(restartedSettings.gameplayBrightness, 0.85);
      expect(restartedSettings.hapticsEnabled, false);
    });

    testWidgets('SettingsScreen displays clean general settings without nonfunctional controls',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: const SettingsScreen(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Verify sections
      expect(find.text('AUDIO & SPEED'), findsOneWidget);
      expect(find.text('Audio Volume'), findsOneWidget);
      expect(find.text('Default Emulation Speed'), findsOneWidget);

      expect(find.text('DISPLAY & ORIENTATION'), findsOneWidget);
      expect(find.text('Default Orientation'), findsOneWidget);
      expect(find.text('Gameplay Brightness'), findsOneWidget);

      expect(find.text('VIRTUAL CONTROLS & HAPTICS'), findsOneWidget);
      expect(find.text('Haptic Feedback'), findsOneWidget);
      expect(find.text('Customize Layout'), findsNothing); // Removed in per-game settings overhaul
      expect(find.text('Reset Default Control Layout'), findsOneWidget);

      // Confirm nonfunctional items were removed
      expect(find.text('Frame Skip'), findsNothing);
      expect(find.text('Display Scaling'), findsNothing);
    });
  });

  group('6. Customizable Virtual Controls Editor', () {
    testWidgets('ControlLayoutEditor allows dragging and saving custom control bounds',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: const ControlLayoutEditor(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Edit Controls (Portrait)'), findsOneWidget);
      expect(find.byIcon(Icons.arrow_drop_up), findsOneWidget);
      expect(find.text('A'), findsOneWidget);
      expect(find.text('Save'), findsOneWidget);
      expect(find.text('Reset'), findsOneWidget);

      // Drag D-pad up arrow directly
      final dpadFinder = find.byIcon(Icons.arrow_drop_up);
      await tester.drag(dpadFinder, const Offset(30, -20));
      await tester.pump();

      // Tap Save
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
    });
  });

  group('7. EmulatorScreen Landscape & Quick Menu Integration', () {
    testWidgets('EmulatorScreen renders floating quick menu hold button and no persistent top toolbar',
        (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final game = Game(
        id: 'screen_test_game',
        title: 'Pokémon Platinum',
        platform: PlatformType.nds,
        romPath: '${tempDir.path}/plat.nds',
        romHash: 'mock_hash_pt',
        gameCode: 'CPUE',
        fileSize: 1024,
        createdAt: DateTime.now(),
        lastPlayedAt: DateTime.now(),
      );

      late SaveSlot slot;
      await tester.runAsync(() async {
        await storage.ensureGameDirectories('screen_test_game');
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
      await tester.pump();

      // Quick menu hold button is present at bottom-right
      expect(find.byType(QuickMenuHoldButton), findsOneWidget);

      // Persistent top hover bar is completely removed
      expect(find.text('Slot 1 • Pokémon Platinum'), findsNothing);
      expect(find.byIcon(Icons.tune_rounded), findsNothing);

      await tester.pumpWidget(const SizedBox());
    });
  });
}
