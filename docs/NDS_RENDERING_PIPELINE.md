# Oarfish: Nintendo DS Real-Time Rendering Pipeline

This document details the engineering architecture, rendering pipeline, frame delivery sequence, thread isolation model, and touch input coordinate mapping implemented for Nintendo DS (melonDS) and Game Boy Advance (mGBA) emulation in Oarfish.

---

## 1. Architectural Overview & Rendering Strategy Evaluation

To achieve smooth 60 FPS Nintendo DS gameplay on Android without stuttering or blocking the Flutter UI thread, three rendering mechanisms were evaluated:

| Criterion | Direct Pixel Buffers over MethodChannel | Custom OpenGL/Vulkan Texture | Flutter TextureRegistry + Android SurfaceTexture |
| :--- | :--- | :--- | :--- |
| **Data Copying** | High (JNI ByteArray copy + Flutter decode) | Zero-copy GPU texture | Near zero-copy (DMA / GraphicBuffer via `ANativeWindow`) |
| **FPS Achievable** | ~20 - 30 FPS (bottlenecked by Dart GC & IPC) | 60 FPS | **Rock-solid 60 FPS** |
| **Flutter UI Integration** | High (Canvas CustomPainter) | Moderate (Texture ID widget) | **Seamless (`Texture(textureId: id)`)** |
| **Dual Viewport Flexibility** | Complex (Manual pixel splitting in Dart) | High (Separate EGL targets) | **Native Dual Viewport (Top + Bottom Surfaces)** |
| **Crash & Freeze Risk** | High (OOM from millions of ByteArray allocations) | Moderate (EGL context lifecycle) | **Extremely Low (Managed by Android Choreographer)** |

### Selected Architecture: Flutter `TextureRegistry` + Android `SurfaceTexture` + `ANativeWindow`

Oarfish uses Flutter's native `TextureRegistry.SurfaceTextureEntry` coupled with the Android NDK `ANativeWindow` API.

1. **Flutter Engine Texture Registry**: When a game boots, Flutter requests two `SurfaceTextureEntry` instances from the Android `FlutterEngine.textureRegistry`:
   - `topTextureId`: Attached to a 256x192 `SurfaceTexture` for the upper LCD display.
   - `bottomTextureId`: Attached to a 256x192 `SurfaceTexture` for the lower touchscreen display.
2. **Native Window Attachment**: The JNI layer retrieves the underlying `ANativeWindow` pointers using `ANativeWindow_fromSurface(env, surface)`.
3. **Background Emulation Thread**: `retro_run()` executes entirely on a dedicated C++ thread (`std::thread emulationLoop`), ensuring zero frame drops and preventing Android Choreographer / Flutter rasterizer stalls.

---

## 2. Dual-Screen Layout & Buffer Partitioning

The Nintendo DS natively generates two independent 256x192 displays at 59.8261 Hz. Upstream melonDS outputs these frames in a contiguous vertical stack of **256x384 pixels** (lines 0..191 for the top screen, lines 192..383 for the bottom screen).

```
+------------------------------------+
|  Top Screen (Video Display)        |  Lines 0 .. 191
|  Dimensions: 256 x 192             |  Offset: 0 bytes
+------------------------------------+
|  Bottom Screen (Touchscreen)       |  Lines 192 .. 383
|  Dimensions: 256 x 192             |  Offset: 192 * 256 * 4 bytes
+------------------------------------+
```

### Frame Split and Native Window Blit Implementation

During each frame callback (`cb_video_refresh`), pixels are unpacked to RGBA8888. The background thread's `presentFrameToWindows()` then locks and blits to each respective `ANativeWindow`:

```cpp
// Top Screen: lines 0..191
if (sWindowTop != nullptr && sCurrentWidth == 256 && sCurrentHeight == 384) {
    ANativeWindow_Buffer bufferTop;
    if (ANativeWindow_lock(sWindowTop, &bufferTop, nullptr) == 0) {
        uint8_t* dst = (uint8_t*)bufferTop.bits;
        const uint8_t* src = sRgbaBuffer.data();
        for (int y = 0; y < 192; ++y) {
            memcpy(dst + y * bufferTop.stride * 4, src + y * 256 * 4, 256 * 4);
        }
        ANativeWindow_unlockAndPost(sWindowTop);
    }
}

// Bottom Screen: lines 192..383
if (sWindowBottom != nullptr && sCurrentWidth == 256 && sCurrentHeight == 384) {
    ANativeWindow_Buffer bufferBottom;
    if (ANativeWindow_lock(sWindowBottom, &bufferBottom, nullptr) == 0) {
        uint8_t* dst = (uint8_t*)bufferBottom.bits;
        const uint8_t* src = sRgbaBuffer.data() + (192 * 256 * 4); // Offset to bottom screen
        for (int y = 0; y < 192; ++y) {
            memcpy(dst + y * bufferBottom.stride * 4, src + y * 256 * 4, 256 * 4);
        }
        ANativeWindow_unlockAndPost(sWindowBottom);
    }
}
```

