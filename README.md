# Oarfish

<p align="center">
  <img src="assets/images/oarfish_logo.png" alt="Oarfish Logo" width="160" height="160" />
</p>

<p align="center">
  <strong>A minimal, offline dual-core GBA and Nintendo DS emulator and game launcher for Android.</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Platform-Android-green.svg" alt="Platform" />
  <img src="https://img.shields.io/badge/Flutter-3.x-blue.svg" alt="Flutter" />
  <img src="https://img.shields.io/badge/Dart-3.x-0175C2.svg" alt="Dart" />
  <img src="https://img.shields.io/badge/License-GPLv3%20%2F%20MPL%202.0-orange.svg" alt="License" />
</p>

---

## Overview

**Oarfish** is an offline, multi-instance Game Boy Advance (GBA) and Nintendo DS (NDS) emulation launcher engineered for Android. Built with Flutter and native Android C++ NDK integration, Oarfish delivers 60 FPS emulation, zero-latency touchscreen stylus reproduction, four isolated save slots per game, and battery save import/export via the Android Storage Access Framework.

---

## Features

- **Genuine Dual-Core Emulation**: Powered by genuine compiled **mGBA** (GBA) and **melonDS** (Nintendo DS) cores via direct Libretro C/C++ native interfaces.
- **Hardware-Accelerated Dual-Screen Rendering**: Zero-copy frame delivery using Android `ANativeWindow`, `SurfaceTexture`, and Flutter's `TextureRegistry` for 60 FPS display without blocking the Dart UI thread.
- **Accurate DS Touchscreen Stylus**: Pointer-to-digitizer coordinate mapping that translates screen touches directly to melonDS bottom-screen input.
- **Four Isolated Save Slots**: Every title features 4 independent battery-save slots with automatic atomic flushes and rolling backup snapshots.
- **Save File Import & Export**: Import existing `.sav` / `.dsv` battery saves or export them to any device storage directory via Android Storage Access Framework (SAF).
- **In-Game Live Control Customization**: Direct manipulation of on-screen D-Pad and action buttons (drag to reposition, pinch/slider to resize) with instant persistence.
- **Continuous-Glide Virtual D-Pad**: Smooth directional sweeps supporting fluid 8-way directional navigation.
- **Emulation Speed & Audio Controls**: Toggle between 1.0x (normal) and up to 4.0x fast-forward speed with real-time audio muting.
- **100% Offline & Private**: Zero analytics, telemetry, or network calls.

---

## Supported Platforms & Cores

| System | Native Core | Engine Version / Origin | License | Target Framerate | Native Resolution |
| :--- | :--- | :--- | :--- | :---: | :---: |
| **Game Boy Advance** | **mGBA** (`libmgba`) | mGBA upstream Libretro core | MPL 2.0 | 60.0 fps | 240 × 160 (3:2) |
| **Nintendo DS** | **melonDS** (`libmelonds`) | melonDS 0.9.5 Libretro core | GPLv3 | 59.82 fps | 256 × 384 (Dual stacked) |

**Supported Architectures**: `arm64-v8a` (primary), `x86_64` (emulator testing).

---

## Technical Architecture

```
+--------------------------------------------------------------------------+
|                             Oarfish Flutter UI                          |
|   Library • Game Details • Slot Manager • Virtual Controls • Settings     |
+------------------------------------+-------------------------------------+
                                     | MethodChannel / EventChannel
                                     v
+--------------------------------------------------------------------------+
|                       Android Platform Layer (Kotlin)                    |
|   MainActivity • SurfaceTexture Provider • SAF Storage Access Manager   |
+------------------------------------+-------------------------------------+
                                     | JNI (Java Native Interface)
                                     v
+--------------------------------------------------------------------------+
|                     Native C++ Bridge (pokevault_native)                 |
|   ANativeWindow Rendering • Libretro Core Host • Touch Digitizer Mapper   |
+------------------------------------+-------------------------------------+
                  |                                    |
                  v                                    v
       +----------------------+             +----------------------+
       |   mGBA Core (C11)    |             |  melonDS Core (C++17)|
       |   GBA Emulation      |             |  NDS Dual-Screen     |
       +----------------------+             +----------------------+
```

Comprehensive architecture and protocol specifications are available in the [`docs/`](docs/) directory:
- [System Architecture Specification](docs/ARCHITECTURE.md)
- [Emulator Core Integration](docs/EMULATOR_INTEGRATION.md)
- [melonDS Integration & Upstream Analysis](docs/MELONDS_INTEGRATION.md)
- [Nintendo DS Real-Time Rendering Pipeline](docs/NDS_RENDERING_PIPELINE.md)
- [Save Formats & Data Integrity Specification](docs/SAVE_FORMATS.md)

---

## Project Structure

```
pokemon/
├── android/                   # Native Android host project
│   ├── app/
│   │   ├── src/main/cpp/      # Native C++ Libretro bridge (ANativeWindow, JNI)
│   │   ├── src/main/jniLibs/  # Compiled mGBA & melonDS shared libraries
│   │   ├── src/main/kotlin/   # Flutter Activity & Platform Channels
│   │   └── src/main/res/      # Adaptive & legacy mipmap launcher icons, splash
├── assets/images/             # Oarfish logo, marks, and brand assets
├── docs/                      # Architectural & core integration specifications
├── lib/
│   ├── core/                  # Constants, design tokens, themes, motion
│   ├── data/                  # SQLite database, models, storage manager
│   ├── features/              # Feature modules: library, emulator, settings
│   ├── services/              # Emulator bridge, audio, BIOS, save management
│   └── widgets/               # Reusable UI controls, D-pad, loading states
└── test/                      # Automated unit, widget, and regression test suites
```

---

## Prerequisites

- **Flutter SDK**: `>= 3.12.0`
- **Dart SDK**: `>= 3.0.0`
- **Android SDK**: API level 34 (Android 14)
- **Android NDK**: `25.1.8937393` or higher
- **Java Development Kit**: JDK 17
- **CMake**: `3.22.1` or higher

---

## Build Instructions

### 1. Clone the repository
```bash
git clone https://github.com/<username>/oarfish.git
cd oarfish
```

### 2. Install Flutter dependencies
```bash
flutter pub get
```

### 3. Run static analysis & tests
```bash
flutter analyze
flutter test
```

### 4. Build Release APK
```bash
flutter build apk --release
```
The compiled APK will be generated at:
```
build/app/outputs/flutter-apk/app-release.apk
```

---

## Installation

Install the release APK onto an Android device via `adb`:
```bash
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

---

## Known Limitations

- **Platform Support**: Oarfish is targeted specifically at Android due to low-level NDK `ANativeWindow` texture binding and dynamic libretro core loading requirements. iOS is not supported.
- **ROM Files**: Oarfish contains **no** game ROMs, proprietary BIOS binaries, or copyrighted materials. Users must supply their own legally obtained `.gba` or `.nds` backups.

---

## Licensing & Third-Party Notices

- **Oarfish Application Code**: Released under the [GNU General Public License v3.0 (GPLv3)](https://www.gnu.org/licenses/gpl-3.0.en.html).
- **melonDS Core**: Copyright (c) melonDS team, licensed under [GPLv3](https://github.com/melonDS-emu/melonDS/blob/master/LICENSE).
- **mGBA Core**: Copyright (c) Jeffrey Pfau, licensed under the [Mozilla Public License 2.0 (MPL 2.0)](https://github.com/mgba-emu/mgba/blob/master/LICENSE).
