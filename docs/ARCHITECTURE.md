# Oarfish — System Architecture Specification

## 1. Executive Summary

**Oarfish** is an offline, multi-instance Pokémon game launcher and emulation frontend for Android. The application provides four completely independent gaming environments ("instances"), enabling users to play Game Boy Advance (GBA) and Nintendo DS (NDS) Pokémon titles—including popular community ROM hacks—with isolated save files, save states, configurations, playtime counters, and rolling backup histories.

This document outlines the high-level architecture, module boundaries, data flow, thread model, and platform integration bridges.

---

## 2. High-Level Architectural Diagram

```
+--------------------------------------------------------------------------+
|                            Oarfish UI Layer                            |
|  (Flutter / Dart - Material 3 / Custom Dark Glassmorphism UI)            |
|                                                                          |
|  +--------------------+  +--------------------+  +--------------------+  |
|  |    Home Screen     |  | 4-Instance Dash    |  |    Game Library    |  |
|  | (Recent, Active)   |  | (Slots 1, 2, 3, 4) |  | (SAF, Metadata)    |  |
|  +--------------------+  +--------------------+  +--------------------+  |
|  +--------------------+  +--------------------+  +--------------------+  |
|  |  Emulator Surface  |  |  On-Screen Controls|  |  Settings & Audio  |  |
|  |  (GBA/NDS Layout)  |  | (D-pad, A/B/X/Y/L/R|  | (Display, Latency) |  |
|  +--------------------+  +--------------------+  +--------------------+  |
+--------------------------------------------------------------------------+
                                    |
                                    v
+--------------------------------------------------------------------------+
|                         Application Service Layer                         |
|                                                                          |
|  +---------------------+  +---------------------+  +-------------------+ |
|  | InstanceManager     |  | SaveManagerService  |  | BackupService     | |
|  | - 4 Isolated Slots  |  | - Atomic .sav/.dsv  |  | - Rolling backups | |
|  | - State Transitions |  | - Format validation |  | - Restore engine  | |
|  +---------------------+  +---------------------+  +-------------------+ |
|  +---------------------+  +---------------------+  +-------------------+ |
|  | RomImportService    |  | RomMetadataService  |  | ControllerService | |
|  | - SAF stream import |  | - SHA-256 & Title   |  | - Gamepad / Touch | |
|  +---------------------+  +---------------------+  +-------------------+ |
+--------------------------------------------------------------------------+
                                    |
                  +-----------------+-----------------+
                  |                                   |
                  v                                   v
+------------------------------------+  +----------------------------------+
|        Local Data & Storage        |  |    Emulator Abstraction Layer    |
|                                    |  |                                  |
|  +-------------------------------+ |  |  +-----------------------------+ |
|  | SQLite Database               | |  |  | EmulatorCore Interface      | |
|  | - games, instances            | |  |  | - init, loadRom, stepFrame  | |
|  | - save_backups, save_states   | |  |  | - saveBattery, loadBattery  | |
|  +-------------------------------+ |  |  | - saveState, loadState      | |
|  +-------------------------------+ |  |  +-----------------------------+ |
|  | Isolated File Tree            | |  |                 |                |
|  | /instances/slot_{1..4}/       | |  |         +-------+-------+        |
|  |   - battery_save/             | |  |         |               |        |
|  |   - save_states/              | |  |         v               v        |
|  |   - backups/                  | |  |    +---------+     +----------+  |
|  |   - config.json               | |  |    | GBA     |     | NDS      |  |
|  | /library/roms/                | |  |    | Adapter |     | Adapter  |  |
|  +-------------------------------+ |  |    +---------+     +----------+  |
+------------------------------------+  +----------------------------------+
                                                          |
                                           Platform Channel / Native FFI
                                                          |
                                                          v
+--------------------------------------------------------------------------+
|                       Native Android Engine Layer                        |
|                                                                          |
|  +------------------------------------+  +----------------------------+  |
|  | Kotlin Platform Channel Gateway    |  | Android Audio & Graphics   |  |
|  | - MethodChannel: Lifecycle & State |  | - Oboe / AAudio 44.1/48kHz |  |
|  | - SurfaceTexture / Native Window   |  | - OpenGL ES / ANativeWindow|  |
|  +------------------------------------+  +----------------------------+  |
|                                     |                                    |
|                                     v                                    |
|  +--------------------------------------------------------------------+  |
|  | Native C/C++ Emulator Cores (NDK ARM64 / x86_64)                   |  |
|  | - mGBA (libmgba core: GBA, ARM7TDMI JIT/Interpreter)               |  |
|  | - melonDS (ARM9/ARM7 core, 2D/3D GPU, direct boot, DSV/SAV)        |  |
|  +--------------------------------------------------------------------+  |
+--------------------------------------------------------------------------+
```

---

## 3. Layer Separation & Responsibilities

