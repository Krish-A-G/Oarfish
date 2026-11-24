package com.example.pokemon

import android.view.Surface

object EmulatorBridge {
    init {
        try {
            System.loadLibrary("pokevault_native")
        } catch (e: UnsatisfiedLinkError) {
            android.util.Log.e("PokéVault", "Failed to load native library pokevault_native", e)
        }
    }

    @JvmStatic external fun nativeInit(platform: Int, nativeLibDir: String, biosDir: String, directBoot: Boolean): Boolean
    @JvmStatic external fun nativeLoadRom(romPath: String, savPath: String): Boolean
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
    @JvmStatic external fun nativeDeinit()
}
