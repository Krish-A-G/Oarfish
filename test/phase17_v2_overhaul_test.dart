import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pokemon/core/theme/app_theme.dart';
import 'package:pokemon/data/database/app_database.dart';
import 'package:pokemon/data/models/control_layout_config.dart';
import 'package:pokemon/data/models/game.dart';
import 'package:pokemon/data/models/platform_type.dart';
import 'package:pokemon/data/models/save_backup.dart';
import 'package:pokemon/data/models/save_slot.dart';
import 'package:pokemon/data/storage/app_storage_manager.dart';
import 'package:pokemon/features/emulator/dialogs/quick_menu_dialog.dart';
import 'package:pokemon/features/emulator/emulator_adapter.dart';
import 'package:pokemon/features/emulator/emulator_adapter_impl.dart';
import 'package:pokemon/features/emulator/emulator_screen.dart';
import 'package:pokemon/features/emulator/input/input_mapping_controller.dart';
import 'package:pokemon/features/emulator/widgets/quick_menu_button.dart';
import 'package:pokemon/features/settings/game_settings_screen.dart';
import 'package:pokemon/features/settings/settings_screen.dart';
import 'package:pokemon/services/emulator_service.dart';
import 'package:pokemon/services/game_profile_service.dart';
import 'package:pokemon/services/game_settings_service.dart';
import 'package:pokemon/services/native_emulator_bridge.dart';
import 'package:pokemon/services/rom_artwork_service.dart';
import 'package:pokemon/services/rom_import_service.dart';
import 'package:pokemon/services/settings_service.dart';
import 'package:pokemon/widgets/control_layout_editor.dart';
import 'package:pokemon/widgets/game_card.dart';
import 'package:pokemon/widgets/game_controls.dart';
import 'package:pokemon/widgets/import_progress_modal.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FailingSaveAdapter implements EmulatorCoreAdapter {
  @override
  final PlatformType platform;
  @override
  String get coreIdentifier => 'failing_mock';
  @override
  String get coreVersion => '1.0';
  @override
  bool get isRunning => true;
  @override
  bool get isPaused => false;
  @override
  double get fastForwardSpeed => 1.0;
  @override
  int? get topTextureId => null;
  @override
  int? get bottomTextureId => null;

  _FailingSaveAdapter(this.platform);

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
  Future<void> start() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> resume() async {}
  @override
  Future<void> reset() async {}
  @override
  Future<void> stop() async {}
  @override
  void setInputKeys(int keyMask) {}
  @override
  void setTouch(int x, int y, bool isTouching) {}
  @override
  void setFastForward(double multiplier) {}
  @override
  void setVolume(double volume) {}
  @override
  Future<bool> saveBattery(String destinationPath) async => false;
  @override
  Future<bool> loadBattery(String sourcePath) async => true;
  @override
  Future<bool> saveState(String destinationPath) async => false;
  @override
  Future<bool> loadState(String sourcePath) async => false;
  @override
  Future<void> release() async {}
  @override
  Stream<FrameData> get frameStream => const Stream.empty();
}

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
    tempDir = await Directory.systemTemp.createTemp('oarfish_v2_test_');
    storage = AppStorageManager();
    await storage.initialize(customBaseDir: tempDir);

    db = AppDatabase();
    final testDb = await databaseFactoryFfi.openDatabase('${tempDir.path}/v2_test.db');
    await db.initForTesting(testDb);

    globalSettings = SettingsService();
    await globalSettings.initialize();

    gameSettingsService = GameSettingsService();
    emulatorService = EmulatorService();
  });

  tearDown(() async {
    try {
      await emulatorService.core?.stop();
      emulatorService.clearRunningForTesting();
      PaintingBinding.instance.imageCache.clear();
      final database = await db.database;
      if (database.isOpen) {
        await database.close();
      }
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  Widget createHost(Widget child, {Size size = const Size(360, 640), double textScale = 1.0}) {
    return MediaQuery(
      data: MediaQueryData(size: size, textScaler: TextScaler.linear(textScale)),
      child: MaterialApp(
        theme: AppTheme.darkTheme,
        home: child,
      ),
    );
  }

  group('1. Save Lifecycle, Atomic Writes & Failure Handling', () {
    test('Atomic write rejects 0-byte overwrites and recovers interrupted .tmp files', () async {
      final target = storage.getSaveSlotFile('g_atomic', 1);
      await storage.ensureGameDirectories('g_atomic');

      final validBytes = Uint8List.fromList(List.generate(512, (i) => i % 256));
      await storage.atomicWriteBytes(target, validBytes);
      expect(await target.exists(), isTrue);
      expect(await target.readAsBytes(), equals(validBytes));

      // Attempt to overwrite existing valid save with 0 bytes -> must throw & preserve original
      await expectLater(
        () => storage.atomicWriteBytes(target, Uint8List(0)),
        throwsArgumentError,
      );
      expect(await target.readAsBytes(), equals(validBytes));

      // Orphaned .tmp file recovery cleans up temp without touching valid .sav
      final orphan = File('${target.path}.tmp_999999');
      await orphan.writeAsBytes(Uint8List.fromList([1, 2, 3]));
      final cleaned = await storage.recoverInterruptedWrites(target.parent);
      expect(cleaned, 1);
      expect(await orphan.exists(), isFalse);
      expect(await target.readAsBytes(), equals(validBytes));
    });

    test('Failed battery save returns false and surfaces lastSaveError instead of false success', () async {
      await storage.ensureGameDirectories('g_fail_save');
      final existingSave = storage.getSaveSlotFile('g_fail_save', 1);
      await existingSave.writeAsBytes(Uint8List.fromList(List.filled(1024, 42)));

      final game = Game(
        id: 'g_fail_save',
        title: 'Test Game',
        romPath: '${tempDir.path}/test.gba',
        platform: PlatformType.gba,
        romHash: 'hash_fail',
        fileSize: 1024,
        createdAt: DateTime.now(),
      );
      final slot = SaveSlot(
        id: 'g_fail_save_slot_1',
        gameId: 'g_fail_save',
        slotNumber: 1,
        batterySavePath: existingSave.path,
        isOccupied: true,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      emulatorService.setRunningForTesting(game, slot, _FailingSaveAdapter(PlatformType.gba));
      final ok = await emulatorService.checkpointBatterySave(BackupType.manual);
      expect(ok, isFalse);
      expect(emulatorService.lastSaveError, isNotNull);
      expect(emulatorService.lastSaveError, contains('Failed to flush battery save'));
    });

    test('Chunked streaming SHA-256 and >4MB atomicCopyFile produce identical hashes & bytes', () async {
      final largeFile = File('${tempDir.path}/large_rom.nds');
      // Create 5 MB synthetic ROM (> 4 MB chunking threshold)
      final payload = Uint8List(5 * 1024 * 1024);
      for (int i = 0; i < payload.length; i += 4096) {
        payload[i] = (i ~/ 4096) & 0xFF;
      }
      await largeFile.writeAsBytes(payload);

      int progressEvents = 0;
      final streamedHash = await storage.computeSha256(
        largeFile,
        onProgress: (_, _) => progressEvents++,
      );
      final memoryHash = storage.computeBytesSha256(payload);
      expect(streamedHash, equals(memoryHash));
      expect(progressEvents, greaterThan(0));

      final copied = File('${tempDir.path}/copied_rom.nds');
      await storage.atomicCopyFile(largeFile, copied);
      expect(await storage.computeSha256(copied), equals(memoryHash));
    });

    test('Isolated per-game per-slot save directories are unique across all games and 4 slots', () {
      final dirs = <String>{};
      for (final gameId in ['game_a', 'game_b']) {
        for (int slot = 1; slot <= 4; slot++) {
          dirs.add(storage.getIsolatedSaveDir(gameId, slot).path);
        }
      }
      expect(dirs.length, 8);
    });
  });

  group('2. Centralized Input Architecture & 3 Control Layouts', () {
    test('InputMappingController handles multi-pointer simultaneous input without stuck keys', () {
      int mask = 0;
      int? touchX;
      bool? touching;
      final controller = InputMappingController(
        onKeyMaskChanged: (m) => mask = m,
        onTouchCamera: (x, y, t) {
          touchX = x;
          touching = t;
        },
      );

      // Left stick moves diagonally Up+Right (finger 1)
      controller.updateLeftJoystick(
        pointerId: 1,
        localPosition: const Offset(90, 10),
        radius: 50,
      );
      expect(mask & EmulatorKeys.up, isNonZero);
      expect(mask & EmulatorKeys.right, isNonZero);

      // Right POV stick pans Right -> R shoulder (finger 2) simultaneously
      controller.updatePovJoystick(
        pointerId: 2,
        localPosition: const Offset(95, 50),
        radius: 50,
        povMode: PovMappingMode.shoulderAndFace,
      );
      expect(mask & EmulatorKeys.r, isNonZero);
      expect(mask & EmulatorKeys.up, isNonZero);

      // Face button A pressed simultaneously (finger 3)
      controller.pressButton(3, EmulatorKeys.a);
      expect(mask & EmulatorKeys.a, isNonZero);

      // Deadzone returns zero movement
      controller.updateLeftJoystick(
        pointerId: 1,
        localPosition: const Offset(52, 50),
        radius: 50,
        deadZone: 0.25,
      );
      expect(mask & EmulatorKeys.up, isZero);
      expect(mask & EmulatorKeys.a, isNonZero); // Finger 3 unaffected

      // POV in DS touch camera mode drives bottom touchscreen
      controller.updatePovJoystick(
        pointerId: 2,
        localPosition: const Offset(95, 50),
        radius: 50,
        povMode: PovMappingMode.touchscreenDrag,
      );
      expect(touching, isTrue);
      expect(touchX, greaterThan(180));

      // Releasing pointers releases all inputs cleanly
      controller.releasePointer(1);
      controller.releasePointer(2);
      controller.releasePointer(3);
      expect(mask, 0);
      expect(touching, isFalse);
    });

    test('GameProfileService recommends based on ROM metadata and Settings precedence works', () async {
      final profileService = GameProfileService();

      final sm64 = Game(
        id: 'sm64',
        title: 'Custom Renamed ROM File',
        gameCode: 'ASME',
        romPath: '',
        romHash: 'h1',
        platform: PlatformType.nds,
        fileSize: 1024,
        createdAt: DateTime.now(),
      );
      final emerald = Game(
        id: 'em',
        title: 'Emerald',
        gameCode: 'BPEE',
        romPath: '',
        romHash: 'h2',
        platform: PlatformType.gba,
        fileSize: 1024,
        createdAt: DateTime.now(),
      );
      final unknownNds = Game(
        id: 'unk',
        title: 'Homebrew Demo',
        gameCode: null,
        romPath: '',
        romHash: 'h3',
        platform: PlatformType.nds,
        fileSize: 1024,
        createdAt: DateTime.now(),
      );

      expect(profileService.getRecommendation(sm64).layoutMode, ControlLayoutMode.dualJoystick);
      expect(profileService.getRecommendation(sm64).isConfident, isTrue);
      expect(profileService.getRecommendation(emerald).layoutMode, ControlLayoutMode.classic);
      expect(profileService.getRecommendation(unknownNds).isConfident, isFalse);

      // User changes Main Settings "Default Control Layout" -> POV Joystick + Buttons
      await globalSettings.setDefaultControlLayoutMode(ControlLayoutMode.povJoystick);
      final resolvedUnk = await gameSettingsService.getResolvedSettings(
        unknownNds.id,
        globalSettings: globalSettings,
        game: unknownNds,
      );
      expect(resolvedUnk.controlLayoutMode, ControlLayoutMode.povJoystick);

      // Per-game override takes precedence and survives global default change
      await gameSettingsService.saveControlLayoutMode(emerald.id, ControlLayoutMode.dualJoystick);
      final resolvedEm = await gameSettingsService.getResolvedSettings(
        emerald.id,
        globalSettings: globalSettings,
        game: emerald,
      );
      expect(resolvedEm.controlLayoutMode, ControlLayoutMode.dualJoystick);
      expect(resolvedEm.isUsingPerGameLayoutMode, isTrue);

      // Clearing per-game override returns cleanly to Global Default
      await gameSettingsService.saveControlLayoutMode(emerald.id, null);
      final resetEm = await gameSettingsService.getResolvedSettings(
        emerald.id,
        globalSettings: globalSettings,
        game: emerald,
      );
      expect(resetEm.controlLayoutMode, ControlLayoutMode.povJoystick);
      expect(resetEm.isUsingPerGameLayoutMode, isFalse);
    });

    testWidgets('GamepadControls renders all 3 layouts without overflow', (tester) async {
      for (final mode in ControlLayoutMode.values) {
        await tester.pumpWidget(
          createHost(
            Scaffold(
              body: Column(
                children: [
                  SizedBox(
                    height: 270,
                    child: GamepadControls(
                      platform: PlatformType.nds,
                      layoutMode: mode,
                      onKeyMaskChanged: (_) {},
                    ),
                  ),
                ],
              ),
            ),
            size: const Size(360, 640),
          ),
        );
        expect(tester.takeException(), isNull, reason: 'Failed on portrait $mode');

        await tester.pumpWidget(
          createHost(
            Scaffold(
              body: Row(
                children: [
                  SizedBox(
                    width: 140,
                    height: 320,
                    child: GamepadControls(
                      platform: PlatformType.nds,
                      layoutMode: mode,
                      isLandscape: true,
                      wing: GamepadWing.left,
                      onKeyMaskChanged: (_) {},
                    ),
                  ),
                  const Spacer(),
                  SizedBox(
                    width: 140,
                    height: 320,
                    child: GamepadControls(
                      platform: PlatformType.nds,
                      layoutMode: mode,
                      isLandscape: true,
                      wing: GamepadWing.right,
                      onKeyMaskChanged: (_) {},
                    ),
                  ),
                ],
              ),
            ),
            size: const Size(640, 320),
          ),
        );
        expect(tester.takeException(), isNull, reason: 'Failed on landscape $mode');
      }
    });
  });

  group('3. Landscape Handheld Console Layout & Zero Screen Overlap', () {
    testWidgets('Landscape EmulatorScreen separates Left Wing, Center Screen Bay, and Right Wing without overlap',
        (tester) async {
      tester.view.physicalSize = const Size(840, 380);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final game = Game(
        id: 'landscape_nds',
        title: 'Pokémon Platinum',
        romPath: '${tempDir.path}/plat.nds',
        romHash: 'hash_land',
        gameCode: 'CPUE',
        platform: PlatformType.nds,
        fileSize: 1024,
        createdAt: DateTime.now(),
      );
      late SaveSlot slot;
      await tester.runAsync(() async {
        await storage.ensureGameDirectories(game.id);
        await storage.getSaveSlotFile(game.id, 1).writeAsBytes(Uint8List(1024));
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
      // Verify both wings and screen painters exist cleanly with zero overflow
      final wings = tester.widgetList<GamepadControls>(find.byType(GamepadControls)).toList();
      expect(wings.length, 2);
      expect(wings[0].wing, GamepadWing.left);
      expect(wings[1].wing, GamepadWing.right);

      final leftRect = tester.getRect(find.byWidget(wings[0]));
      final rightRect = tester.getRect(find.byWidget(wings[1]));
      final screensFinder = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is NdsScreenPainter,
      );
      expect(screensFinder, findsNWidgets(2));
      for (final elem in screensFinder.evaluate()) {
        final screenRect = tester.getRect(find.byWidget(elem.widget));
        expect(leftRect.overlaps(screenRect), isFalse, reason: 'Left wing must not overlap screen');
        expect(rightRect.overlaps(screenRect), isFalse, reason: 'Right wing must not overlap screen');
      }
      expect(tester.takeException(), isNull);
      await emulatorService.core?.stop();
      await tester.pumpWidget(const SizedBox());
    }, timeout: const Timeout(Duration(seconds: 20)));
  });

  group('4. Offline ROM Artwork Extraction & Generation', () {
    test('RomArtworkService decodes genuine NDS banner 4bpp tiles + BGR555 palette and generates PNG', () async {
      final ndsRom = File('${tempDir.path}/test_banner.nds');
      // Build minimal 0x1000 byte synthetic NDS ROM with banner at 0x400
      final romBytes = Uint8List(0x1000);
      ByteData.sublistView(romBytes).setUint32(0x68, 0x400, Endian.little);
      // Set BGR555 palette color 1 = bright orange (#FF8A24 -> r=31, g=17, b=4)
      final bgr555 = 31 | (17 << 5) | (4 << 10);
      ByteData.sublistView(romBytes).setUint16(0x400 + 0x222, bgr555, Endian.little);
      // Fill first tile 64 pixels (32 bytes) with color index 1 (0x11)
      for (int i = 0; i < 32; i++) {
        romBytes[0x400 + 0x20 + i] = 0x11;
      }
      await ndsRom.writeAsBytes(romBytes);

      final artworkService = RomArtworkService();
      final decoded = await artworkService.extractNdsBannerIconRgba(ndsRom);
      expect(decoded, isNotNull);
      expect(decoded!.length, 32 * 32 * 4);
      // Pixel (0,0) should be opaque orange, pixel (0,0) of tile (1,0) at index 8 should be transparent
      expect(decoded[3], 255);
      expect(decoded[0], greaterThan(240));
      expect(decoded[8 * 4 + 3], 0);

      final ndsGame = Game(
        id: 'nds_art_test',
        title: 'HeartGold',
        romPath: ndsRom.path,
        platform: PlatformType.nds,
        romHash: 'art_hash_nds',
        gameCode: 'IPKE',
        fileSize: romBytes.length,
        createdAt: DateTime.now(),
      );
      final pngPath = await artworkService.ensureArtworkForGame(ndsGame);
      expect(pngPath, isNotNull);
      final pngBytes = await File(pngPath!).readAsBytes();
      // Check valid PNG magic bytes
      expect(pngBytes.sublist(0, 8), equals([137, 80, 78, 71, 13, 10, 26, 10]));
    });

    testWidgets('GameCard renders offline artwork when present and falls back cleanly when missing',
        (tester) async {
      final artFile = File('${tempDir.path}/cover.png');
      final gbaGame = Game(
        id: 'gba_art',
        title: 'Pokémon Emerald',
        romPath: '${tempDir.path}/em.gba',
        platform: PlatformType.gba,
        romHash: 'hash_em',
        gameCode: 'BPEE',
        fileSize: 16 * 1024 * 1024,
        createdAt: DateTime.now(),
      );
      final generatedPath = await tester.runAsync(
        () => RomArtworkService().ensureArtworkForGame(gbaGame),
      );
      expect(generatedPath, isNotNull);
      expect(File(generatedPath!).existsSync(), isTrue);

      final withArt = gbaGame.copyWith(artworkPath: generatedPath);
      await tester.pumpWidget(
        createHost(
          Scaffold(
            body: SizedBox(
              width: 170,
              height: 230,
              child: GameCard(game: withArt, occupiedSlotCount: 1),
            ),
          ),
        ),
      );
      expect(find.byType(Image), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Missing artwork path falls back cleanly to icon without throwing
      final withoutArt = gbaGame.copyWith(artworkPath: artFile.path);
      await tester.pumpWidget(
        createHost(
          Scaffold(
            body: SizedBox(
              width: 170,
              height: 230,
              child: GameCard(game: withoutArt, occupiedSlotCount: 0),
            ),
          ),
        ),
      );
      expect(find.byIcon(Icons.videogame_asset_outlined), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      PaintingBinding.instance.imageCache.clear();
    }, timeout: const Timeout(Duration(seconds: 20)));
  });

  group('5. Settings Cleanup, Import Progress & Android Classification', () {
    testWidgets('SettingsScreen shows Default Control Layout and bottom attribution without core names elsewhere',
        (tester) async {
      await tester.pumpWidget(createHost(const SettingsScreen()));
      for (int i = 0; i < 8; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.text('Default Control Layout'), findsOneWidget);
      // Ensure melonDS/mGBA do NOT appear in BIOS section
      expect(find.textContaining('melonDS boots'), findsNothing);

      // Scroll to very bottom -> verify attribution
      await tester.drag(find.byType(ListView), const Offset(0, -900));
      for (int i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Powered by melonDS and mGBA'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await emulatorService.core?.stop();
      await tester.pumpWidget(const SizedBox());
    }, timeout: const Timeout(Duration(seconds: 20)));

    testWidgets('ImportProgressModal shows CircularProgressIndicator and zero checkmark/tick during processing',
        (tester) async {
      await tester.pumpWidget(
        createHost(
          const Scaffold(
            body: ImportProgressModal(
              stage: RomImportStage.preparingStorage,
              statusText: 'Copying ROM to storage...',
              fileName: 'emerald.gba',
              progress: 0.62,
            ),
          ),
        ),
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('62%'), findsOneWidget);
      expect(find.byIcon(Icons.check_rounded), findsNothing);
      expect(tester.takeException(), isNull);
      await emulatorService.core?.stop();
      await tester.pumpWidget(const SizedBox());
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('AndroidManifest classifies Oarfish as an official Android game', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest, contains('android:appCategory="game"'));
      expect(manifest, contains('android:isGame="true"'));
    });

    testWidgets('QuickMenuDialog and GameSettingsScreen render cleanly on narrow width & 1.4x text scale',
        (tester) async {
      final game = Game(
        id: 'overflow_nds',
        title: 'Very Long Pokémon Rom Hack Title That Should Wrap Cleanly Without Clipping',
        romPath: '${tempDir.path}/hack.nds',
        platform: PlatformType.nds,
        romHash: 'hash_ovf',
        gameCode: 'IPGE',
        fileSize: 128 * 1024 * 1024,
        createdAt: DateTime.now(),
      );
      final slot = SaveSlot(
        id: 'overflow_nds_slot_1',
        gameId: game.id,
        slotNumber: 1,
        batterySavePath: '${tempDir.path}/slot_1.sav',
        isOccupied: true,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      await tester.pumpWidget(
        createHost(
          GameSettingsScreen(game: game),
          size: const Size(320, 568),
          textScale: 1.4,
        ),
      );
      for (int i = 0; i < 8; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        createHost(
          QuickMenuDialog(
            game: game,
            slot: slot,
            onQuitToHome: () {},
          ),
          size: const Size(320, 568),
          textScale: 1.2,
        ),
      );
      await tester.pump();
      expect(find.text('Controls'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);
      // Verify no duplicate layout-selection controls in Settings view
      await tester.tap(find.text('Settings'));
      await tester.pump();
      expect(find.text('Control Layout'), findsNothing);
      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.pump();
      // Open dedicated Controls section on narrow screen
      await tester.tap(find.text('Controls'));
      await tester.pump();
      expect(find.text('CONTROLS'), findsOneWidget);
      expect(find.text('Edit Layout'), findsOneWidget);
      expect(find.text('Reset Layout'), findsOneWidget);
      expect(find.text('Restore Global Default'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await emulatorService.core?.stop();
      await tester.pumpWidget(const SizedBox());
    }, timeout: const Timeout(Duration(seconds: 20)));
  });

  group('6. V2 Additional Requirements Acceptance Tests (Scenarios 1-14)', () {
    test('Scenarios 1, 7-11, 13-14: 1.0x default speed, independent 3-mode & orientation persistence, selective reset, global restore', () async {
      const gameId = 'v2_accept_game';
      const otherGameId = 'v2_other_game';

      // Scenario 1: Global default speed is 1.0x and fast-forward does not overwrite global default
      expect(globalSettings.defaultFastForwardSpeed, 1.0);

      // Save Dual Joystick portrait + landscape arrangements
      final dualConfig = ControlLayoutConfig.defaultsForMode(ControlLayoutMode.dualJoystick).copyWith(
        portrait: ControlLayoutProfile.defaultPortraitForMode(ControlLayoutMode.dualJoystick)
            .copyWithElement(
              ControlElement.leftJoystick,
              const ElementLayout(normalizedX: 0.24, normalizedY: 0.45, scale: 1.25),
            )
            .copyWithElement(
              ControlElement.povJoystick,
              const ElementLayout(normalizedX: 0.78, normalizedY: 0.48, scale: 1.30),
            ),
        landscape: ControlLayoutProfile.defaultLandscapeForMode(ControlLayoutMode.dualJoystick)
            .copyWithElement(
              ControlElement.leftJoystick,
              const ElementLayout(normalizedX: 0.42, normalizedY: 0.58, scale: 1.20),
            ),
      );
      await gameSettingsService.saveControlLayout(
        gameId,
        dualConfig,
        mode: ControlLayoutMode.dualJoystick,
      );

      // Scenario 7: Switch to Classic & customize independently
      final classicConfig = ControlLayoutConfig.defaultsForMode(ControlLayoutMode.classic).copyWith(
        portrait: ControlLayoutProfile.defaultPortraitForMode(ControlLayoutMode.classic)
            .copyWithElement(
              ControlElement.dpad,
              const ElementLayout(normalizedX: 0.28, normalizedY: 0.62, scale: 1.15),
            ),
      );
      await gameSettingsService.saveControlLayout(
        gameId,
        classicConfig,
        mode: ControlLayoutMode.classic,
      );

      // Scenario 9: Switch to Single POV Joystick + Movement Buttons & customize independently
      final povConfig = ControlLayoutConfig.defaultsForMode(ControlLayoutMode.povJoystick).copyWith(
        portrait: ControlLayoutProfile.defaultPortraitForMode(ControlLayoutMode.povJoystick)
            .copyWithElement(
              ControlElement.movementButtons,
              const ElementLayout(normalizedX: 0.22, normalizedY: 0.60, scale: 1.18),
            )
            .copyWithElement(
              ControlElement.povJoystick,
              const ElementLayout(normalizedX: 0.76, normalizedY: 0.52, scale: 1.12),
            ),
      );
      await gameSettingsService.saveControlLayout(
        gameId,
        povConfig,
        mode: ControlLayoutMode.povJoystick,
      );

      // Scenario 8 & 10 & 11: Re-read all 3 configs + portrait/landscape + game isolation
      final resolved = await gameSettingsService.getResolvedSettings(gameId, globalSettings: globalSettings);
      expect(resolved.layoutForMode(ControlLayoutMode.dualJoystick).portrait.elements[ControlElement.leftJoystick]!.normalizedX, 0.24);
      expect(resolved.layoutForMode(ControlLayoutMode.dualJoystick).portrait.elements[ControlElement.povJoystick]!.scale, 1.30);
      expect(resolved.layoutForMode(ControlLayoutMode.dualJoystick).landscape.elements[ControlElement.leftJoystick]!.normalizedX, 0.42);
      expect(resolved.layoutForMode(ControlLayoutMode.classic).portrait.elements[ControlElement.dpad]!.normalizedX, 0.28);
      expect(resolved.layoutForMode(ControlLayoutMode.povJoystick).portrait.elements[ControlElement.movementButtons]!.normalizedX, 0.22);

      // Other game remains untouched at defaults
      final otherResolved = await gameSettingsService.getResolvedSettings(otherGameId, globalSettings: globalSettings);
      expect(otherResolved.layoutForMode(ControlLayoutMode.dualJoystick).portrait.elements[ControlElement.leftJoystick]!.normalizedX, 0.19);

      // Scenario 13: Reset ONLY Classic -> Dual Joystick & POV Joystick remain unchanged
      await gameSettingsService.resetControlLayout(gameId, mode: ControlLayoutMode.classic);
      final afterReset = await gameSettingsService.getResolvedSettings(gameId, globalSettings: globalSettings);
      expect(afterReset.layoutForMode(ControlLayoutMode.classic).portrait.elements[ControlElement.dpad]!.normalizedX, 0.20);
      expect(afterReset.layoutForMode(ControlLayoutMode.dualJoystick).portrait.elements[ControlElement.leftJoystick]!.normalizedX, 0.24);
      expect(afterReset.layoutForMode(ControlLayoutMode.povJoystick).portrait.elements[ControlElement.movementButtons]!.normalizedX, 0.22);

      // Scenario 14: Save per-game override then Restore Global Default
      await globalSettings.setDefaultControlLayoutMode(ControlLayoutMode.povJoystick);
      await gameSettingsService.saveControlLayoutMode(gameId, ControlLayoutMode.dualJoystick);
      expect((await gameSettingsService.getResolvedSettings(gameId, globalSettings: globalSettings)).controlLayoutMode,
          ControlLayoutMode.dualJoystick);
      await gameSettingsService.saveControlLayoutMode(gameId, null);
      final restored = await gameSettingsService.getResolvedSettings(gameId, globalSettings: globalSettings);
      expect(restored.isUsingPerGameLayoutMode, isFalse);
      expect(restored.controlLayoutMode, ControlLayoutMode.povJoystick);
    });

    testWidgets('Scenarios 1-6 & 11-12: EmulatorScreen boots at 1.0x, edits active Dual Joystick without reverting to Classic, supports Cancel & Save & Portrait/Landscape',
        (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final game = Game(
        id: 'accept_live_nds',
        title: 'Pokémon White',
        romPath: '${tempDir.path}/white.nds',
        romHash: 'hash_white',
        gameCode: 'IRAO',
        platform: PlatformType.nds,
        fileSize: 1024,
        createdAt: DateTime.now(),
      );

      late SaveSlot slot;
      await tester.runAsync(() async {
        await storage.ensureGameDirectories(game.id);
        await storage.getSaveSlotFile(game.id, 1).writeAsBytes(Uint8List(1024));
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

      // Scenario 1: Newly launched game starts at 1.0x
      expect(emulatorService.fastForwardSpeed, 1.0);

      // Open Quick Menu -> Controls -> Select Dual Joystick
      final menuBtn = tester.getCenter(find.byType(QuickMenuHoldButton));
      final hold = await tester.startGesture(menuBtn);
      await tester.pump(const Duration(milliseconds: 1050));
      await hold.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Quick Menu displays 1.0x speed initially; tapping Speed toggles without changing global default
      expect(find.text('1.0x'), findsWidgets);
      await tester.tap(find.text('Speed'));
      await tester.pump();
      expect(emulatorService.fastForwardSpeed, 2.0);
      expect(globalSettings.defaultFastForwardSpeed, 1.0);
      await tester.tap(find.text('Speed'));
      await tester.pump();
      expect(emulatorService.fastForwardSpeed, 1.0);

      // Navigate into dedicated Controls section -> Select Dual Joystick -> Edit Layout
      await tester.tap(find.text('Controls'));
      await tester.pump();
      await tester.tap(find.text('Dual Joystick'));
      for (int i = 0; i < 6; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 30));
      }

      await tester.tap(find.text('Edit Layout'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Scenario 4: Confirm Dual Joystick remains active in edit mode (NOT reverted to Classic!)
      final controlsWidget = tester.widget<GamepadControls>(find.byType(GamepadControls));
      expect(controlsWidget.layoutMode, ControlLayoutMode.dualJoystick);
      expect(controlsWidget.isEditing, isTrue);
      expect(find.textContaining('Controls (Dual Stick)'), findsOneWidget);
      // Both joysticks (MOVE + POV) remain visible, NO Classic D-Pad arrow icons
      expect(find.text('MOVE'), findsOneWidget);
      expect(find.text('POV'), findsOneWidget);
      expect(find.byIcon(Icons.arrow_drop_up), findsNothing);

      // Scenario 5 & 12: Drag left joystick, then Cancel restores original position
      final origLeftCenter = tester.getCenter(find.text('MOVE'));
      await tester.drag(find.text('MOVE'), const Offset(25, -20), warnIfMissed: false);
      await tester.pump();
      expect(find.text('LEFTJOYSTICK'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.getCenter(find.text('MOVE')).dx, closeTo(origLeftCenter.dx, 2.0));

      // Re-enter Controls -> Edit Layout cleanly, move & resize both joysticks, and Save
      final hold2 = await tester.startGesture(menuBtn);
      await tester.pump(const Duration(milliseconds: 1050));
      await hold2.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Controls'));
      await tester.pump();
      await tester.tap(find.text('Edit Layout'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.drag(find.text('MOVE'), const Offset(36, -24), warnIfMissed: false);
      await tester.pump();
      expect(find.text('LEFTJOYSTICK'), findsOneWidget);
      // Resize left joystick via scale Slider
      await tester.drag(find.byType(Slider), const Offset(40, 0));
      await tester.pump();

      await tester.drag(find.text('POV'), const Offset(-36, -24), warnIfMissed: false);
      await tester.pump();
      expect(find.text('POVJOYSTICK'), findsOneWidget);
      await tester.drag(find.byType(Slider), const Offset(30, 0));
      await tester.pump();

      await tester.tap(find.text('Save'));
      for (int i = 0; i < 8; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 30));
      }

      // Scenario 6: New positions + resized scales persisted cleanly and Dual Joystick input still works
      final savedDual = await tester.runAsync(
        () => gameSettingsService.getControlLayout(game.id, mode: ControlLayoutMode.dualJoystick),
      );
      expect(savedDual!.portrait.elements[ControlElement.leftJoystick]!.normalizedX, greaterThan(0.19));
      expect(savedDual.portrait.elements[ControlElement.leftJoystick]!.scale, greaterThan(1.0));
      expect(savedDual.portrait.elements[ControlElement.povJoystick]!.normalizedX, lessThan(0.81));
      expect(savedDual.portrait.elements[ControlElement.povJoystick]!.scale, greaterThan(1.0));

      // Functional input check after repositioning & resizing: swipe Right on moved/resized MOVE stick
      final activeMove = await tester.startGesture(tester.getCenter(find.text('MOVE')));
      await tester.pump();
      await activeMove.moveBy(const Offset(35, 0));
      await tester.pump();
      final core = emulatorService.core as PokeVaultCoreAdapter;
      expect(core.currentKeyMask & EmulatorKeys.right, isNonZero);
      await activeMove.up();
      await tester.pump();
      expect(core.currentKeyMask & EmulatorKeys.right, 0);

      // Scenario 11: Switching orientation to Landscape loads Landscape arrangement cleanly without overlap
      tester.view.physicalSize = const Size(840, 380);
      await tester.pump();
      final wings = tester.widgetList<GamepadControls>(find.byType(GamepadControls)).toList();
      expect(wings.length, 2);
      expect(wings[0].layoutMode, ControlLayoutMode.dualJoystick);

      // Also verify ControlLayoutEditor honors Dual Joystick (no fallback to Classic!)
      await tester.pumpWidget(
        createHost(
          ControlLayoutEditor(game: game, initialIsLandscape: true),
          size: const Size(840, 380),
        ),
      );
      for (int i = 0; i < 6; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 30));
      }
      expect(find.text('Dual Stick (Landscape)'), findsOneWidget);
      expect(find.text('POV'), findsOneWidget);

      await emulatorService.core?.stop();
      await tester.pumpWidget(const SizedBox());
    }, timeout: const Timeout(Duration(seconds: 30)));
  });
}
