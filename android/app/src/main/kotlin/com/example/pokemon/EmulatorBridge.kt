package com.example.pokemon

import android.content.Context
import android.view.Surface
import androidx.annotation.Keep

@Keep
object EmulatorBridge {
    @Volatile
    private var appContext: Context? = null

    init {
        try {
            System.loadLibrary("pokevault_native")
        } catch (e: UnsatisfiedLinkError) {
            android.util.Log.e("OarfishNative", "Failed to load native library pokevault_native", e)
        }
    }

    fun bindContext(context: Context) {
        appContext = context.applicationContext
    }

    @Keep
    @JvmStatic
    fun readSafSaveBytesFromNative(savRef: String): ByteArray? {
        val ctx = appContext ?: return null
        return SafStorageHelper.readSafSaveBytes(ctx, savRef)
    }

    @Keep
    @JvmStatic
    fun writeSafSaveBytesFromNative(savRef: String, data: ByteArray): Boolean {
        val ctx = appContext ?: return false
        return SafStorageHelper.writeSafSaveBytes(ctx, savRef, data)
    }

    @Keep
    @JvmStatic
    fun getLastSafErrorFromNative(): String {
        return SafStorageHelper.lastError
    }

    @JvmStatic external fun nativeInit(platform: Int, nativeLibDir: String, biosDir: String, saveDir: String, directBoot: Boolean): Boolean
    @JvmStatic external fun nativeLoadRom(romPath: String, savPath: String): Boolean
    @JvmStatic external fun nativeLoadRomFromFd(fd: Int, romVirtualPath: String, savPath: String): Boolean
    @JvmStatic external fun nativeSetSurface(screenIndex: Int, surface: Surface?, width: Int, height: Int)
    @JvmStatic external fun nativeStartEmulation(): Boolean
    @JvmStatic external fun nativePauseEmulation()
    @JvmStatic external fun nativeResumeEmulation()
    @JvmStatic external fun nativeStopEmulation()
    @JvmStatic external fun nativeSetMute(isMuted: Boolean)
    @JvmStatic external fun nativeSetVolume(volume: Double)
    @JvmStatic external fun nativeSaveState(statePath: String): Boolean
    @JvmStatic external fun nativeLoadState(statePath: String): Boolean
    @JvmStatic external fun nativeRunFrame(): ByteArray?
    @JvmStatic external fun nativeGetFrameWidth(): Int
    @JvmStatic external fun nativeGetFrameHeight(): Int
    @JvmStatic external fun nativeSetKeys(keymask: Int)
    @JvmStatic external fun nativeSetTouch(x: Int, y: Int, isTouching: Boolean)
    @JvmStatic external fun nativeSetFastForward(multiplier: Double)
    @JvmStatic external fun nativeSaveBattery(savPath: String): Boolean
    @JvmStatic external fun nativeLoadBattery(savPath: String): Boolean
    @JvmStatic external fun nativeFlushActiveSave(): Boolean
    @JvmStatic external fun nativeGetLastSaveError(): String
    @JvmStatic external fun nativeSetGameMode(gameMode: Int)
    @JvmStatic external fun nativeDeinit()
}
