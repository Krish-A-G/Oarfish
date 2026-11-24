#ifndef POKEVAULT_NATIVE_H
#define POKEVAULT_NATIVE_H

#include <jni.h>
#include <cstdint>
#include <string>
#include <android/log.h>

#define LOG_TAG "PokéVaultNative"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, LOG_TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, __VA_ARGS__)
#define LOGW(...) __android_log_print(ANDROID_LOG_WARN, LOG_TAG, __VA_ARGS__)

// Key bitmask mapping
namespace EmulatorKeys {
    constexpr uint32_t A      = 1 << 0;
    constexpr uint32_t B      = 1 << 1;
    constexpr uint32_t SELECT = 1 << 2;
    constexpr uint32_t START  = 1 << 3;
    constexpr uint32_t RIGHT  = 1 << 4;
    constexpr uint32_t LEFT   = 1 << 5;
    constexpr uint32_t UP     = 1 << 6;
    constexpr uint32_t DOWN   = 1 << 7;
    constexpr uint32_t R      = 1 << 8;
    constexpr uint32_t L      = 1 << 9;
    constexpr uint32_t X      = 1 << 10;
    constexpr uint32_t Y      = 1 << 11;
}

#endif // POKEVAULT_NATIVE_H
