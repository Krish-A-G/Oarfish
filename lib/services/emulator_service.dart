import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../data/models/game.dart';
import '../data/models/save_backup.dart';
import '../data/models/save_slot.dart';
import '../data/storage/app_storage_manager.dart';
import '../features/emulator/emulator_adapter.dart';
import '../features/emulator/emulator_adapter_impl.dart';
import 'backup_service.dart';
import 'bios_service.dart';
import 'native_emulator_bridge.dart';
import 'save_slot_service.dart';
import 'settings_service.dart';

class EmulatorService extends ChangeNotifier {
  static final EmulatorService _instance = EmulatorService._internal();
  factory EmulatorService() => _instance;
  EmulatorService._internal();

  final SaveSlotService _saveSlotService = SaveSlotService();
  final BackupService _backupService = BackupService();
  final BiosService _biosService = BiosService();
  final AppStorageManager _storage = AppStorageManager();
  final SettingsService _settingsService = SettingsService();

  EmulatorCoreAdapter? _core;
  Game? _runningGame;
  SaveSlot? _runningSlot;
  Timer? _playtimeTimer;
  Timer? _periodicAutosaveTimer;
  int _sessionPlaytimeSeconds = 0;
  bool _isMuted = false;

  // Session-start battery save checkpoint tracking for rollback
  bool _hasSessionCheckpoint = false;
  bool _sessionStartedAsNew = false;
  bool _checkpointFailed = false;

  bool get hasSessionCheckpoint => _hasSessionCheckpoint;
  bool get sessionStartedAsNew => _sessionStartedAsNew;
  bool get checkpointFailed => _checkpointFailed;

  void toggleMute() {
    _isMuted = !_isMuted;
    NativeEmulatorBridge.setMute(_isMuted);
    notifyListeners();
  }

  void setMuted(bool muted) {
    _isMuted = muted;
    NativeEmulatorBridge.setMute(muted);
    notifyListeners();
  }

  EmulatorCoreAdapter? get core => _core;
  Game? get runningGame => _runningGame;
  SaveSlot? get runningSlot => _runningSlot;
  bool get isRunning => _core?.isRunning ?? false;
  bool get isPaused => _core?.isPaused ?? false;
  double get fastForwardSpeed => _core?.fastForwardSpeed ?? 1.0;
  bool get isMuted => _isMuted;
  int get sessionPlaytime => _sessionPlaytimeSeconds;

  int? get topTextureId => _core?.topTextureId;
  int? get bottomTextureId => _core?.bottomTextureId;

  /// Launches a specific game and save slot into the emulator
  Future<bool> launchGame(Game game, SaveSlot slot) async {
    // 1. If a game is already running, exit cleanly first
    if (_runningGame != null) {
      await exitCurrentGame();
    }

    // 2. Select and initialize core adapter
    final platform = game.platform;
    _core = PokeVaultCoreAdapter(platform: platform);

    await _biosService.initialize();
    final directBoot = await _biosService.isDirectBootEnabled();
    final biosDir = _biosService.biosDirectory.path;

    await _core!.initialize(biosDir: biosDir, directBoot: directBoot);

    // 3. Load ROM
    final romLoaded = await _core!.loadRom(game.romPath, savPath: slot.batterySavePath);
    if (!romLoaded) {
      await _core!.release();
      _core = null;
      throw FileSystemException('Failed to load ROM at ${game.romPath}');
    }

    // 4. Checkpoint battery save for session rollback & load if exists
    final batterySaveFile = File(slot.batterySavePath);
    if (await batterySaveFile.exists() && await batterySaveFile.length() > 0) {
      try {
        final checkpointFile = _storage.getSessionCheckpointFile(game.id, slot.slotNumber);
        if (!await checkpointFile.parent.exists()) {
          await checkpointFile.parent.create(recursive: true);
        }
        await batterySaveFile.copy(checkpointFile.path);
        _hasSessionCheckpoint = true;
        _sessionStartedAsNew = false;
        _checkpointFailed = false;
      } catch (_) {
        _hasSessionCheckpoint = false;
        _sessionStartedAsNew = false;
        _checkpointFailed = true;
      }
      await _core!.loadBattery(batterySaveFile.path);
    } else {
      _hasSessionCheckpoint = false;
      _sessionStartedAsNew = true;
      _checkpointFailed = false;
    }

    // 5. Apply user settings (volume & default speed)
    await _settingsService.initialize();
    _core!.setVolume(_settingsService.audioVolume);
    if (_settingsService.defaultFastForwardSpeed > 1.0) {
      _core!.setFastForward(_settingsService.defaultFastForwardSpeed);
    }

    // 6. Start emulation
    await _core!.start();
    _runningGame = game;
    _runningSlot = slot;
    _sessionPlaytimeSeconds = 0;

    // 7. Start Playtime tracker and periodic autosave timers
    _startTimers(game.id, slot.slotNumber);

    notifyListeners();
    return true;
  }

