package com.example.pokemon

import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.Surface
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.example.pokevault/emulator"
    private var methodChannel: MethodChannel? = null
    private var gamepadKeyMask = 0

    private var topTextureEntry: TextureRegistry.SurfaceTextureEntry? = null
    private var bottomTextureEntry: TextureRegistry.SurfaceTextureEntry? = null
    private var topSurface: Surface? = null
    private var bottomSurface: Surface? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "initCore" -> {
                        val platform = call.argument<Int>("platform") ?: 0
                        val biosDir = call.argument<String>("biosDir") ?: (applicationContext.filesDir.absolutePath + "/bios")
                        val directBoot = call.argument<Boolean>("directBoot") ?: true
                        val nativeLibDir = applicationContext.applicationInfo.nativeLibraryDir
                        val success = EmulatorBridge.nativeInit(platform, nativeLibDir, biosDir, directBoot)
                        result.success(success)
                    }
                    "loadRom" -> {
                        val romPath = call.argument<String>("romPath") ?: ""
                        val savPath = call.argument<String>("savPath") ?: ""
                        val success = EmulatorBridge.nativeLoadRom(romPath, savPath)
                        result.success(success)
                    }
                    "createSurfaces" -> {
                        val platform = call.argument<Int>("platform") ?: 0
                        releaseSurfacesInternal()

                        val renderer = flutterEngine.renderer
                        val resultMap = mutableMapOf<String, Long>()

                        if (platform == 0) {
                            // GBA single viewport: 240x160
                            val entry = renderer.createSurfaceTexture()
                            entry.surfaceTexture().setDefaultBufferSize(240, 160)
                            val surface = Surface(entry.surfaceTexture())
                            topTextureEntry = entry
                            topSurface = surface
                            EmulatorBridge.nativeSetSurface(0, surface, 240, 160)
                            resultMap["topTextureId"] = entry.id()
                        } else {
                            // NDS dual viewports: Top (256x192) and Bottom (256x192)
                            val topEntry = renderer.createSurfaceTexture()
                            topEntry.surfaceTexture().setDefaultBufferSize(256, 192)
                            val topSurf = Surface(topEntry.surfaceTexture())
                            topTextureEntry = topEntry
                            topSurface = topSurf
                            EmulatorBridge.nativeSetSurface(0, topSurf, 256, 192)
                            resultMap["topTextureId"] = topEntry.id()

                            val bottomEntry = renderer.createSurfaceTexture()
                            bottomEntry.surfaceTexture().setDefaultBufferSize(256, 192)
                            val bottomSurf = Surface(bottomEntry.surfaceTexture())
                            bottomTextureEntry = bottomEntry
                            bottomSurface = bottomSurf
                            EmulatorBridge.nativeSetSurface(1, bottomSurf, 256, 192)
                            resultMap["bottomTextureId"] = bottomEntry.id()
                        }
                        result.success(resultMap)
                    }
                    "releaseSurfaces" -> {
                        releaseSurfacesInternal()
                        result.success(null)
                    }
                    "startEmulation" -> {
                        val success = EmulatorBridge.nativeStartEmulation()
                        result.success(success)
                    }
                    "pauseEmulation" -> {
                        EmulatorBridge.nativePauseEmulation()
                        result.success(null)
                    }
                    "resumeEmulation" -> {
                        EmulatorBridge.nativeResumeEmulation()
                        result.success(null)
                    }
                    "stopEmulation" -> {
                        EmulatorBridge.nativeStopEmulation()
                        result.success(null)
                    }
                    "setMute" -> {
                        val isMuted = call.argument<Boolean>("isMuted") ?: false
                        EmulatorBridge.nativeSetMute(isMuted)
                        result.success(null)
                    }
                    "setVolume" -> {
                        val volume = call.argument<Double>("volume") ?: 1.0
                        EmulatorBridge.nativeSetVolume(volume)
                        result.success(null)
                    }
                    "saveState" -> {
                        val statePath = call.argument<String>("statePath") ?: ""
                        val success = EmulatorBridge.nativeSaveState(statePath)
                        result.success(success)
                    }
                    "loadState" -> {
                        val statePath = call.argument<String>("statePath") ?: ""
                        val success = EmulatorBridge.nativeLoadState(statePath)
                        result.success(success)
                    }
                    "runFrame" -> {
                        val frame = EmulatorBridge.nativeRunFrame()
                        val width = EmulatorBridge.nativeGetFrameWidth()
                        val height = EmulatorBridge.nativeGetFrameHeight()
                        if (frame != null) {
                            result.success(mapOf("pixels" to frame, "width" to width, "height" to height))
                        } else {
                            result.success(null)
                        }
                    }
                    "setKeys" -> {
                        val keymask = call.argument<Int>("keymask") ?: 0
                        EmulatorBridge.nativeSetKeys(keymask or gamepadKeyMask)
                        result.success(null)
                    }
                    "setTouch" -> {
                        val x = call.argument<Int>("x") ?: 0
                        val y = call.argument<Int>("y") ?: 0
                        val isTouching = call.argument<Boolean>("isTouching") ?: false
                        EmulatorBridge.nativeSetTouch(x, y, isTouching)
                        result.success(null)
                    }
                    "setFastForward" -> {
                        val multiplier = call.argument<Double>("multiplier") ?: 1.0
                        EmulatorBridge.nativeSetFastForward(multiplier)
                        result.success(null)
                    }
                    "saveBattery" -> {
                        val savPath = call.argument<String>("savPath") ?: ""
                        val success = EmulatorBridge.nativeSaveBattery(savPath)
                        result.success(success)
                    }
                    "loadBattery" -> {
                        val savPath = call.argument<String>("savPath") ?: ""
                        val success = EmulatorBridge.nativeLoadBattery(savPath)
                        result.success(success)
                    }
                    "deinit" -> {
                        releaseSurfacesInternal()
                        EmulatorBridge.nativeDeinit()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun releaseSurfacesInternal() {
        EmulatorBridge.nativeSetSurface(0, null, 0, 0)
        EmulatorBridge.nativeSetSurface(1, null, 0, 0)

        topSurface?.release()
        topSurface = null
        topTextureEntry?.release()
        topTextureEntry = null

        bottomSurface?.release()
        bottomSurface = null
        bottomTextureEntry?.release()
        bottomTextureEntry = null
    }

    override fun onDestroy() {
        releaseSurfacesInternal()
        EmulatorBridge.nativeDeinit()
        super.onDestroy()
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val isGamepad = (event.source and InputDevice.SOURCE_GAMEPAD == InputDevice.SOURCE_GAMEPAD) ||
                        (event.source and InputDevice.SOURCE_JOYSTICK == InputDevice.SOURCE_JOYSTICK)

        if (isGamepad) {
            val bit = mapKeyCodeToBit(event.keyCode)
            if (bit != 0) {
                if (event.action == KeyEvent.ACTION_DOWN) {
                    gamepadKeyMask = gamepadKeyMask or bit
                } else if (event.action == KeyEvent.ACTION_UP) {
                    gamepadKeyMask = gamepadKeyMask and bit.inv()
                }
                EmulatorBridge.nativeSetKeys(gamepadKeyMask)
                methodChannel?.invokeMethod("onGamepadKey", mapOf("keymask" to gamepadKeyMask))
                return true
            }
        }
        return super.dispatchKeyEvent(event)
    }

    override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean {
        if (event.source and InputDevice.SOURCE_JOYSTICK == InputDevice.SOURCE_JOYSTICK &&
            event.action == MotionEvent.ACTION_MOVE) {
            val hatX = event.getAxisValue(MotionEvent.AXIS_HAT_X)
            val hatY = event.getAxisValue(MotionEvent.AXIS_HAT_Y)

            val leftBit = 1 shl 5
            val rightBit = 1 shl 4
            val upBit = 1 shl 6
            val downBit = 1 shl 7

            if (hatX < -0.5f) {
                gamepadKeyMask = (gamepadKeyMask or leftBit) and rightBit.inv()
            } else if (hatX > 0.5f) {
                gamepadKeyMask = (gamepadKeyMask or rightBit) and leftBit.inv()
            } else {
                gamepadKeyMask = gamepadKeyMask and leftBit.inv() and rightBit.inv()
            }

            if (hatY < -0.5f) {
                gamepadKeyMask = (gamepadKeyMask or upBit) and downBit.inv()
            } else if (hatY > 0.5f) {
                gamepadKeyMask = (gamepadKeyMask or downBit) and upBit.inv()
            } else {
                gamepadKeyMask = gamepadKeyMask and upBit.inv() and downBit.inv()
            }

            EmulatorBridge.nativeSetKeys(gamepadKeyMask)
            return true
        }
        return super.dispatchGenericMotionEvent(event)
    }

    private fun mapKeyCodeToBit(keyCode: Int): Int {
        return when (keyCode) {
            KeyEvent.KEYCODE_BUTTON_A -> 1 shl 0      // A
            KeyEvent.KEYCODE_BUTTON_B -> 1 shl 1      // B
            KeyEvent.KEYCODE_BUTTON_SELECT -> 1 shl 2 // Select
            KeyEvent.KEYCODE_BUTTON_START -> 1 shl 3  // Start
            KeyEvent.KEYCODE_DPAD_RIGHT -> 1 shl 4    // Right
            KeyEvent.KEYCODE_DPAD_LEFT -> 1 shl 5     // Left
            KeyEvent.KEYCODE_DPAD_UP -> 1 shl 6       // Up
            KeyEvent.KEYCODE_DPAD_DOWN -> 1 shl 7     // Down
            KeyEvent.KEYCODE_BUTTON_R1 -> 1 shl 8     // R
            KeyEvent.KEYCODE_BUTTON_L1 -> 1 shl 9     // L
            KeyEvent.KEYCODE_BUTTON_X -> 1 shl 10     // X (NDS)
            KeyEvent.KEYCODE_BUTTON_Y -> 1 shl 11     // Y (NDS)
            else -> 0
        }
    }
}
