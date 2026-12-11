import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../data/database/app_database.dart';
import '../data/models/game.dart';
import '../data/models/save_backup.dart';
import '../data/models/save_slot.dart';
import '../data/storage/app_storage_manager.dart';
import '../features/emulator/emulator_adapter.dart';
import '../features/emulator/emulator_adapter_impl.dart';
import 'backup_service.dart';
import 'bios_service.dart';
import 'native_emulator_bridge.dart';
import 'saf_bridge.dart';
import 'save_manager_service.dart';
import 'save_slot_service.dart';
import 'settings_service.dart';

/// Zone-safe FIFO async mutex for serializing singleton operations without
/// chaining completed Futures across distinct widget/test Zones.
class _AsyncMutex {
  bool _locked = false;
  final List<Completer<void>> _waiters = <Completer<void>>[];

  Future<T> synchronized<T>(Future<T> Function() action) async {
    if (_locked) {
      final waiter = Completer<void>();
      _waiters.add(waiter);
      await waiter.future;
    }
    _locked = true;
    try {
      return await action();
    } finally {
      if (_waiters.isNotEmpty) {
        final next = _waiters.removeAt(0);
        if (!next.isCompleted) {
          next.complete();
        }
      } else {
        _locked = false;
      }
    }
  }
}

class EmulatorService extends ChangeNotifier {
  static final EmulatorService _instance = EmulatorService._internal();
  factory EmulatorService() => _instance;
  EmulatorService._internal();

  final SaveSlotService _saveSlotService = SaveSlotService();
  final BackupService _backupService = BackupService();
  final BiosService _biosService = BiosService();
  final AppStorageManager _storage = AppStorageManager();
  final SettingsService _settingsService = SettingsService();
  final AppDatabase _db = AppDatabase();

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
  String? _lastSaveError;

  // Sequential async mutexes preventing concurrent launch / battery save / shutdown races
  final _AsyncMutex _saveMutex = _AsyncMutex();
  final _AsyncMutex _launchMutex = _AsyncMutex();

  bool get hasSessionCheckpoint => _hasSessionCheckpoint;
  bool get sessionStartedAsNew => _sessionStartedAsNew;
  bool get checkpointFailed => _checkpointFailed;
  String? get lastSaveError => _lastSaveError;

  Future<T> _withSaveLock<T>(Future<T> Function() action) =>
      _saveMutex.synchronized(action);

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

  /// Launches a specific game and save instance into the emulator following strict safe ordering:
  /// 1. Resolve ROM & verify folder/file accessibility
  /// 2. Resolve expected save file path alongside ROM
  /// 3. Read & validate existing save data BEFORE initializing core (never overwrite corrupted/unreadable saves)
  /// 4. Clean core scratch directory & initialize core + load ROM
  /// 5. Load & verify battery save into core before starting gameplay
  Future<bool> launchGame(Game game, SaveSlot slot) =>
      _launchMutex.synchronized(() => _launchGameInternal(game, slot));

