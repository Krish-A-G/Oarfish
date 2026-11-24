# Oarfish — Emulator Integration Specification

## 1. Core Selection & Evaluation

Oarfish integrates two industry-standard, actively maintained emulation cores:

| Parameter | Game Boy Advance (GBA) | Nintendo DS (NDS) |
|---|---|---|
| **Core Name** | **mGBA** (`libmgba`) | **melonDS** (`libmelonDS`) |
| **Upstream Repo** | `https://github.com/mgba-emu/mgba` | `https://github.com/melonDS-emu/melonDS` |
| **License** | Mozilla Public License 2.0 (MPL 2.0) | GNU General Public License v3.0 (GPLv3) |
| **Primary Language** | C99 / C11 | C++17 |
| **ARM64 Support** | Native aarch64 JIT / ARM Interpreter | Native aarch64 JIT / ARM Interpreter |
| **Target FPS** | 60.0 fps (280896 cycles/frame) | 59.8261 fps (560190 cycles/frame) |
| **Native Resolution** | 240 x 160 pixels (3:2) | Dual 256 x 192 pixels (Top + Bottom) |
| **Audio Output** | 44,100 Hz / 48,000 Hz 16-bit Stereo | 44,100 Hz / 47,614 Hz 16-bit Stereo |
| **Direct Boot** | Supported (Custom HLE BIOS) | Supported (Direct-boot ROM without BIOS) |

---

## 2. Licensing Compliance

- **mGBA**: MPL 2.0 allows dynamic or static linking in modular architectures, provided any direct modifications to `libmgba` source files remain under MPL 2.0.
- **melonDS**: GPLv3 requires that any binary distributing melonDS source or linked binaries makes the corresponding source code available under GPLv3.
- **Oarfish Architecture**: The native integration layer (`libpokevault_native.so`) provides standard C ABI bridges (`extern "C"`), cleanly separating the Flutter frontend from the emulation cores.

---

## 3. Platform & Hardware Compatibility

### 3.1 Android NDK Configuration
- **Minimum SDK**: API 24 (Android 7.0 Nougat)
- **Target SDK**: API 34+
- **Architectures**:
  - `arm64-v8a` (Primary target, 64-bit ARM)
  - `armeabi-v7a` (32-bit legacy fallback)
  - `x86_64` (Android Emulator testing)
- **Toolchain**: Clang with C++17 (`-std=c++17`), Android NDK r26+.

---

## 4. Native Core API Bindings

### 4.1 mGBA Interface Bridge

```c
// Core lifecycle
struct mCore* mGBA_init(void);
bool mGBA_loadROM(struct mCore* core, const char* path);
void mGBA_runFrame(struct mCore* core);
void mGBA_setKeys(struct mCore* core, uint16_t keymask);
void mGBA_getVideoBuffer(struct mCore* core, uint32_t* outputBuffer);
size_t mGBA_getAudioSamples(struct mCore* core, int16_t* pcmBuffer, size_t maxSamples);

// Save management
bool mGBA_saveBattery(struct mCore* core, const char* savPath);
bool mGBA_loadBattery(struct mCore* core, const char* savPath);
bool mGBA_saveState(struct mCore* core, const char* statePath);
bool mGBA_loadState(struct mCore* core, const char* statePath);

// Teardown
void mGBA_deinit(struct mCore* core);
```

#### Keymask Bitfields (GBA):
```
Bit 0: Button A
Bit 1: Button B
Bit 2: Select
Bit 3: Start
Bit 4: Direction Right
Bit 5: Direction Left
Bit 6: Direction Up
Bit 7: Direction Down
Bit 8: Button R
Bit 9: Button L
```

### 4.2 melonDS Interface Bridge

```cpp
// Core lifecycle
bool melonDS_init();
bool melonDS_loadROM(const char* path);
void melonDS_runFrame();
void melonDS_setKeyMask(uint32_t keymask);
void melonDS_touchScreen(int x, int y, bool isTouching);
void melonDS_getVideoBuffers(uint32_t* topScreen, uint32_t* bottomScreen);
size_t melonDS_getAudioSamples(int16_t* pcmBuffer, size_t maxSamples);

// Save management
bool melonDS_saveBattery(const char* savPath);
bool melonDS_loadBattery(const char* savPath);
bool melonDS_saveState(const char* statePath);
bool melonDS_loadState(const char* statePath);

// Teardown
void melonDS_deinit();
```

#### Keymask Bitfields (NDS):
```
Bit 0: Button A
Bit 1: Button B
Bit 2: Select
Bit 3: Start
Bit 4: Right
Bit 5: Left
Bit 6: Up
Bit 7: Down
Bit 8: Button R
Bit 9: Button L
Bit 10: Button X
Bit 11: Button Y
```

#### Touch Coordinates:
- Range: `x: [0..255]`, `y: [0..191]`.
- Normalized coordinates from Flutter `(dx / widgetWidth * 256.0, dy / widgetHeight * 192.0)` are passed down directly to the native bridge.

---

## 5. Audio and Video Pipeline

### 5.1 Video Presentation
1. **Flutter Texture Entry**: On Android, a `SurfaceTexture` is registered with the Flutter engine (`FlutterJNI.registerTexture`).
2. **Native OpenGL / Blit**:
   - The native emulation loop renders each frame into a pixel buffer (RGBA8888).
   - An `ANativeWindow` backed by the `SurfaceTexture` locks the window buffer (`ANativeWindow_lock`), copies the frame with hardware blitting, and unlocks to post (`ANativeWindow_unlockAndPost`).
   - Flutter displays the frame via `Texture(textureId: id)` inside standard Flutter layout trees, allowing transparent HUD overlays and zero frame copying through Dart memory.

### 5.2 Audio Streaming
- **Android Audio Engine**: AAudio / Oboe provides ultra-low latency (<15ms) 16-bit stereo PCM audio.
- Samples generated per frame by mGBA (approx. 735 samples @ 44.1kHz) or melonDS (approx. 794 samples @ 47.6kHz) are queued into an audio ring buffer.

---

## 6. Documented Core Limitations

1. **melonDS Direct Boot**:
   - Direct boot works for >98% of standard Pokémon DS games (Diamond/Pearl/Platinum, HeartGold/SoulSilver, Black/White, Black 2/White 2).
   - For specific encrypted ROM hacks or DSi-exclusive titles, external DS BIOS (`bios7.bin`, `bios9.bin`) and firmware files can optionally be placed in the user storage, but are not bundled.
2. **Save State Portability**:
   - Save states encapsulate internal CPU/memory registers. They are **not** forward/backward compatible across major emulator core versions.
   - Users are explicitly informed that **Battery Saves (.sav/.dsv)** are universally portable, whereas Save States are internal snapshots.
3. **Multi-Instance Concurrency**:
   - Running multiple emulators concurrently on Android causes severe thermal throttling, audio buffer underruns, and battery drain.
   - Oarfish enforces single active emulation: switching instances performs an instant clean state flush and swaps cores cleanly.
