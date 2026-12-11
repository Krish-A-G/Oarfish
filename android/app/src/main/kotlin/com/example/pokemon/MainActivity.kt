package com.example.pokemon

import android.app.Activity
import android.app.GameManager
import android.app.GameState
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.Surface
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.example.pokevault/emulator"
    private val SAF_CHANNEL = "com.example.pokevault/saf"
    private val REQ_PICK_ROM_FOLDER = 9104

    private var methodChannel: MethodChannel? = null
    private var safChannel: MethodChannel? = null
    private var pendingFolderResult: MethodChannel.Result? = null
    private val ioExecutor: ExecutorService = Executors.newFixedThreadPool(2)

    private var gamepadKeyMask = 0
    private var isGameplaySessionActive = false

    private var topTextureEntry: TextureRegistry.SurfaceTextureEntry? = null
    private var bottomTextureEntry: TextureRegistry.SurfaceTextureEntry? = null
    private var topSurface: Surface? = null
    private var bottomSurface: Surface? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        EmulatorBridge.bindContext(applicationContext)

        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "initCore" -> {
                        val platform = call.argument<Int>("platform") ?: 0
                        val biosDir = call.argument<String>("biosDir") ?: (applicationContext.filesDir.absolutePath + "/bios")
                        val saveDir = call.argument<String>("saveDir") ?: (applicationContext.cacheDir.absolutePath + "/oarfish_core_work")
                        val directBoot = call.argument<Boolean>("directBoot") ?: true
                        val nativeLibDir = applicationContext.applicationInfo.nativeLibraryDir
                        syncAndroidGameMode()
                        val success = EmulatorBridge.nativeInit(platform, nativeLibDir, biosDir, saveDir, directBoot)
                        result.success(success)
                    }
                    "loadRom" -> {
                        val romPath = call.argument<String>("romPath") ?: ""
                        val savPath = call.argument<String>("savPath") ?: ""
                        val romDisplayName = call.argument<String>("romDisplayName") ?: ""
                        android.util.Log.i("OarfishLaunch", "loadRom: romDisplayName=$romDisplayName romPath=$romPath savPath=$savPath")
                        val success = if (romPath.startsWith("content://")) {
                            val fd = SafStorageHelper.openRomFd(applicationContext, romPath)
                            if (fd >= 0) {
                                val virtualName = if (romDisplayName.isNotEmpty()) romDisplayName else "game.rom"
                                EmulatorBridge.nativeLoadRomFromFd(fd, virtualName, savPath)
                            } else {
                                android.util.Log.e("OarfishLaunch", "loadRom: openRomFd failed: ${SafStorageHelper.lastError}")
                                false
                            }
                        } else {
                            EmulatorBridge.nativeLoadRom(romPath, savPath)
                        }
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
                        if (success) {
                            isGameplaySessionActive = true
                            updateAndroidGameState(isLoading = false, isPlaying = true)
                        }
                        result.success(success)
                    }
                    "pauseEmulation" -> {
                        EmulatorBridge.nativePauseEmulation()
                        updateAndroidGameState(isLoading = false, isPlaying = false)
                        result.success(null)
                    }
                    "resumeEmulation" -> {
                        syncAndroidGameMode()
                        EmulatorBridge.nativeResumeEmulation()
                        if (isGameplaySessionActive) {
                            updateAndroidGameState(isLoading = false, isPlaying = true)
                        }
                        result.success(null)
                    }
                    "stopEmulation" -> {
                        isGameplaySessionActive = false
                        EmulatorBridge.nativeFlushActiveSave()
                        EmulatorBridge.nativeStopEmulation()
                        updateAndroidGameState(isLoading = false, isPlaying = false)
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
                    "flushActiveSave" -> {
                        val success = EmulatorBridge.nativeFlushActiveSave()
                        result.success(success)
                    }
                    "getLastSaveError" -> {
                        result.success(EmulatorBridge.nativeGetLastSaveError())
                    }
                    "getGameMode" -> {
                        result.success(getCurrentAndroidGameMode())
                    }
                    "setGameState" -> {
                        val isLoading = call.argument<Boolean>("isLoading") ?: false
                        val isPlaying = call.argument<Boolean>("isPlaying") ?: false
                        updateAndroidGameState(isLoading = isLoading, isPlaying = isPlaying)
                        result.success(null)
                    }
                    "deinit" -> {
                        isGameplaySessionActive = false
                        releaseSurfacesInternal()
                        EmulatorBridge.nativeDeinit()
                        updateAndroidGameState(isLoading = false, isPlaying = false)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }

        safChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SAF_CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickRomFolder" -> {
                        if (pendingFolderResult != null) {
                            result.error("PICK_IN_PROGRESS", "Folder picker already active.", null)
                            return@setMethodCallHandler
                        }
                        pendingFolderResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                            addFlags(
                                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                                Intent.FLAG_GRANT_PREFIX_URI_PERMISSION
                            )
                        }
                        try {
                            startActivityForResult(intent, REQ_PICK_ROM_FOLDER)
                        } catch (t: Throwable) {
                            pendingFolderResult = null
                            result.error("PICK_FAILED", t.message, null)
                        }
                    }
                    "checkFolderAccess" -> {
                        val treeUri = call.argument<String>("treeUri") ?: ""
                        ioExecutor.execute {
                            val res = SafStorageHelper.checkFolderAccess(applicationContext, treeUri)
                            runOnUiThread { result.success(res) }
                        }
                    }
                    "scanFolder" -> {
                        val treeUri = call.argument<String>("treeUri") ?: ""
                        val includeSubfolders = call.argument<Boolean>("includeSubfolders") ?: true
                        ioExecutor.execute {
                            try {
                                val access = SafStorageHelper.checkFolderAccess(applicationContext, treeUri)
                                if (access["accessible"] != true) {
                                    runOnUiThread {
                                        result.error(
                                            "FOLDER_INACCESSIBLE",
                                            (access["error"] as? String) ?: "Folder permission revoked or inaccessible.",
                                            null
                                        )
                                    }
                                    return@execute
                                }
                                val entries = SafStorageHelper.scanFolder(applicationContext, treeUri, includeSubfolders)
                                runOnUiThread { result.success(entries) }
                            } catch (t: Throwable) {
                                runOnUiThread {
                                    result.error("SCAN_FAILED", t.message ?: "Failed scanning folder.", null)
                                }
                            }
                        }
                    }
                    "scanSaveFilesInParent" -> {
                        val treeUri = call.argument<String>("treeUri") ?: ""
                        val parentDocId = call.argument<String>("parentDocId") ?: ""
                        ioExecutor.execute {
                            try {
                                val entries = SafStorageHelper.scanSingleParentFolder(applicationContext, treeUri, parentDocId)
                                runOnUiThread { result.success(entries) }
                            } catch (t: Throwable) {
                                runOnUiThread {
                                    result.error("SCAN_SAVES_FAILED", t.message ?: "Failed scanning save folder.", null)
                                }
                            }
                        }
                    }
                    "readBytes" -> {
                        val docUri = call.argument<String>("docUri") ?: ""
                        val offset = (call.argument<Number>("offset")?.toLong()) ?: 0L
                        val length = (call.argument<Number>("length")?.toInt()) ?: -1
                        ioExecutor.execute {
                            val bytes = SafStorageHelper.readBytes(applicationContext, docUri, offset, length)
                            runOnUiThread { result.success(bytes) }
                        }
                    }
                    "readSafSave" -> {
                        val safRef = call.argument<String>("safRef") ?: ""
                        ioExecutor.execute {
                            val bytes = SafStorageHelper.readSafSaveBytes(applicationContext, safRef)
                            runOnUiThread { result.success(bytes) }
                        }
                    }
                    "readSafSaveWithStatus" -> {
                        val safRef = call.argument<String>("safRef") ?: ""
                        ioExecutor.execute {
                            val res = SafStorageHelper.readSafSaveWithStatus(applicationContext, safRef)
                            runOnUiThread { result.success(res) }
                        }
                    }
                    "writeSafSave" -> {
                        val safRef = call.argument<String>("safRef") ?: ""
                        val bytes = call.argument<ByteArray>("bytes") ?: ByteArray(0)
                        ioExecutor.execute {
                            val ok = SafStorageHelper.writeSafSaveBytes(applicationContext, safRef, bytes)
                            val err = SafStorageHelper.lastError
                            runOnUiThread {
                                result.success(mapOf("ok" to ok, "error" to err))
                            }
                        }
                    }
                    "deleteSafSave" -> {
                        val safRef = call.argument<String>("safRef") ?: ""
                        ioExecutor.execute {
                            val ok = SafStorageHelper.deleteSafSaveIfExists(applicationContext, safRef)
                            val err = SafStorageHelper.lastError
                            runOnUiThread {
                                result.success(mapOf("ok" to ok, "error" to err))
                            }
                        }
                    }
                    "deleteDocument" -> {
                        val docUri = call.argument<String>("docUri") ?: ""
                        ioExecutor.execute {
                            val ok = SafStorageHelper.deleteDocumentByUri(applicationContext, docUri)
                            runOnUiThread { result.success(ok) }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQ_PICK_ROM_FOLDER) {
            val cb = pendingFolderResult
            pendingFolderResult = null
            if (resultCode == Activity.RESULT_OK && data?.data != null) {
                val treeUri: Uri = data.data!!
                val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                try {
                    contentResolver.takePersistableUriPermission(treeUri, flags)
                } catch (_: Throwable) {}
                cb?.success(treeUri.toString())
            } else {
                cb?.success(null)
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun getCurrentAndroidGameMode(): Int {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val gm = getSystemService(Context.GAME_SERVICE) as? GameManager
            return gm?.gameMode ?: GameManager.GAME_MODE_STANDARD
        }
        return 0
    }

    private fun syncAndroidGameMode() {
        val mode = getCurrentAndroidGameMode()
        EmulatorBridge.nativeSetGameMode(mode)
    }

    private fun updateAndroidGameState(isLoading: Boolean, isPlaying: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val gm = getSystemService(Context.GAME_SERVICE) as? GameManager ?: return
            val mode = if (isPlaying) {
                GameState.MODE_GAMEPLAY_UNINTERRUPTIBLE
            } else {
                GameState.MODE_CONTENT
            }
            try {
                gm.setGameState(GameState(isLoading, mode))
            } catch (_: Throwable) {
                // Device OEM may restrict or ignore GameState updates; safe no-op.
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

    override fun onPause() {
        if (isGameplaySessionActive) {
            EmulatorBridge.nativePauseEmulation()
            EmulatorBridge.nativeFlushActiveSave()
        }
        super.onPause()
    }

    override fun onStop() {
        if (isGameplaySessionActive) {
            EmulatorBridge.nativeFlushActiveSave()
        }
        super.onStop()
    }

    override fun onDestroy() {
        if (isGameplaySessionActive) {
            EmulatorBridge.nativeFlushActiveSave()
            isGameplaySessionActive = false
        }
        releaseSurfacesInternal()
        EmulatorBridge.nativeDeinit()
        ioExecutor.shutdownNow()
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