  Future<bool> _launchGameInternal(Game game, SaveSlot slot) async {
      // 1. If a game is already running, exit cleanly first
      if (_runningGame != null) {
        await exitCurrentGame();
      }

      _lastSaveError = null;
      await NativeEmulatorBridge.setAndroidGameState(isLoading: true, isPlaying: false);

      // 2. Verify ROM accessibility before touching core or save state
      if (game.isSafUri) {
        if (game.folderUri != null && game.folderUri!.isNotEmpty) {
          final access = await SafBridge.checkFolderAccess(game.folderUri!);
          if (!access.isAccessible) {
            final msg = access.errorMessage ?? 'ROM folder is inaccessible or permission was revoked.';
            _lastSaveError = msg;
            await NativeEmulatorBridge.setAndroidGameState(isLoading: false, isPlaying: false);
            throw FileSystemException(msg, game.romPath);
          }
        }
      } else if (game.romPath.isNotEmpty) {
        final romFile = File(game.romPath);
        if (!await romFile.exists()) {
          final msg = 'ROM file not found at ${game.romPath}';
          _lastSaveError = msg;
          await NativeEmulatorBridge.setAndroidGameState(isLoading: false, isPlaying: false);
          throw FileSystemException(msg, game.romPath);
        }
      }

      // 3. Resolve authoritative instance save destination (SAF safsave:: or alongside ROM)
      final currentSlot = (await _db.getSaveSlot(game.id, slot.slotNumber)) ?? slot;
      String effectiveSavePath = currentSlot.batterySavePath;
      if (effectiveSavePath.isEmpty) {
        effectiveSavePath = _storage.resolveInstanceSavePath(game, currentSlot.slotNumber);
      }
      var effectiveSlot = currentSlot.batterySavePath == effectiveSavePath
          ? currentSlot
          : currentSlot.copyWith(batterySavePath: effectiveSavePath);

      // Clean up any leftover temp files from interrupted previous sessions
      final savesDir = _storage.getGameSavesDirectory(game.id);
      await _storage.recoverInterruptedWrites(savesDir);
      if (!game.isSafUri && game.romPath.isNotEmpty) {
        await _storage.recoverInterruptedWrites(Directory(p.dirname(game.romPath)));
      }

      // Read & validate existing battery save BEFORE initializing emulator core.
      // Missing saves on fresh instances (isOccupied == false) are normal first launches.
      final saveRead = await SafBridge.readSaveResult(effectiveSlot.batterySavePath);
      Uint8List? existingSaveBytes;
      if (saveRead.isPermissionDenied) {
        final msg = saveRead.error ??
            'ROM folder read permission was revoked. Please reselect your ROM folder.';
        _lastSaveError = msg;
        await NativeEmulatorBridge.setAndroidGameState(isLoading: false, isPlaying: false);
        throw FileSystemException(msg, effectiveSlot.batterySavePath);
      } else if (saveRead.isError) {
        final msg = saveRead.error ??
            'Failed reading save file "${effectiveSlot.saveFileDisplayName}".';
        _lastSaveError = msg;
        await NativeEmulatorBridge.setAndroidGameState(isLoading: false, isPlaying: false);
        throw FileSystemException(msg, effectiveSlot.batterySavePath);
      } else if (saveRead.isFound) {
        existingSaveBytes = saveRead.bytes!;
        final validation = SaveManagerService().validateSaveBytes(existingSaveBytes, game.platform);
        if (!validation.isValid) {
          final msg = 'Existing save file "${effectiveSlot.saveFileDisplayName}" cannot be loaded: '
              '${validation.errorMessage ?? 'invalid format'}. Original file preserved.';
          _lastSaveError = msg;
          await NativeEmulatorBridge.setAndroidGameState(isLoading: false, isPlaying: false);
          throw StateError(msg);
        }
      } else if (effectiveSlot.isOccupied) {
        final msg = 'Expected save file "${effectiveSlot.saveFileDisplayName}" was not found. '
            'If it was removed externally, refresh Game Details before starting a new game.';
        _lastSaveError = msg;
        await NativeEmulatorBridge.setAndroidGameState(isLoading: false, isPlaying: false);
        throw FileSystemException(msg, effectiveSlot.batterySavePath);
      }

    // Prepare clean isolated core scratch directory (remove any stale .sav/.srm before core init)
    final isolatedSaveDir = _storage.getIsolatedSaveDir(game.id, effectiveSlot.slotNumber);
    if (await isolatedSaveDir.exists()) {
      for (final entity in isolatedSaveDir.listSync(followLinks: false)) {
        if (entity is File) {
          final lower = entity.path.toLowerCase();
          if (lower.endsWith('.sav') || lower.endsWith('.srm') || lower.endsWith('.tmp')) {
            try {
              entity.deleteSync();
            } catch (_) {}
          }
        }
      }
    } else {
      await isolatedSaveDir.create(recursive: true);
    }

    // Ensure any stale unstarted adapter is released before initializing a new core
    if (_core != null) {
      await _core!.release();
      _core = null;
    }

    // 4. Select and initialize core adapter with isolated scratch dir
    final platform = game.platform;
    final adapter = PokeVaultCoreAdapter(platform: platform);
    _core = adapter;

    try {
      await _biosService.initialize();
      final directBoot = await _biosService.isDirectBootEnabled();
      final biosDir = _biosService.biosDirectory.path;

      await adapter.initialize(
        biosDir: biosDir,
        saveDir: isolatedSaveDir.path,
        directBoot: directBoot,
      );

      // 5. Load ROM via SAF file descriptor (Android content://) or local file path
      final romLoaded = await adapter.loadRom(
        game.romPath,
        savPath: effectiveSlot.batterySavePath,
        romDisplayName: game.effectiveRomFileName,
      );
      if (!romLoaded) {
        throw FileSystemException('Failed to load ROM at ${game.romPath}', game.romPath);
      }

      // 6. Checkpoint existing save for rollback & verify core loaded existing save data
      bool loadedExisting = false;
      if (existingSaveBytes != null && existingSaveBytes.isNotEmpty) {
        try {
          final checkpointFile = _storage.getSessionCheckpointFile(game.id, effectiveSlot.slotNumber);
          await _storage.atomicWriteBytes(checkpointFile, existingSaveBytes);
          _hasSessionCheckpoint = true;
          _sessionStartedAsNew = false;
          _checkpointFailed = false;
        } catch (_) {
          _hasSessionCheckpoint = false;
          _sessionStartedAsNew = false;
          _checkpointFailed = true;
        }

        loadedExisting = await adapter.loadBattery(effectiveSlot.batterySavePath);
        if (!loadedExisting) {
          final nativeErr = await NativeEmulatorBridge.getLastSaveError();
          final errMsg = nativeErr.isNotEmpty
              ? nativeErr
              : 'Emulator core failed to load battery save "${effectiveSlot.saveFileDisplayName}".';
          _lastSaveError = errMsg;
          throw StateError(errMsg);
        }

        if (!effectiveSlot.isOccupied) {
          effectiveSlot = effectiveSlot.copyWith(isOccupied: true, updatedAt: DateTime.now());
          await _db.updateSaveSlot(effectiveSlot);
        }
      } else {
        _hasSessionCheckpoint = false;
        _sessionStartedAsNew = true;
        _checkpointFailed = false;
      }

      debugPrint(
        '[Oarfish Launch] romDisplayName=${game.effectiveRomFileName} romPath=${game.romPath} '
        'gameId=${game.id} instance=${effectiveSlot.slotNumber} '
        'saveFile=${effectiveSlot.saveFileDisplayName} saveDest=${effectiveSlot.batterySavePath} '
        'saveBytes=${existingSaveBytes?.length ?? 0} core=${adapter.coreIdentifier} '
        'loadedExisting=$loadedExisting newSave=${!loadedExisting}',
      );

      // 7. Apply user audio volume and default 1.0x speed
      await _settingsService.initialize();
      adapter.setVolume(_settingsService.audioVolume);
      adapter.setFastForward(_settingsService.defaultFastForwardSpeed);

      // 8. Start emulation
      await adapter.start();
    } catch (_) {
      try {
        await adapter.release();
      } catch (_) {}
      if (identical(_core, adapter)) {
        _core = null;
      }
      await NativeEmulatorBridge.setAndroidGameState(isLoading: false, isPlaying: false);
      rethrow;
    }
    _runningGame = game;
    _runningSlot = effectiveSlot;
    _sessionPlaytimeSeconds = 0;

    // 9. Start Playtime tracker and periodic backup timers
    _startTimers(game.id, effectiveSlot.slotNumber);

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

    // Checkpoint battery save & rolling backup every 45 seconds
    // (Note: Native C++ emulation loop also syncs dirty SRAM to disk every 3s!)
    _periodicAutosaveTimer?.cancel();
    _periodicAutosaveTimer = Timer.periodic(const Duration(seconds: 45), (timer) async {
      if (_core != null && _core!.isRunning && !_core!.isPaused) {
        await checkpointBatterySave(BackupType.periodic);
      }
    });
  }

