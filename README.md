# Oarfish

An offline Game Boy Advance and Nintendo DS emulator and game launcher for Android.

**Platform:** Android · **Repository:** https://github.com/Krish-A-G/Oarfish

---

## Features

- **GBA & Nintendo DS Support:** Play `.gba` and `.nds` ROM files directly on Android.
- **Folder-Based Game Library:** Pick a ROM folder (with optional subfolder scanning) and refresh anytime to detect newly added games and save files without copying ROMs.
- **Offline Library & Artwork Cache:** Displays game titles, game codes, file sizes, and playtime alongside embedded Nintendo DS banner icons and generated offline cartridge cards.
- **Dynamic Save Instances:** Start with one save instance per game and create additional independent save instances as needed, stored alongside your ROM files.
- **Save Import & Export:** Import `.sav` or `.dsv` battery saves (with pre-overwrite backups) and export saves to any folder using Android's system file picker.
- **Save States:** Capture and restore up to 5 snapshot slots per game from the in-game menu (press and hold the bottom-right menu button for 1 second); snapshot compatibility depends on the underlying emulation engine.
- **On-Screen & External Controller Input:** Switch globally or per game between **Classic** (D-pad with continuous glide + face/shoulder buttons), **Dual Joystick**, and **POV Joystick + Buttons**, plus basic USB/Bluetooth gamepad buttons (`A`, `B`, `X`, `Y`, `L`, `R`, `Start`, `Select`) and D-pad/hat input (analog thumbsticks, analog triggers, and custom remapping are not supported).
- **In-Game Control Layout Editing:** Reposition and resize on-screen controls during gameplay with separate portrait and landscape layouts saved per game (in Game Settings, direct control editing is shown for Nintendo DS; both GBA and DS allow layout editing from the in-game Controls menu).
- **Portrait & Landscape Display:** Supports automatic or locked screen orientation, scaling options (`Fit Aspect`, `1x Integer`, `Stretch`), Nintendo DS screen layouts (`Vertical`, `Side-by-Side`, `Top Screen`, `Touchscreen`), and direct DS touchscreen input.
- **Audio, Brightness & Speed Controls:** Global and per-game audio volume and mute controls, gameplay brightness slider, haptic feedback toggle, and target speed multipliers (`1.0x`–`8.0x`, hardware-dependent; new game launches start at `1.0x` by default).
- **Optional Nintendo DS System Files:** Boots ROMs directly by default, with optional import of user-supplied `bios7.bin`, `bios9.bin`, and `firmware.bin` files in Settings (GBA BIOS import is not included).
- **Offline Operation:** Works offline with no accounts, analytics, or internet permission required.

---

## Supported Devices & Compatibility

| Requirement | Details |
| :--- | :--- |
| **Minimum Android Version** | Android 7.0 Nougat (API level 24) |
| **Compile / Target SDK** | Android API level 36 |
| **Supported CPU Architectures (ABIs)** | `arm64-v8a` (64-bit ARM devices), `x86_64` (64-bit Android emulators) |
| **Storage & Permissions** | Uses Android's built-in folder and file pickers (Storage Access Framework); no internet or broad legacy storage permission required |
| **Display & Orientation** | Supports portrait and landscape orientations with safe-area handling |
| **Tested Device Status** | APK installation and cold launch were checked on `CPH2723` (Android 16, `arm64-v8a`); live end-to-end ROM gameplay testing and `x86_64` verification are unverified on the current build |

### Compatibility Notes

- **Android Only:** Oarfish is built exclusively for Android and does not support iOS or desktop platforms.
- **64-bit Only:** 32-bit Android architectures (`armeabi-v7a` and `x86`) are not supported.
- **No Content Included:** Oarfish does not include any game ROMs or copyrighted system files. Users must supply their own legally obtained `.gba` and `.nds` files.

---

## Installation on Android

1. Open the official GitHub Releases page:  
   https://github.com/Krish-A-G/Oarfish/releases/latest
2. Download the latest Android `.apk` release asset (for example, `app-release.apk`). Do **not** download `Source code` `.zip` or `.tar.gz` archives.
3. Open the downloaded `.apk` file on your Android device.
4. Allow installation from that source if Android requests permission (Android warns when installing APK files from outside the Google Play Store).
5. Complete installation and open **Oarfish**.
6. Tap **Select Folder** when prompted and grant access to the folder containing your ROMs.

---

## Build from Source on PC (Windows)

### Prerequisites

Install the following tools on Windows before building:

- **Flutter SDK** (Dart SDK included; built and tested with Flutter `3.44.6` / Dart `^3.12.2`)
- **Android SDK**, **Platform Tools**, and **Build Tools** (API level 36)
- **Android NDK** (`28.2.13676358`) and **CMake** (`3.22.1`) via Android Studio SDK Manager
- **Java Development Kit (JDK)** 17 or newer
- **Git**

### Build Steps

Run the following commands in PowerShell:

```powershell
git clone https://github.com/Krish-A-G/Oarfish.git
cd Oarfish

flutter doctor
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

After a successful build, the APK is generated at:

```text
build/app/outputs/flutter-apk/app-release.apk
```

### Troubleshooting

- Run `flutter doctor -v` if the Android build fails, and confirm that Android SDK licenses are accepted (`flutter doctor --android-licenses`), JDK 17+ is active, and Android NDK `28.2.13676358` + CMake `3.22.1` are installed.

---

## Licensing & Third-Party Notices

- **Project License:** This repository currently has **no explicit project `LICENSE` file** covering the Oarfish application code.
- **Third-Party Notices & Unresolved Obligations:** See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for verified Dart/Flutter package licenses, prebuilt native binary provenance notes (`UNVERIFIED`), and open-source redistribution obligations that must be resolved before binary distribution.
