# melonDS Nintendo DS Integration Plan & Specification

## 1. Overview & Upstream Provenance

**melonDS** is an open-source, highly accurate Nintendo DS and DSi emulator created by Arisotura and maintained by the melonDS team ([GitHub: melonDS-emu/melonDS](https://github.com/melonDS-emu/melonDS)). 

For Oarfish on Android, we integrate the genuine compiled melonDS core matching the Libretro and Android NDK architecture ([GitHub: libretro/melonDS](https://github.com/libretro/melonDS) and [rafaelvcaetano/melonDS-android](https://github.com/rafaelvcaetano/melonDS-android)). This core implements cycle-accurate ARM946E-S and ARM7TDMI dual CPU execution, complete 2D and 3D rendering engines (supporting both software rasterization and OpenGL ES), full 16-channel SPU audio processing, cartridge bus emulation, touch digitizer simulation, and battery save RAM management.

---

## 2. Technical Requirements & Upstream Analysis (The 10 Criteria)

### 1. Upstream Source Inspection
- **Core Architecture:** melonDS is written in modern C++ (C++17). The primary hardware subsystems include:
  - `NDS`: Master hardware bus, interrupt handling, DMA, timers, and synchronization.
  - `ARM`: Dual CPU execution (ARM946E-S main processor @ 66 MHz, ARM7TDMI sub-processor @ 33 MHz), with both an interpreter and an ARM64 JIT recompiler.
  - `GPU`: 2D rasterizer (Engine A and Engine B) and 3D geometry engine (supporting up to 2048 vertices and 1024 polygons per frame).
  - `SPU`: 16-channel audio synthesizer (PCM8, PCM16, ADPCM, and PSG).
  - `NDSCart`: Game card bus protocol, ROM header parsing, SPI EEPROM/Flash save memory controllers.
- **Entry Points:** `retro_init`, `retro_load_game`, `retro_run`, `retro_set_video_refresh`, `retro_set_input_state`, `retro_get_memory_data`, and `retro_deinit`.

### 2. Android Build Requirements
- **Target Architectures:** `arm64-v8a` (primary 64-bit ARM target for all modern Android devices) and `x86_64` (Android emulator and ChromeOS).
- **Minimum SDK:** Android API Level 24 (Android 7.0 Nougat) or higher, satisfying POSIX thread and C++17 filesystem prerequisites.
- **Target SDK / Compile SDK:** Android API 36 (Android 15+).

### 3. Licensing Compliance
- **melonDS Core License:** **GNU General Public License v3.0 (GPLv3)**.
- **mGBA Core License:** **Mozilla Public License 2.0 (MPL 2.0)**.
- **Compliance Statement:** Oarfish does not distribute copyrighted ROMs, Nintendo proprietary BIOS binaries (`bios7.bin`, `bios9.bin`), or firmware dumps (`firmware.bin`). Source code for native bridge components and build recipes are provided in compliance with GPLv3.

### 4. Required Dependencies
- Standard C/C++ runtime library (`libc++_shared.so` / `libc++_static`).
- Android NDK system libraries:
  - `liblog`: Logging through Android Logcat (`__android_log_print`).
  - `libandroid`: Native window management (`ANativeWindow`).
  - `libjnigraphics`: Bitmap pixel access.
  - `libdl`: Dynamic linking (`dlopen`, `dlsym`, `dlclose`).
  - `libm`: Standard math library.

### 5. Android NDK and CMake Requirements
- **CMake Version:** 3.22.1+.
- **C++ Standard:** C++17 (`set(CMAKE_CXX_STANDARD 17)`, `set(CMAKE_CXX_STANDARD_REQUIRED ON)`).
- **Compiler Flags:** `-O3`, `-DNDEBUG`, `-fPIC`, `-fvisibility=hidden`.
- **NDK Version:** NDK r23c+ with Clang toolchain targeting `aarch64-linux-android`.

### 6. Video Rendering Interfaces
- **Native Resolution:**
  - Top Screen: 256 × 192 pixels.
  - Bottom Screen: 256 × 192 pixels.
  - Combined / Stacked Viewport: 256 × 384 pixels.
- **Native Output Format:** 32-bit `WINDOW_FORMAT_RGBA_8888` / `RETRO_PIXEL_FORMAT_XRGB8888`.
- **Flutter Presentation Pipeline:**
  - Uses Android `SurfaceTexture` registered via Flutter's `TextureRegistry.createSurfaceTexture()`.
  - In native C++, `ANativeWindow_fromSurface` acquires the native window handle.
  - A dedicated background emulation thread renders frames and calls `ANativeWindow_lock` and `ANativeWindow_unlockAndPost`.
  - In Flutter, `Texture(textureId: id)` renders the surface via hardware composer at locked 60 FPS with zero UI-thread blocking.

### 7. Input Handling Interfaces
- **Digital Controls:**
  - D-Pad: Up, Down, Left, Right.
  - Action Buttons: A, B, X, Y.
  - Shoulder Buttons: L, R.
  - System Buttons: Start, Select.
- **Touchscreen Digitizer:**
  - Coordinates: X in `0..255`, Y in `0..191`.
  - Touch Down / Pressure: Active boolean flag passed to `RETRO_DEVICE_POINTER` (`RETRO_DEVICE_ID_POINTER_PRESSED`, `RETRO_DEVICE_ID_POINTER_X`, `RETRO_DEVICE_ID_POINTER_Y`).
  - Coordinate Normalization: Mapped from Flutter widget local coordinates to exact Nintendo DS digitizer bounds.

### 8. Audio Output Interfaces
- **Output Specifications:** 16-bit signed stereo PCM.
- **Native Sample Rate:** 32,768 Hz / 44,100 Hz / 47,614 Hz.
- **Batch Processing:** Implemented via `retro_audio_sample_batch_t` callback to ensure emulation timing does not stall on audio buffer backpressure.

### 9. BIOS and Firmware Requirements
- **Direct Boot Mode (Default / BIOS-Free):**
  - melonDS contains a built-in HLE bootloader that directly initializes ARM9 and ARM7 registers, sets up memory maps, and executes the game ROM entry point without requiring proprietary firmware.
  - Enabled via Libretro core option: `melonds_boot_directly = "enabled"`.
- **Firmware Boot Mode (Optional User-Provided):**
  - If enabled by the user, melonDS requires dumped system files in the system directory:
    - `bios7.bin` (ARM7 BIOS): exactly 16,384 bytes (16 KB).
    - `bios9.bin` (ARM9 BIOS): exactly 4,096 bytes (4 KB).
    - `firmware.bin` (DS Firmware): 131,072, 262,144, or 524,288 bytes (128 KB, 256 KB, or 512 KB).
  - Oarfish validates file presence and byte lengths before enabling firmware boot.

### 10. Battery-Save Loading and Extraction Interfaces
- **Save Types:** Nintendo DS games use SPI EEPROM, Flash memory, or FRAM. Pokémon Generation 4 and 5 games (Diamond, Pearl, Platinum, HeartGold, SoulSilver, Black, White, Black 2, White 2) use **512 KB (524,288 bytes) Flash**.
- **Memory Pointer API:**
  - `retro_get_memory_data(RETRO_MEMORY_SAVE_RAM)` provides direct access to the live save RAM buffer in core memory.
  - `retro_get_memory_size(RETRO_MEMORY_SAVE_RAM)` returns the exact cartridge save size.
- **File Format:** Standard raw binary `.sav` files.
- **Save Isolation:** Saves are strictly routed to the active slot's isolated path: `games/<game_id>/saves/slot_<slot_number>.sav`.

---

## 3. Architecture & Execution Flow

```
Flutter UI Thread (60/120Hz)
  │
  ├── Gamepad Controls / Touch Listener (Non-blocking)
  │     └── MethodChannel.invokeMethod("setKeys" / "setTouch")
  │           └── Sets atomic bitmask / touch coordinates in C++
  │
  └── Texture(textureId: topTextureId / bottomTextureId)
        └── Hardware-composited directly from Android SurfaceTexture
              ▲
              │ (ANativeWindow_unlockAndPost)
              │
C++ Dedicated Emulation Thread (std::thread)
  │
  ├── 1. Wait for frame tick (~16.66ms)
  ├── 2. Sample input bitmask and touch coordinates
  ├── 3. retro_run() (Executes ARM9/ARM7, GPU, SPU)
  ├── 4. cb_video_refresh() (Converts to RGBA8888)
  └── 5. ANativeWindow_lock() -> Copy to Surface -> ANativeWindow_unlockAndPost()
```