  /// Synchronized, serialized battery save flush & optional backup creation.
  /// Returns true if flushed cleanly (or no dirty data existed); returns false and sets [lastSaveError] on failure.
  Future<bool> checkpointBatterySave(BackupType backupType) {
    return _withSaveLock<bool>(() async {
      final core = _core;
      final slot = _runningSlot;
      final game = _runningGame;
      if (slot == null || core == null || game == null) return true;

      final saved = await core.saveBattery(slot.batterySavePath);
      if (!saved) {
        final nativeErr = await NativeEmulatorBridge.getLastSaveError();
        _lastSaveError = nativeErr.isNotEmpty
            ? nativeErr
            : 'Failed to flush battery save for ${game.title} (Instance ${slot.slotNumber}).';
        notifyListeners();
        return false;
      }

      _lastSaveError = null;

      // Ensure DB reflects occupied status once non-empty save exists at destination (SAF or local)
      if (await SafBridge.saveExistsAndNonEmpty(slot.batterySavePath)) {
        if (!slot.isOccupied) {
          final updated = slot.copyWith(isOccupied: true, updatedAt: DateTime.now());
          await _db.updateSaveSlot(updated);
          _runningSlot = updated;
        }
        try {
          await _backupService.createBackup(slotId: slot.id, backupType: backupType);
        } catch (e) {
          debugPrint('Non-fatal backup error: $e');
        }
      }
      return true;
    });
  }