### 3.1 Presentation Layer (Flutter / Dart)
- **Design Philosophy**: Deep dark aesthetic (`#0A0E17`, `#121826`), cyan/amber Pokémon-inspired accenting, responsive tablet & phone geometry.
- **Home & Dashboard**: Instant visibility into the 4 instances, last played timestamp, play duration, save health.
- **Game Library**: Local ROM browser with header parsing, SHA-256 fingerprinting, search, tags, and slot assignment.
- **Gameplay Interface**: 
  - Dynamic aspect-ratio viewports (GBA: 3:2 single screen; NDS: stacked 4:3 dual screens or side-by-side).
  - High-precision touch overlay with tactile haptic feedback.
  - Floating gesture-triggered game toolbar (State Save/Load, Fast-Forward 1x-8x, Screenshot, Cheats, Exit).
- **Settings & Audio/Video Controls**: Audio latency buffer config, scaling modes (Integer, Aspect, Stretch), screen filters.

### 3.2 Domain & Service Layer
- **`InstanceManager`**: Controls instance slot states (Uninitialized, Configured, Active, Paused, Error). Ensures only one instance can be emulated at any time.
- **`SaveManagerService`**: Manages battery save transfers, validation, DSV<->SAV conversion, and atomic file replacements.
- **`BackupService`**: Automates rolling backups (default: last 5 saves per instance) before any import or write operation, computing SHA-256 hashes to guarantee data integrity.
- **`RomImportService`**: Interfaces with Android Storage Access Framework (SAF) to copy user-selected ROMs into isolated application storage without requiring dangerous broad file permissions.

### 3.3 Data Layer
- **SQLite Database (`sqflite`)**:
  - `games`: Catalogs imported ROMs, platform types, file paths, header metadata, hashes.
  - `instances`: Tracks slots 1 through 4, assigned game ID, custom control profiles, playtime, last played date.
  - `save_backups`: Logs all rolling backups, file sizes, creation timestamps, and trigger types (Manual, Pre-Import, Autosave).
  - `save_states`: Catalogs emulator-core specific state snapshots per slot.
  - `cheats`: Stores Action Replay, GameShark, and CodeBreaker cheat codes keyed by game hash.
- **Isolated File System**:
  - Every instance has its own strictly sandboxed subfolder. No instance path overlaps with another.

### 3.4 Emulator Abstraction Layer (`EmulatorAdapter`)
Defines a uniform interface for all emulated platforms:
```dart
abstract class EmulatorAdapter {
  Future<void> initializeCore();
  Future<void> loadRom(String romPath);
  Future<void> start();
  Future<void> pause();
  Future<void> resume();
  Future<void> stop();
  Future<void> reset();
  Future<bool> saveBattery(String destinationPath);
  Future<bool> loadBattery(String sourcePath);
  Future<bool> saveState(String stateFilePath);
  Future<bool> loadState(String stateFilePath);
  void setInputKeys(int keyMask);
  void sendTouch(int x, int y, bool isDown);
  void setFastForward(double multiplier);
  Future<void> release();
}
```

---

## 4. Multi-Instance Isolation Architecture

The core requirement of Oarfish is absolute save independence across 4 slots:

```
AppPrivateDir/
  ├── instances/
  │   ├── slot_1/
  │   │   ├── battery/
  │   │   │   └── current.sav
  │   │   ├── states/
  │   │   │   ├── slot_0.state
  │   │   │   └── quick.state
  │   │   ├── backups/
  │   │   │   ├── backup_20261123_220000.sav
  │   │   │   └── backup_20261123_223000.sav
  │   │   └── config.json
  │   ├── slot_2/
  │   ├── slot_3/
  │   └── slot_4/
  └── library/
      └── roms/
          ├── 1a2b3c4d_fire_red.gba
          └── 5e6f7a8b_heart_gold.nds
```

### Isolation Invariants:
1. **Single Emulation Thread**: Only one emulator core is executing at any time. When switching from Slot 1 to Slot 2, Slot 1's memory and battery save are atomically flushed to `slot_1/battery/current.sav`, the core is terminated, and Slot 2's core is initialized.
2. **Dedicated Path Binding**: The native core is passed absolute paths confined strictly to the active slot's directory.
3. **Atomic Writes**: Saves are written to `.tmp` files first, fsynced, and renamed over the active save file.

---

## 5. Security & Legal Compliance
- **Zero Bundled Assets**: Zero ROMs, zero BIOS/firmware files, and zero copyrighted game graphics are distributed with the application.
- **Scoped Storage & SAF**: Uses Android Storage Access Framework (`ACTION_OPEN_DOCUMENT`). No broad storage (`MANAGE_EXTERNAL_STORAGE`) permissions required.
- **Air-Gapped Operation**: Completely offline. No telemetry, analytics, cloud syncing, or network endpoints.