By respecting `buffer.stride * 4`, hardware memory alignment requirements on all Android GPUs (Adreno, Mali, PowerVR) are safely honored.

---

## 3. Pixel Format Conversion Matrix

melonDS and mGBA negotiate their output pixel format via `RETRO_ENVIRONMENT_SET_PIXEL_FORMAT`. Oarfish supports all three standard Libretro color formats:

| Format Constant | Bit Depth | Conversion to RGBA8888 Formula |
| :--- | :--- | :--- |
| `RETRO_PIXEL_FORMAT_RGB565` | 16-bit | `R = ((px>>11)&0x1F)*255/31; G = ((px>>5)&0x3F)*255/63; B = (px&0x1F)*255/31` |
| `RETRO_PIXEL_FORMAT_XRGB8888` | 32-bit | `R = (px>>16)&0xFF; G = (px>>8)&0xFF; B = px&0xFF; A = 0xFF` |
| `RETRO_PIXEL_FORMAT_0RGB1555` | 16-bit | `R = ((px>>10)&0x1F)*255/31; G = ((px>>5)&0x1F)*255/31; B = (px&0x1F)*255/31` |

---

## 4. Threading Model and Frame Pacing

To ensure battery efficiency, low latency, and zero audio buffer under-runs:

1. **Independent Emulation Loop**: Emulation executes in `sEmuThread` with precision pacing via `std::this_thread::sleep_until`:
   ```cpp
   static void emulationLoop() {
       while (sEmulationRunning.load()) {
           auto frameStart = std::chrono::steady_clock::now();
           if (!sEmulationPaused.load()) {
               std::lock_guard<std::mutex> lock(sCoreMutex);
               if (sCoreRun) {
                   sCoreRun();
                   presentFrameToWindows();
               }
           }
           double speed = sFastForward.load();
           auto frameDuration = std::chrono::microseconds((int)(16666.0 / speed));
           std::this_thread::sleep_until(frameStart + frameDuration);
       }
   }
   ```
2. **Fast-Forward Dynamics**: Adjusting the `sFastForward` multiplier (1.0x, 2.0x, 4.0x, 8.0x) scales the frame delay proportionally without re-initializing the core.
3. **Graceful Pausing & Lifecycle**: When the user backgrounds the app (`didChangeAppLifecycleState`), `sEmulationPaused` is set to `true` and the battery save RAM is flushed immediately.

---

## 5. Touch Screen Coordinate Transformation

The Nintendo DS touchscreen digitizer accepts coordinates scaled to `0 .. 255` for X and `0 .. 191` for Y. In the Libretro standard pointer device (`RETRO_DEVICE_POINTER`), coordinates are signed 16-bit integers spanning `-0x7FFF .. 0x7FFF`.

```
Flutter Touch Event (dx, dy within Bottom Screen Widget)
      │
      ▼  [Scale by Widget Width & Height]
Integer Pixel Coordinates (0..255, 0..191)
      │
      ▼  [MethodChannel: setTouch(x, y, isTouching)]
C++ Atomic Storage (sTouchX, sTouchY, sTouchDown)
      │
      ▼  [cb_input_state Callback]
Libretro Scaled Range (-32767 .. +32767)
      │
      ▼
melonDS ARM7 SPI Touchscreen Controller
```

### Mathematical Mapping Formula

```cpp
if (device == RETRO_DEVICE_POINTER) {
    if (id == RETRO_DEVICE_ID_POINTER_PRESSED) {
        return sTouchDown.load() ? 1 : 0;
    }
    if (id == RETRO_DEVICE_ID_POINTER_X) {
        int tx = sTouchX.load(); // 0..255
        return (int16_t)((tx / 255.0f * 65534.0f) - 32767.0f);
    }
    if (id == RETRO_DEVICE_ID_POINTER_Y) {
        int ty = sTouchY.load(); // 0..191
        return (int16_t)((ty / 191.0f * 65534.0f) - 32767.0f);
    }
}
```

This ensures 1:1 pixel accuracy when tapping Pokédex entries, navigating battle menus, or interacting with Pokémon in the touchscreen interface.

---

## 6. Fallback Pipeline for Unit Testing

In unit test or headless CI environments where Android `Surface` is unavailable:
- `OarfishCoreAdapter` detects that `topTextureId == null`.
- Frame generation switches to `runFrame()` or synthetic buffer dispatch.
- Headless widget tests pass reliably without requiring an OpenGL ES context or physical GPU hardware.