  /// Checks whether a specific game and slot are currently running in the emulator
  bool isSlotRunning(String gameId, int slotNumber) {
    return _core != null &&
        _core!.isRunning &&
        _runningGame?.id == gameId &&
        _runningSlot?.slotNumber == slotNumber;
  }

  /// Synchronizes and flushes pending battery save RAM to disk safely before export
  Future<bool> flushSaveForExport({required String gameId, required int slotNumber}) {
    return _withSaveLock<bool>(() async {
      if (!isSlotRunning(gameId, slotNumber)) return true;

      final core = _core!;
      final slot = _runningSlot!;
      final wasPaused = core.isPaused;
      if (!wasPaused) {
        await core.pause();
      }
      try {
        final saved = await core.saveBattery(slot.batterySavePath);
        if (!saved) {
          final nativeErr = await NativeEmulatorBridge.getLastSaveError();
          _lastSaveError = nativeErr.isNotEmpty ? nativeErr : 'Export flush failed.';
        }
        return saved;
      } finally {
        if (!wasPaused && _core != null && _core!.isRunning) {
          await _core!.resume();
        }
      }
    });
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

  /// Toggles fast forward between 1.0x and [targetSpeed] (default 2.0x)
  void toggleFastForward({double targetSpeed = 2.0}) {
    if (_core == null) return;
    final resolvedTarget = targetSpeed > 1.0 ? targetSpeed : 2.0;
    final newSpeed = _core!.fastForwardSpeed > 1.0 ? 1.0 : resolvedTarget;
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
  Future<bool> exitCurrentGame() async {
    return await quitWithSaving();
  }

  /// Pauses, flushes battery save RAM, backs up, and cleanly stops emulation.
  /// Returns true if battery save persisted cleanly, false if save failed.
  Future<bool> quitWithSaving() async {
    if (_core == null && _runningGame == null) return true;

    // Stop timers immediately
    _playtimeTimer?.cancel();
    _playtimeTimer = null;
    _periodicAutosaveTimer?.cancel();
    _periodicAutosaveTimer = null;

    // Pause before flushing to synchronize emulation thread
    if (_core != null && _core!.isRunning && !_core!.isPaused) {
      await _core!.pause();
    }

    // Wait for any in-flight save + execute pre-unload flush
    bool savedOk = true;
    final game = _runningGame;
    final slot = _runningSlot;
    if (slot != null) {
      savedOk = await checkpointBatterySave(BackupType.manual);
    }

    // Stop and release native core (C++ unloadCurrentCore also captures post-unload melonDS flush!)
    await _withSaveLock<void>(() async {
      if (_core != null) {
        await _core!.stop();
        await _core!.release();
        _core = null;
      }

      final errAfterRelease = await NativeEmulatorBridge.getLastSaveError();
      if (errAfterRelease.isNotEmpty) {
        _lastSaveError = errAfterRelease;
        savedOk = false;
      }

      // Refresh instance backup after core unload if a save file was written during unload
      if (slot != null && game != null) {
        if (await SafBridge.saveExistsAndNonEmpty(slot.batterySavePath)) {
          if (!slot.isOccupied) {
            await _db.updateSaveSlot(slot.copyWith(isOccupied: true, updatedAt: DateTime.now()));
          }
          try {
            await _backupService.createBackup(slotId: slot.id, backupType: BackupType.manual);
          } catch (_) {}
        }

        // Remove session checkpoint only once shutdown finished safely
        try {
          final cpFile = _storage.getSessionCheckpointFile(game.id, slot.slotNumber);
          if (await cpFile.exists()) {
            await cpFile.delete();
          }
        } catch (_) {}
      }
    });

    _runningGame = null;
    _runningSlot = null;
    _sessionPlaytimeSeconds = 0;
    _hasSessionCheckpoint = false;
    _sessionStartedAsNew = false;
    _checkpointFailed = false;
    notifyListeners();
    return savedOk;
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

    await _withSaveLock<void>(() async {
      // Stop core immediately without saving memory
      if (_core != null) {
        await _core!.stop();
        await _core!.release();
        _core = null;
      }

      if (game != null && slot != null) {
        final cpFile = _storage.getSessionCheckpointFile(game.id, slot.slotNumber);
        final coreDir = _storage.getIsolatedSaveDir(game.id, slot.slotNumber);

        if (_sessionStartedAsNew) {
          // Playthrough was started fresh: delete any newly created battery save
          await SafBridge.deleteSaveFile(slot.batterySavePath);
          if (await coreDir.exists()) {
            try {
              await coreDir.delete(recursive: true);
            } catch (_) {}
          }
          await _db.updateSaveSlot(slot.copyWith(isOccupied: false, updatedAt: DateTime.now()));
        } else if (_hasSessionCheckpoint && await cpFile.exists()) {
          // Revert session: restore initial checkpoint bytes back to instance destination (SAF or local)
          try {
            final cpBytes = await cpFile.readAsBytes();
            final restoreRes = await SafBridge.writeSaveBytesAtomic(slot.batterySavePath, cpBytes);
            if (restoreRes.ok) {
              await cpFile.delete();
              if (await coreDir.exists()) {
                await coreDir.delete(recursive: true);
              }
            } else {
              _lastSaveError = restoreRes.error;
            }
          } catch (_) {}
        }
      }
    });

    _runningGame = null;
    _runningSlot = null;
    _sessionPlaytimeSeconds = 0;
    _hasSessionCheckpoint = false;
    _sessionStartedAsNew = false;
    _checkpointFailed = false;
    _lastSaveError = null;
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
    _playtimeTimer?.cancel();
    _playtimeTimer = null;
    _periodicAutosaveTimer?.cancel();
    _periodicAutosaveTimer = null;
    _runningGame = null;
    _runningSlot = null;
    _core = null;
    _sessionPlaytimeSeconds = 0;
    _lastSaveError = null;
  }
}