  void _startTimers(String gameId, int slotNumber) {
    _playtimeTimer?.cancel();
    _periodicAutosaveTimer?.cancel();

    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    _playtimeTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_core != null && _core!.isRunning && !_core!.isPaused) {
        _sessionPlaytimeSeconds++;
        if (_sessionPlaytimeSeconds % 10 == 0) {
          // Persist playtime increment periodically
          _saveSlotService.recordPlaytime(
            gameId: gameId,
            slotNumber: slotNumber,
            additionalSeconds: 10,
          );
        }
        notifyListeners();
      }
    });

    // Checkpoint battery save every 60 seconds
    _periodicAutosaveTimer?.cancel();
    _periodicAutosaveTimer = Timer.periodic(const Duration(seconds: 60), (timer) async {
      if (_core != null && _core!.isRunning) {
        await checkpointBatterySave(BackupType.periodic);
      }
    });
  }

  /// Checkpoints the battery save to disk atomically and creates a backup
  Future<void> checkpointBatterySave(BackupType backupType) async {
    if (_runningSlot == null || _core == null) return;
    final slot = _runningSlot!;
    final saveFile = File(slot.batterySavePath);

    // Tell core to flush battery memory to disk
    await _core!.saveBattery(saveFile.path);

    // Create rolling backup
    await _backupService.createBackup(slotId: slot.id, backupType: backupType);
  }

  /// Checks whether a specific game and slot are currently running in the emulator
  bool isSlotRunning(String gameId, int slotNumber) {
    return _core != null &&
        _core!.isRunning &&
        _runningGame?.id == gameId &&
        _runningSlot?.slotNumber == slotNumber;
  }

  /// Synchronizes and flushes pending battery save RAM to disk safely before export
  Future<bool> flushSaveForExport({required String gameId, required int slotNumber}) async {
    if (!isSlotRunning(gameId, slotNumber)) return true;

    final wasPaused = _core!.isPaused;
    if (!wasPaused) {
      await _core!.pause();
    }
    try {
      final slot = _runningSlot!;
      final saveFile = File(slot.batterySavePath);
      final saved = await _core!.saveBattery(saveFile.path);
      return saved;
    } finally {
      if (!wasPaused && _core != null && _core!.isRunning) {
        await _core!.resume();
      }
    }
  }

  /// Sets gamepad / touch key bitmask
  void setInputKeys(int keyMask) {
    _core?.setInputKeys(keyMask);
  }

  /// Sets Nintendo DS touch screen coordinates
  void setTouch(int x, int y, bool isTouching) {
    _core?.setTouch(x, y, isTouching);
  }

  /// Pauses gameplay
  Future<void> pause() async {
    if (_core != null && _core!.isRunning && !_core!.isPaused) {
      await _core!.pause();
      notifyListeners();
    }
  }

  /// Resumes gameplay
  Future<void> resume() async {
    if (_core != null && _core!.isRunning && _core!.isPaused) {
      await _core!.resume();
      notifyListeners();
    }
  }

  /// Sets fast forward speed multiplier
  void setFastForward(double multiplier) {
    _core?.setFastForward(multiplier);
    notifyListeners();
  }

  /// Toggles fast forward between 1.0x and 2.0x
  void toggleFastForward() {
    if (_core == null) return;
    final newSpeed = _core!.fastForwardSpeed > 1.0 ? 1.0 : 2.0;
    setFastForward(newSpeed);
  }

  /// Cycles fast forward speed between 1.0x, 2.0x, and 4.0x
  void cycleFastForward() {
    if (_core == null) return;
    final current = _core!.fastForwardSpeed;
    double next = 1.0;
    if (current == 1.0) {
      next = 2.0;
    } else if (current == 2.0) {
      next = 4.0;
    } else {
      next = 1.0;
    }
    setFastForward(next);
  }

  /// Safely exits the currently running game session with saving
  Future<void> exitCurrentGame() async {
    await quitWithSaving();
  }

  /// Pauses, flushes battery save RAM, backs up, and cleanly stops emulation
  Future<void> quitWithSaving() async {
    if (_core == null && _runningGame == null) return;

    // Stop timers immediately
    _playtimeTimer?.cancel();
    _playtimeTimer = null;
    _periodicAutosaveTimer?.cancel();
    _periodicAutosaveTimer = null;

    // Checkpoint battery save on exit
    if (_runningSlot != null) {
      await checkpointBatterySave(BackupType.manual);
    }

    // Clean up session checkpoint file
    if (_runningGame != null && _runningSlot != null) {
      try {
        final cpFile = _storage.getSessionCheckpointFile(_runningGame!.id, _runningSlot!.slotNumber);
        if (await cpFile.exists()) {
          await cpFile.delete();
        }
      } catch (_) {}
    }

    // Release emulator resources
    if (_core != null) {
      await _core!.stop();
      await _core!.release();
      _core = null;
    }

    _runningGame = null;
    _runningSlot = null;
    _sessionPlaytimeSeconds = 0;
    _hasSessionCheckpoint = false;
    _sessionStartedAsNew = false;
    _checkpointFailed = false;
    notifyListeners();
  }

  /// Stops emulation and reverts battery save to session-start checkpoint (discarding autosaves)
  Future<void> quitWithoutSaving() async {
    if (_checkpointFailed) {
      throw StateError('Cannot safely discard session without a valid initial checkpoint.');
    }

    _playtimeTimer?.cancel();
    _playtimeTimer = null;
    _periodicAutosaveTimer?.cancel();
    _periodicAutosaveTimer = null;

    final game = _runningGame;
    final slot = _runningSlot;

    // Stop core immediately without saving memory
    if (_core != null) {
      await _core!.stop();
      await _core!.release();
      _core = null;
    }

    if (game != null && slot != null) {
      final slotFile = File(slot.batterySavePath);
      final cpFile = _storage.getSessionCheckpointFile(game.id, slot.slotNumber);

      if (_sessionStartedAsNew) {
        // Playthrough was started fresh: delete any newly created battery save
        if (await slotFile.exists()) {
          try {
            await slotFile.delete();
          } catch (_) {}
        }
      } else if (_hasSessionCheckpoint && await cpFile.exists()) {
        // Revert session: restore initial checkpoint over active slot file
        try {
          await cpFile.copy(slotFile.path);
          await cpFile.delete();
        } catch (_) {}
      }
    }

    _runningGame = null;
    _runningSlot = null;
    _sessionPlaytimeSeconds = 0;
    _hasSessionCheckpoint = false;
    _sessionStartedAsNew = false;
    _checkpointFailed = false;
    notifyListeners();
  }

  /// Saves exact emulator serialization state to specified slot (1..5)
  Future<bool> saveState(int stateSlotNumber) async {
    if (_core == null || _runningGame == null) return false;
    final stateFile = _storage.getSaveStateFile(_runningGame!.id, stateSlotNumber);
    return await _core!.saveState(stateFile.path);
  }

  /// Restores exact emulator serialization state from specified slot (1..5)
  Future<bool> loadState(int stateSlotNumber) async {
    if (_core == null || _runningGame == null) return false;
    final stateFile = _storage.getSaveStateFile(_runningGame!.id, stateSlotNumber);
    return await _core!.loadState(stateFile.path);
  }

  /// Adjusts active emulator volume (0.0 to 1.0)
  void setVolume(double volume) {
    _core?.setVolume(volume);
  }

  @visibleForTesting
  void setRunningForTesting(Game game, SaveSlot slot, EmulatorCoreAdapter core) {
    _runningGame = game;
    _runningSlot = slot;
    _core = core;
  }

  @visibleForTesting
  void clearRunningForTesting() {
    _runningGame = null;
    _runningSlot = null;
    _core = null;
    _sessionPlaytimeSeconds = 0;
  }
}
