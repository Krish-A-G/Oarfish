#include "pokevault_native.h"
#include <dlfcn.h>
#include <vector>
#include <string>
#include <fstream>
#include <cstring>
#include <cmath>
#include <thread>
#include <atomic>
#include <mutex>
#include <chrono>
#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>
#include <dirent.h>
#include <errno.h>
#include <android/native_window.h>
#include <android/native_window_jni.h>
#include <SLES/OpenSLES.h>
#include <SLES/OpenSLES_Android.h>

// Libretro C ABI Constants and Types
#define RETRO_API_VERSION 1

#define RETRO_ENVIRONMENT_SET_PIXEL_FORMAT 10
#define RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY 9
#define RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY 31
#define RETRO_ENVIRONMENT_GET_LOG_INTERFACE 27
#define RETRO_ENVIRONMENT_GET_CAN_DUPE 3
#define RETRO_ENVIRONMENT_GET_VARIABLE 15
#define RETRO_ENVIRONMENT_SET_VARIABLES 16
#define RETRO_ENVIRONMENT_GET_VARIABLE_UPDATE 17
#define RETRO_ENVIRONMENT_GET_USERNAME 38
#define RETRO_ENVIRONMENT_GET_LANGUAGE 39

#define RETRO_LANGUAGE_ENGLISH 0

#define RETRO_PIXEL_FORMAT_0RGB1555 0
#define RETRO_PIXEL_FORMAT_XRGB8888 1
#define RETRO_PIXEL_FORMAT_RGB565   2

#define RETRO_MEMORY_SAVE_RAM 0
#define RETRO_MEMORY_SYSTEM_RAM 2

#define RETRO_DEVICE_JOYPAD 1
#define RETRO_DEVICE_ID_JOYPAD_B        0
#define RETRO_DEVICE_ID_JOYPAD_Y        1
#define RETRO_DEVICE_ID_JOYPAD_SELECT   2
#define RETRO_DEVICE_ID_JOYPAD_START    3
#define RETRO_DEVICE_ID_JOYPAD_UP       4
#define RETRO_DEVICE_ID_JOYPAD_DOWN     5
#define RETRO_DEVICE_ID_JOYPAD_LEFT     6
#define RETRO_DEVICE_ID_JOYPAD_RIGHT    7
#define RETRO_DEVICE_ID_JOYPAD_A        8
#define RETRO_DEVICE_ID_JOYPAD_X        9
#define RETRO_DEVICE_ID_JOYPAD_L        10
#define RETRO_DEVICE_ID_JOYPAD_R        11

#define RETRO_DEVICE_POINTER 6
#define RETRO_DEVICE_ID_POINTER_X       0
#define RETRO_DEVICE_ID_POINTER_Y       1
#define RETRO_DEVICE_ID_POINTER_PRESSED 2

typedef bool (*retro_environment_t)(unsigned cmd, void *data);
typedef void (*retro_video_refresh_t)(const void *data, unsigned width, unsigned height, size_t pitch);
typedef void (*retro_audio_sample_t)(int16_t left, int16_t right);
typedef size_t (*retro_audio_sample_batch_t)(const int16_t *data, size_t frames);
typedef void (*retro_input_poll_t)(void);
typedef int16_t (*retro_input_state_t)(unsigned port, unsigned device, unsigned index, unsigned id);

struct retro_game_info {
    const char *path;
    const void *data;
    size_t size;
    const char *meta;
};

struct retro_variable {
    const char *key;
    const char *value;
};

enum retro_log_level {
    RETRO_LOG_DEBUG = 0,
    RETRO_LOG_INFO,
    RETRO_LOG_WARN,
    RETRO_LOG_ERROR,
    RETRO_LOG_DUMMY = 0x7FFFFFFF
};

typedef void (*retro_log_printf_t)(enum retro_log_level level, const char *fmt, ...);
struct retro_log_callback {
    retro_log_printf_t log;
};

struct retro_system_info {
    const char *library_name;
    const char *library_version;
    const char *valid_extensions;
    bool need_fullpath;
    bool block_extract;
};

// Core Function Pointers
typedef void (*retro_init_t)(void);
typedef void (*retro_deinit_t)(void);
typedef unsigned (*retro_api_version_t)(void);
typedef void (*retro_get_system_info_t)(struct retro_system_info *info);
typedef void (*retro_set_environment_t)(retro_environment_t);
typedef void (*retro_set_video_refresh_t)(retro_video_refresh_t);
typedef void (*retro_set_audio_sample_t)(retro_audio_sample_t);
typedef void (*retro_set_audio_sample_batch_t)(retro_audio_sample_batch_t);
typedef void (*retro_set_input_poll_t)(retro_input_poll_t);
typedef void (*retro_set_input_state_t)(retro_input_state_t);
typedef bool (*retro_load_game_t)(const struct retro_game_info *game);
typedef void (*retro_unload_game_t)(void);
typedef void (*retro_run_t)(void);
typedef void* (*retro_get_memory_data_t)(unsigned id);
typedef size_t (*retro_get_memory_size_t)(unsigned id);
typedef size_t (*retro_serialize_size_t)(void);
typedef bool (*retro_serialize_t)(void *data, size_t size);
typedef bool (*retro_unserialize_t)(const void *data, size_t size);

static void* sCoreHandle = nullptr;
static retro_init_t sCoreInit = nullptr;
static retro_deinit_t sCoreDeinit = nullptr;
static retro_get_system_info_t sCoreGetSystemInfo = nullptr;
static retro_set_environment_t sCoreSetEnvironment = nullptr;
static retro_set_video_refresh_t sCoreSetVideoRefresh = nullptr;
static retro_set_audio_sample_t sCoreSetAudioSample = nullptr;
static retro_set_audio_sample_batch_t sCoreSetAudioSampleBatch = nullptr;
static retro_set_input_poll_t sCoreSetInputPoll = nullptr;
static retro_set_input_state_t sCoreSetInputState = nullptr;
static retro_load_game_t sCoreLoadGame = nullptr;
static retro_unload_game_t sCoreUnloadGame = nullptr;
static retro_run_t sCoreRun = nullptr;
static retro_get_memory_data_t sCoreGetMemoryData = nullptr;
static retro_get_memory_size_t sCoreGetMemorySize = nullptr;
static retro_serialize_size_t sCoreSerializeSize = nullptr;
static retro_serialize_t sCoreSerialize = nullptr;
static retro_unserialize_t sCoreUnserialize = nullptr;

static int sActivePlatform = 0; // 0 = GBA, 1 = NDS
static unsigned sPixelFormat = RETRO_PIXEL_FORMAT_RGB565;
static std::atomic<uint32_t> sKeyMask{0};
static std::atomic<int> sTouchX{0};
static std::atomic<int> sTouchY{0};
static std::atomic<bool> sTouchDown{false};
static std::atomic<bool> sTouchHasBeenPolled{true};
static std::atomic<double> sFastForward{1.0};
static bool sDirectBoot = true;

static std::vector<uint8_t> sRomBuffer;
static std::vector<uint8_t> sRgbaBuffer; // Output RGBA8888 buffer
static unsigned sCurrentWidth = 0;
static unsigned sCurrentHeight = 0;
static bool sGameLoaded = false;
static std::string sSystemDir = "";
static std::string sSaveDir = "";

// Active Paths for ROM and Battery Save Synchronization
static std::string sActiveRomPath = "";
static std::string sActiveSlotSavPath = "";
static std::string sLastSaveError = "";
static std::string sEphemeralCoreSaveRoot = "";
static uint64_t sLastSyncedSramHash = 0;
static bool sHasSyncedSramHash = false;
static long long sLastMelonSavMtimeNs = 0;
static off_t sLastMelonSavSize = 0;
static std::atomic<int> sGameMode{0}; // 0=standard/unsupported, 2=performance, 3=battery

static JavaVM* sJavaVm = nullptr;
static jclass sBridgeClassGlobalRef = nullptr;

class JniEnvScope {
public:
    JNIEnv* env = nullptr;
    bool attached = false;

    JniEnvScope() {
        if (!sJavaVm) return;
        jint status = sJavaVm->GetEnv(reinterpret_cast<void**>(&env), JNI_VERSION_1_6);
        if (status == JNI_EDETACHED) {
            if (sJavaVm->AttachCurrentThread(&env, nullptr) == JNI_OK) {
                attached = true;
            } else {
                env = nullptr;
            }
        } else if (status != JNI_OK) {
            env = nullptr;
        }
    }

    ~JniEnvScope() {
        if (attached && sJavaVm) {
            sJavaVm->DetachCurrentThread();
        }
    }
};

// Native Surface Rendering (ANativeWindow)
static ANativeWindow* sWindowTop = nullptr;
static ANativeWindow* sWindowBottom = nullptr;
static std::mutex sWindowMutex;
static std::mutex sCoreMutex;

// Background Emulation Thread
static std::thread sEmuThread;
static std::atomic<bool> sEmulationRunning{false};
static std::atomic<bool> sEmulationPaused{false};

// ==============================================================================
// OpenSL ES Native Audio Pipeline
// ==============================================================================
static SLObjectItf sEngineObject = nullptr;
static SLEngineItf sEngineEngine = nullptr;
static SLObjectItf sOutputMixObject = nullptr;
static SLObjectItf sPlayerObject = nullptr;
static SLPlayItf sPlayerPlay = nullptr;
static SLAndroidSimpleBufferQueueItf sPlayerBufferQueue = nullptr;
static std::atomic<bool> sAudioActive{false};
static std::atomic<bool> sAudioMuted{false};
static std::atomic<float> sAudioVolume{1.0f};
static uint32_t sAudioSampleRate = 32768;

// Ring buffer for stereo 16-bit PCM (interleaved L, R)
// Capacity: 32,768 int16_t = 16,384 stereo frames (~0.5s at 32,768 Hz)
static constexpr size_t AUDIO_RING_BUFFER_SIZE = 32768;
static int16_t sAudioRingBuffer[AUDIO_RING_BUFFER_SIZE];
static size_t sAudioReadPos = 0;
static size_t sAudioWritePos = 0;
static std::mutex sAudioMutex;

static uint64_t sTotalAudioSamplesReceived = 0;
static uint64_t sTotalAudioSamplesPlayed = 0;
static uint32_t sAudioUnderrunCount = 0;

// OpenSL ES buffer block: 512 stereo frames = 1024 int16_t = 2048 bytes (~15.6 ms at 32.768 kHz)
static constexpr size_t AUDIO_BLOCK_FRAMES = 512;
static constexpr size_t AUDIO_BLOCK_SAMPLES = AUDIO_BLOCK_FRAMES * 2;
static int16_t sPlaybackBuffer[AUDIO_BLOCK_SAMPLES];

static void bqPlayerCallback(SLAndroidSimpleBufferQueueItf bq, void *context) {
    if (!sAudioActive.load()) return;

    bool hadData = false;
    {
        std::lock_guard<std::mutex> lock(sAudioMutex);
        size_t available = (sAudioWritePos >= sAudioReadPos)
            ? (sAudioWritePos - sAudioReadPos)
            : (AUDIO_RING_BUFFER_SIZE - sAudioReadPos + sAudioWritePos);

        if (available >= AUDIO_BLOCK_SAMPLES && !sAudioMuted.load()) {
            for (size_t i = 0; i < AUDIO_BLOCK_SAMPLES; ++i) {
                sPlaybackBuffer[i] = sAudioRingBuffer[(sAudioReadPos + i) % AUDIO_RING_BUFFER_SIZE];
            }
            sAudioReadPos = (sAudioReadPos + AUDIO_BLOCK_SAMPLES) % AUDIO_RING_BUFFER_SIZE;
            sTotalAudioSamplesPlayed += AUDIO_BLOCK_FRAMES;
            hadData = true;
        }
    }

    if (!hadData) {
        memset(sPlaybackBuffer, 0, AUDIO_BLOCK_SAMPLES * sizeof(int16_t));
        if (!sAudioMuted.load()) {
            sAudioUnderrunCount++;
        }
    }

    (*bq)->Enqueue(bq, sPlaybackBuffer, (SLuint32)(AUDIO_BLOCK_SAMPLES * sizeof(int16_t)));
}

static size_t cb_audio_sample_batch(const int16_t *data, size_t frames) {
    if (!sAudioActive.load() || data == nullptr || frames == 0) return frames;

    size_t samples = frames * 2;
    float vol = sAudioMuted.load() ? 0.0f : sAudioVolume.load();
    if (vol < 0.0f) vol = 0.0f;
    if (vol > 1.0f) vol = 1.0f;

    {
        std::lock_guard<std::mutex> lock(sAudioMutex);
        for (size_t i = 0; i < samples; ++i) {
            int32_t val = (int32_t)(data[i] * vol);
            if (val > 32767) val = 32767;
            if (val < -32768) val = -32768;
            sAudioRingBuffer[sAudioWritePos] = (int16_t)val;
            sAudioWritePos = (sAudioWritePos + 1) % AUDIO_RING_BUFFER_SIZE;
            // Overrun prevention: if write catches read, drop oldest sample
            if (sAudioWritePos == sAudioReadPos) {
                sAudioReadPos = (sAudioReadPos + 2) % AUDIO_RING_BUFFER_SIZE;
            }
        }
    }
    sTotalAudioSamplesReceived += frames;
    return frames;
}

static void cb_audio_sample(int16_t left, int16_t right) {
    if (!sAudioActive.load()) return;
    int16_t pair[2] = {left, right};
    cb_audio_sample_batch(pair, 1);
}

static void shutdownAudioEngine() {
    sAudioActive.store(false);
    if (sPlayerPlay != nullptr) {
        (*sPlayerPlay)->SetPlayState(sPlayerPlay, SL_PLAYSTATE_STOPPED);
    }
    if (sPlayerObject != nullptr) {
        (*sPlayerObject)->Destroy(sPlayerObject);
        sPlayerObject = nullptr;
        sPlayerPlay = nullptr;
        sPlayerBufferQueue = nullptr;
    }
    if (sOutputMixObject != nullptr) {
        (*sOutputMixObject)->Destroy(sOutputMixObject);
        sOutputMixObject = nullptr;
    }
    if (sEngineObject != nullptr) {
        (*sEngineObject)->Destroy(sEngineObject);
        sEngineObject = nullptr;
        sEngineEngine = nullptr;
    }
    LOGI("[OpenSL Audio] Audio engine shut down. Stats: received=%llu, played=%llu, underruns=%u",
         (unsigned long long)sTotalAudioSamplesReceived,
         (unsigned long long)sTotalAudioSamplesPlayed,
         sAudioUnderrunCount);
}

static bool initAudioEngine(uint32_t sampleRate) {
    shutdownAudioEngine();

    sAudioSampleRate = sampleRate;
    sTotalAudioSamplesReceived = 0;
    sTotalAudioSamplesPlayed = 0;
    sAudioUnderrunCount = 0;
    {
        std::lock_guard<std::mutex> lock(sAudioMutex);
        sAudioReadPos = 0;
        sAudioWritePos = 0;
        memset(sAudioRingBuffer, 0, sizeof(sAudioRingBuffer));
    }

    SLresult res;
    res = slCreateEngine(&sEngineObject, 0, nullptr, 0, nullptr, nullptr);
    if (res != SL_RESULT_SUCCESS) {
        LOGE("[OpenSL Audio] slCreateEngine failed: 0x%08x", res);
        return false;
    }
    res = (*sEngineObject)->Realize(sEngineObject, SL_BOOLEAN_FALSE);
    if (res != SL_RESULT_SUCCESS) {
        LOGE("[OpenSL Audio] Engine Realize failed: 0x%08x", res);
        return false;
    }
    res = (*sEngineObject)->GetInterface(sEngineObject, SL_IID_ENGINE, &sEngineEngine);
    if (res != SL_RESULT_SUCCESS) {
        LOGE("[OpenSL Audio] Engine GetInterface failed: 0x%08x", res);
        return false;
    }

    res = (*sEngineEngine)->CreateOutputMix(sEngineEngine, &sOutputMixObject, 0, nullptr, nullptr);
    if (res != SL_RESULT_SUCCESS) {
        LOGE("[OpenSL Audio] CreateOutputMix failed: 0x%08x", res);
        return false;
    }
    res = (*sOutputMixObject)->Realize(sOutputMixObject, SL_BOOLEAN_FALSE);
    if (res != SL_RESULT_SUCCESS) {
        LOGE("[OpenSL Audio] OutputMix Realize failed: 0x%08x", res);
        return false;
    }

    SLDataLocator_AndroidSimpleBufferQueue loc_bufq = {
        SL_DATALOCATOR_ANDROIDSIMPLEBUFFERQUEUE,
        3
    };

    SLDataFormat_PCM format_pcm = {
        SL_DATAFORMAT_PCM,
        2, // Stereo
        sampleRate * 1000, // milliHz (32768 * 1000 = 32768000)
        SL_PCMSAMPLEFORMAT_FIXED_16,
        SL_PCMSAMPLEFORMAT_FIXED_16,
        SL_SPEAKER_FRONT_LEFT | SL_SPEAKER_FRONT_RIGHT,
        SL_BYTEORDER_LITTLEENDIAN
    };

    SLDataSource audioSrc = {&loc_bufq, &format_pcm};
    SLDataLocator_OutputMix loc_outmix = {SL_DATALOCATOR_OUTPUTMIX, sOutputMixObject};
    SLDataSink audioSnk = {&loc_outmix, nullptr};

    const SLInterfaceID ids[2] = {SL_IID_BUFFERQUEUE, SL_IID_VOLUME};
    const SLboolean req[2] = {SL_BOOLEAN_TRUE, SL_BOOLEAN_TRUE};

    res = (*sEngineEngine)->CreateAudioPlayer(sEngineEngine, &sPlayerObject, &audioSrc, &audioSnk, 2, ids, req);
    if (res != SL_RESULT_SUCCESS) {
        LOGW("[OpenSL Audio] CreateAudioPlayer failed at %u Hz (0x%08x). Attempting 44100 Hz fallback.", sampleRate, res);
        format_pcm.samplesPerSec = 44100 * 1000;
        res = (*sEngineEngine)->CreateAudioPlayer(sEngineEngine, &sPlayerObject, &audioSrc, &audioSnk, 2, ids, req);
        if (res != SL_RESULT_SUCCESS) {
            LOGE("[OpenSL Audio] Fallback CreateAudioPlayer failed: 0x%08x", res);
            return false;
        }
    }

    res = (*sPlayerObject)->Realize(sPlayerObject, SL_BOOLEAN_FALSE);
    if (res != SL_RESULT_SUCCESS) {
        LOGE("[OpenSL Audio] Player Realize failed: 0x%08x", res);
        return false;
    }

    res = (*sPlayerObject)->GetInterface(sPlayerObject, SL_IID_PLAY, &sPlayerPlay);
    res = (*sPlayerObject)->GetInterface(sPlayerObject, SL_IID_BUFFERQUEUE, &sPlayerBufferQueue);

    res = (*sPlayerBufferQueue)->RegisterCallback(sPlayerBufferQueue, bqPlayerCallback, nullptr);

    sAudioActive.store(true);

    // Enqueue 2 initial silence buffers to prime the stream
    memset(sPlaybackBuffer, 0, sizeof(sPlaybackBuffer));
    (*sPlayerBufferQueue)->Enqueue(sPlayerBufferQueue, sPlaybackBuffer, sizeof(sPlaybackBuffer));
    (*sPlayerBufferQueue)->Enqueue(sPlayerBufferQueue, sPlaybackBuffer, sizeof(sPlaybackBuffer));

    res = (*sPlayerPlay)->SetPlayState(sPlayerPlay, SL_PLAYSTATE_PLAYING);
    LOGI("[OpenSL Audio] Audio playback started at %u Hz (Stereo 16-bit PCM)", sampleRate);
    return true;
}

static void pauseAudioEngine() {
    if (sPlayerPlay != nullptr) {
        (*sPlayerPlay)->SetPlayState(sPlayerPlay, SL_PLAYSTATE_PAUSED);
        LOGI("[OpenSL Audio] Audio stream paused.");
    }
}

static void resumeAudioEngine() {
    if (sPlayerPlay != nullptr) {
        (*sPlayerPlay)->SetPlayState(sPlayerPlay, SL_PLAYSTATE_PLAYING);
        LOGI("[OpenSL Audio] Audio stream resumed.");
    }
}

// ==============================================================================
// Battery Save Synchronization & Atomic POSIX Persistence Helpers
// ==============================================================================
static std::string getParentDir(const std::string& path) {
    size_t pos = path.find_last_of("/\\");
    if (pos == std::string::npos) return "";
    return path.substr(0, pos);
}

static bool ensureDirRecursive(const std::string& dirPath) {
    if (dirPath.empty()) return false;
    struct stat st;
    if (stat(dirPath.c_str(), &st) == 0) {
        return S_ISDIR(st.st_mode);
    }
    std::string parent = getParentDir(dirPath);
    if (!parent.empty() && parent != dirPath) {
        ensureDirRecursive(parent);
    }
    if (mkdir(dirPath.c_str(), 0755) == 0 || errno == EEXIST) {
        return true;
    }
    return false;
}

static bool isSafSaveRef(const std::string& path) {
    return path.rfind("safsave::", 0) == 0;
}

static std::string deriveIsolatedSaveDir(const std::string& savPath, const std::string& workRoot) {
    const std::string& fallbackRoot = !workRoot.empty() ? workRoot : sSystemDir;
    if (savPath.empty()) return fallbackRoot;

    if (isSafSaveRef(savPath)) {
        uint64_t h = 14695981039346656037ULL;
        for (unsigned char c : savPath) {
            h ^= c;
            h *= 1099511628211ULL;
        }
        char hexBuf[32];
        snprintf(hexBuf, sizeof(hexBuf), "%016llx", (unsigned long long)h);
        std::string coreDir = fallbackRoot + "/saf_" + std::string(hexBuf);
        if (ensureDirRecursive(coreDir)) {
            return coreDir;
        }
        return fallbackRoot;
    }

    std::string parent = getParentDir(savPath);
    size_t slash = savPath.find_last_of("/\\");
    std::string fname = (slash == std::string::npos) ? savPath : savPath.substr(slash + 1);
    size_t dot = fname.find_last_of('.');
    std::string slotName = (dot == std::string::npos) ? fname : fname.substr(0, dot);
    std::string coreDir = parent + "/" + slotName + "_core";
    if (ensureDirRecursive(coreDir)) {
        return coreDir;
    }
    return fallbackRoot;
}

static std::string getMelonSavePath(const std::string& romPath) {
    const std::string& saveRoot = !sSaveDir.empty() ? sSaveDir : sSystemDir;
    if (romPath.empty() || saveRoot.empty()) return "";
    size_t lastSlash = romPath.find_last_of("/\\");
    std::string filename = (lastSlash == std::string::npos) ? romPath : romPath.substr(lastSlash + 1);
    size_t lastDot = filename.find_last_of('.');
    std::string basename = (lastDot == std::string::npos) ? filename : filename.substr(0, lastDot);
    return saveRoot + "/" + basename + ".sav";
}

static bool fileExistsNonEmpty(const std::string& path, off_t* outSize = nullptr) {
    struct stat st;
    if (stat(path.c_str(), &st) != 0) return false;
    if (outSize) *outSize = st.st_size;
    return st.st_size > 0;
}

static bool isBufferUniform(const uint8_t* data, size_t size) {
    if (data == nullptr || size == 0) return true;
    uint8_t first = data[0];
    if (first != 0x00 && first != 0xFF) return false;
    for (size_t i = 1; i < size; ++i) {
        if (data[i] != first) return false;
    }
    return true;
}

static uint64_t computeFnv1a64(const uint8_t* data, size_t size) {
    uint64_t hash = 14695981039346656037ULL;
    for (size_t i = 0; i < size; ++i) {
        hash ^= data[i];
        hash *= 1099511628211ULL;
    }
    return hash;
}

static void cleanupInterruptedTemps(const std::string& dirPath) {
    if (dirPath.empty()) return;
    DIR* dir = opendir(dirPath.c_str());
    if (!dir) return;
    struct dirent* entry;
    while ((entry = readdir(dir)) != nullptr) {
        std::string name(entry->d_name);
        if (name.find(".sav.tmp") != std::string::npos) {
            std::string fullPath = dirPath + "/" + name;
            remove(fullPath.c_str());
            LOGW("[Oarfish Save] Cleaned orphaned temp save file: %s", fullPath.c_str());
        }
    }
    closedir(dir);
}

static bool writeBytesAtomically(const std::string& targetPath, const uint8_t* data, size_t size) {
    if (targetPath.empty() || data == nullptr || size == 0) {
        sLastSaveError = "Refusing to write empty or invalid battery save buffer.";
        return false;
    }

    std::string parent = getParentDir(targetPath);
    if (!parent.empty()) {
        ensureDirRecursive(parent);
    }

    std::string tempPath = targetPath + ".tmp";
    int fd = open(tempPath.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) {
        sLastSaveError = std::string("Failed to open temp save file: ") + strerror(errno);
        return false;
    }

    size_t writtenTotal = 0;
    while (writtenTotal < size) {
        ssize_t n = write(fd, data + writtenTotal, size - writtenTotal);
        if (n < 0) {
            if (errno == EINTR) continue;
            sLastSaveError = std::string("Write error during battery save: ") + strerror(errno);
            close(fd);
            remove(tempPath.c_str());
            return false;
        }
        writtenTotal += (size_t)n;
    }

    if (fsync(fd) != 0) {
        sLastSaveError = std::string("fsync error during battery save: ") + strerror(errno);
        close(fd);
        remove(tempPath.c_str());
        return false;
    }
    close(fd);

    if (rename(tempPath.c_str(), targetPath.c_str()) != 0) {
        sLastSaveError = std::string("Atomic rename error during battery save: ") + strerror(errno);
        remove(tempPath.c_str());
        return false;
    }

    sLastSaveError.clear();
    return true;
}

static void stripOptionalDesmumeFooter(std::vector<uint8_t>& buf) {
    // Strip 32-byte legacy footer: "|-DESMUME SAVE-|"
    if (buf.size() >= 32) {
        static const char magic32[] = "|-DESMUME SAVE-|";
        if (buf.size() == 524320 ||
            (buf.size() >= 32 && memcmp(buf.data() + buf.size() - 16, magic32, 16) == 0)) {
            buf.resize(buf.size() - 32);
            return;
        }
    }
    // Strip standard 512-byte DeSmuME .dsv footer: "|<--Fit concentric circles here to make this headline simpler-->|"
    static const char magic512[] = "|<--Fit concentric circles here to make this headline simpler-->|";
    if (buf.size() > 512) {
        size_t start = buf.size() - 512;
        for (size_t off = start; off + 64 <= buf.size(); ++off) {
            if (memcmp(buf.data() + off, magic512, 64) == 0) {
                buf.resize(start);
                return;
            }
        }
    }
}

static bool clearPendingJniException(JNIEnv* env, const char* context) {
    if (env != nullptr && env->ExceptionCheck()) {
        LOGE("[Oarfish Save] JNI exception in %s", context);
        env->ExceptionDescribe();
        env->ExceptionClear();
        return true;
    }
    return false;
}

static bool callKotlinReadSafSave(const std::string& savRef, std::vector<uint8_t>& outBytes) {
    JniEnvScope scope;
    if (!scope.env || !sBridgeClassGlobalRef) {
        sLastSaveError = "JNI SAF bridge unavailable for read.";
        return false;
    }
    jmethodID mid = scope.env->GetStaticMethodID(
        sBridgeClassGlobalRef, "readSafSaveBytesFromNative", "(Ljava/lang/String;)[B");
    if (clearPendingJniException(scope.env, "GetStaticMethodID(readSafSaveBytesFromNative)") || !mid) {
        sLastSaveError = "Missing readSafSaveBytesFromNative JNI method.";
        return false;
    }
    jstring jRef = scope.env->NewStringUTF(savRef.c_str());
    if (clearPendingJniException(scope.env, "NewStringUTF(readSafSaveBytesFromNative)") || jRef == nullptr) {
        sLastSaveError = "Failed allocating JNI string for SAF save read.";
        return false;
    }
    jbyteArray arr = (jbyteArray)scope.env->CallStaticObjectMethod(sBridgeClassGlobalRef, mid, jRef);
    scope.env->DeleteLocalRef(jRef);
    if (clearPendingJniException(scope.env, "CallStaticObjectMethod(readSafSaveBytesFromNative)")) {
        sLastSaveError = "Kotlin SAF save read threw an exception.";
        return false;
    }
    if (arr == nullptr) {
        return false;
    }
    jsize len = scope.env->GetArrayLength(arr);
    if (len <= 0) {
        scope.env->DeleteLocalRef(arr);
        return false;
    }
    outBytes.resize((size_t)len);
    scope.env->GetByteArrayRegion(arr, 0, len, reinterpret_cast<jbyte*>(outBytes.data()));
    scope.env->DeleteLocalRef(arr);
    if (clearPendingJniException(scope.env, "GetByteArrayRegion(readSafSaveBytesFromNative)")) {
        outBytes.clear();
        sLastSaveError = "Failed copying SAF save bytes across JNI.";
        return false;
    }
    return true;
}

static bool callKotlinWriteSafSave(const std::string& savRef, const uint8_t* data, size_t size) {
    if (data == nullptr || size == 0) {
        sLastSaveError = "Refusing to write empty battery save to SAF folder.";
        return false;
    }
    JniEnvScope scope;
    if (!scope.env || !sBridgeClassGlobalRef) {
        sLastSaveError = "JNI SAF bridge unavailable for write.";
        return false;
    }
    jmethodID mid = scope.env->GetStaticMethodID(
        sBridgeClassGlobalRef, "writeSafSaveBytesFromNative", "(Ljava/lang/String;[B)Z");
    if (clearPendingJniException(scope.env, "GetStaticMethodID(writeSafSaveBytesFromNative)") || !mid) {
        sLastSaveError = "Missing writeSafSaveBytesFromNative JNI method.";
        return false;
    }
    jstring jRef = scope.env->NewStringUTF(savRef.c_str());
    jbyteArray arr = scope.env->NewByteArray((jsize)size);
    if (clearPendingJniException(scope.env, "NewStringUTF/NewByteArray(writeSafSave)") || jRef == nullptr || arr == nullptr) {
        if (jRef) scope.env->DeleteLocalRef(jRef);
        if (arr) scope.env->DeleteLocalRef(arr);
        sLastSaveError = "Failed allocating JNI buffers for SAF save write.";
        return false;
    }
    scope.env->SetByteArrayRegion(arr, 0, (jsize)size, reinterpret_cast<const jbyte*>(data));
    jboolean ok = scope.env->CallStaticBooleanMethod(sBridgeClassGlobalRef, mid, jRef, arr);
    scope.env->DeleteLocalRef(jRef);
    scope.env->DeleteLocalRef(arr);
    if (clearPendingJniException(scope.env, "CallStaticBooleanMethod(writeSafSaveBytesFromNative)")) {
        sLastSaveError = "Kotlin SAF save write threw an exception.";
        return false;
    }

    if (ok == JNI_TRUE) {
        sLastSaveError.clear();
        return true;
    }

    jmethodID errMid = scope.env->GetStaticMethodID(
        sBridgeClassGlobalRef, "getLastSafErrorFromNative", "()Ljava/lang/String;");
    if (!clearPendingJniException(scope.env, "GetStaticMethodID(getLastSafErrorFromNative)") && errMid) {
        jstring jErr = (jstring)scope.env->CallStaticObjectMethod(sBridgeClassGlobalRef, errMid);
        if (!clearPendingJniException(scope.env, "CallStaticObjectMethod(getLastSafErrorFromNative)") && jErr) {
            const char* chars = scope.env->GetStringUTFChars(jErr, nullptr);
            sLastSaveError = chars ? chars : "Failed writing save file to SAF folder.";
            if (chars) scope.env->ReleaseStringUTFChars(jErr, chars);
            scope.env->DeleteLocalRef(jErr);
            return false;
        }
    }
    sLastSaveError = "Failed writing save file to ROM folder.";
    return false;
}

static bool writeSaveDestination(const std::string& targetPath, const uint8_t* data, size_t size) {
    if (isSafSaveRef(targetPath)) {
        return callKotlinWriteSafSave(targetPath, data, size);
    }
    return writeBytesAtomically(targetPath, data, size);
}

static bool flushActiveBatterySaveLocked(const std::string& targetPath, bool onlyIfChanged) {
    if (sCoreHandle == nullptr || targetPath.empty()) return false;
    const bool isSafTarget = isSafSaveRef(targetPath);

    if (sActivePlatform == 1) {
        std::string melonSav = getMelonSavePath(sActiveRomPath);
        if (melonSav.empty()) return false;

        struct stat st;
        if (stat(melonSav.c_str(), &st) != 0 || st.st_size <= 0) {
            // Do NOT overwrite existing valid save with missing/empty core save
            return true;
        }

        long long mtimeNs = (long long)st.st_mtim.tv_sec * 1000000000LL + (long long)st.st_mtim.tv_nsec;
        if (onlyIfChanged && mtimeNs == sLastMelonSavMtimeNs && st.st_size == sLastMelonSavSize) {
            if (isSafTarget || fileExistsNonEmpty(targetPath)) {
                return true;
            }
        }

        std::ifstream in(melonSav, std::ios::binary | std::ios::ate);
        if (!in.is_open()) {
            sLastSaveError = "Could not read flushed NDS save buffer.";
            return false;
        }
        std::streamsize len = in.tellg();
        if (len <= 0) return true;
        in.seekg(0, std::ios::beg);
        std::vector<uint8_t> buf((size_t)len);
        if (!in.read(reinterpret_cast<char*>(buf.data()), len)) {
            sLastSaveError = "Incomplete read of flushed NDS save.";
            return false;
        }
        in.close();

        if (isBufferUniform(buf.data(), buf.size())) {
            // Preserve valid existing save or fresh empty state; do not write uninitialized uniform 0x00/0xFF SRAM
            return true;
        }

        if (writeSaveDestination(targetPath, buf.data(), buf.size())) {
            sLastMelonSavMtimeNs = mtimeNs;
            sLastMelonSavSize = st.st_size;
            LOGI("[Oarfish Save] Synced NDS battery save (%zu bytes) -> %s",
                 buf.size(), targetPath.c_str());
            return true;
        }
        return false;
    }

    // GBA (mGBA)
    if (sCoreGetMemoryData && sCoreGetMemorySize) {
        void* sram = sCoreGetMemoryData(RETRO_MEMORY_SAVE_RAM);
        size_t size = sCoreGetMemorySize(RETRO_MEMORY_SAVE_RAM);
        if (sram == nullptr || size == 0) {
            if (!isSafTarget && fileExistsNonEmpty(targetPath)) return true;
            sLastSaveError = "GBA core SRAM pointer unavailable.";
            return false;
        }

        const uint8_t* bytes = static_cast<const uint8_t*>(sram);
        if (isBufferUniform(bytes, size)) {
            // Preserve valid existing save; do not overwrite with uninitialized 0x00/0xFF SRAM
            return true;
        }

        uint64_t hash = computeFnv1a64(bytes, size);
        if (onlyIfChanged && sHasSyncedSramHash && hash == sLastSyncedSramHash) {
            if (isSafTarget || fileExistsNonEmpty(targetPath)) {
                return true;
            }
        }

        if (writeSaveDestination(targetPath, bytes, size)) {
            sLastSyncedSramHash = hash;
            sHasSyncedSramHash = true;
            LOGI("[Oarfish Save] Synced GBA battery save (%zu bytes) -> %s", size, targetPath.c_str());
            return true;
        }
        return false;
    }

    sLastSaveError = "Core memory symbols unavailable.";
    return false;
}

// -----------------------------------------------------------------------------
// Nintendo DS Firmware Synthesis (Clean DS Lite 128KB Firmware with Valid Wi-Fi)
// -----------------------------------------------------------------------------
// melonDS computes CRC-16 with polynomial 0xa001 (bit-reversed 0x8005).
// Wi-Fi calibration uses init = 0x0000; User settings use init = 0xffff.
static uint16_t melonCrc16(const uint8_t* data, size_t len, uint16_t init) {
    uint16_t crc = init;
    for (size_t i = 0; i < len; ++i) {
        crc ^= data[i];
        for (int bit = 0; bit < 8; ++bit) {
            if (crc & 1) {
                crc = (crc >> 1) ^ 0xa001;
            } else {
                crc >>= 1;
            }
        }
    }
    return crc;
}

static bool ensureCleanFirmwareBinary(const std::string& biosDir) {
    if (biosDir.empty()) return false;
    std::string fwPath = biosDir + "/firmware.bin";

    // If a valid firmware file (>= 128KB) already exists, preserve it!
    std::ifstream existing(fwPath, std::ios::binary | std::ios::ate);
    if (existing.is_open()) {
        size_t size = existing.tellg();
        existing.close();
        if (size >= 131072) {
            LOGI("[Firmware] Preserving existing firmware.bin (%zu bytes) at: %s", size, fwPath.c_str());
            return true;
        }
    }

    LOGI("[Firmware] Synthesizing clean DS Lite firmware.bin (128 KB) at: %s", fwPath.c_str());
    constexpr size_t FW_SIZE = 131072; // 128 KiB clean DS Lite firmware
    std::vector<uint8_t> fw(FW_SIZE, 0xFF);

    // 1. User Settings Pointer at 0x20
    // Offset in units of 8 bytes: 0x1FE00 / 8 = 0x3FC0
    uint16_t userSettingsPtr = 0x3FC0;
    fw[0x20] = (uint8_t)(userSettingsPtr & 0xFF);
    fw[0x21] = (uint8_t)((userSettingsPtr >> 8) & 0xFF);

    // 2. Wi-Fi Configuration Block (starting at 0x2A)
    // 0x2C: config_length = 0x138 (312 bytes, covers 0x2C to 0x163)
    uint16_t configLen = 0x0138;
    fw[0x2C] = (uint8_t)(configLen & 0xFF);
    fw[0x2D] = (uint8_t)((configLen >> 8) & 0xFF);
    fw[0x2E] = 0x00;
    fw[0x2F] = 0x05; // DS Lite Wi-Fi ID

    // Console MAC Address: 00:09:BF:12:34:56 (Nintendo OUI 00:09:BF)
    fw[0x36] = 0x00;
    fw[0x37] = 0x09;
    fw[0x38] = 0xBF;
    fw[0x39] = 0x12;
    fw[0x3A] = 0x34;
    fw[0x3B] = 0x56;

    // Enabled Channels: 1..13 (mask = 0x3FFE)
    uint16_t channelsMask = 0x3FFE;
    fw[0x3C] = (uint8_t)(channelsMask & 0xFF);
    fw[0x3D] = (uint8_t)((channelsMask >> 8) & 0xFF);
    fw[0x3E] = 0xFF;
    fw[0x3F] = 0xFF;

    // RF Chip Type: 0x03 (DS Lite Type 3 RF)
    fw[0x40] = 0x03;
    fw[0x41] = 0x01;

    // Baseband / RF Calibration parameters for channels 1..14
    for (int ch = 0; ch < 14; ++ch) {
        size_t offset = 0x42 + ch * 4;
        if (offset + 4 <= 0x164) {
            fw[offset + 0] = 0x05;
            fw[offset + 1] = 0x1B;
            fw[offset + 2] = 0x2C;
            fw[offset + 3] = 0x00;
        }
    }

    // Calculate Wi-Fi CRC16 over 0x2C .. 0x2C + configLen (312 bytes), init = 0x0000
    uint16_t wifiCrc = melonCrc16(&fw[0x2C], configLen, 0x0000);
    fw[0x2A] = (uint8_t)(wifiCrc & 0xFF);
    fw[0x2B] = (uint8_t)((wifiCrc >> 8) & 0xFF);

    // 3. User Settings Blocks (USER0 at 0x1FE00, USER1 at 0x1FF00)
    const uint32_t userOffsets[2] = {0x1FE00, 0x1FF00};
    const char16_t nickname[] = u"Oarfish"; // UTF-16LE
    const size_t nameCharCount = sizeof(nickname) / sizeof(char16_t) - 1; // 7 chars

    for (int u = 0; u < 2; ++u) {
        uint32_t base = userOffsets[u];
        uint8_t* uBlock = &fw[base];
        memset(uBlock, 0, 0x70);

        uBlock[0x00] = 0x05; // Version (DS Lite)
        uBlock[0x01] = 0x01; // Favorite Color: Blue
        uBlock[0x02] = 0x01; // Birthday Month: January
        uBlock[0x03] = 0x01; // Birthday Day: 1

        // Nickname at 0x04 (up to 10 UTF-16LE chars)
        memcpy(&uBlock[0x04], nickname, nameCharCount * 2);
        uBlock[0x18] = (uint8_t)nameCharCount;

        // Message at 0x1A (up to 26 UTF-16LE chars)
        memcpy(&uBlock[0x1A], nickname, nameCharCount * 2);
        uBlock[0x4E] = (uint8_t)nameCharCount;

        uBlock[0x50] = 0x00; // Language: English (0)
        uBlock[0x51] = 0x00; // Flags

        // Touch Calibration: (0, 0) -> (4095, 4095)
        uint16_t x1 = 0x0000, y1 = 0x0000, x2 = 0x0FFF, y2 = 0x0FFF;
        memcpy(&uBlock[0x58], &x1, 2);
        memcpy(&uBlock[0x5A], &y1, 2);
        memcpy(&uBlock[0x5C], &x2, 2);
        memcpy(&uBlock[0x5E], &y2, 2);

        // Update Counter at base + 0x70: 0x0001
        fw[base + 0x70] = 0x01;
        fw[base + 0x71] = 0x00;

        // CRC16 over 112 bytes (0x70), init = 0xFFFF
        uint16_t userCrc = melonCrc16(uBlock, 0x70, 0xFFFF);
        fw[base + 0x72] = (uint8_t)(userCrc & 0xFF);
        fw[base + 0x73] = (uint8_t)((userCrc >> 8) & 0xFF);
    }

    std::ofstream out(fwPath, std::ios::binary | std::ios::trunc);
    if (!out.is_open()) {
        LOGE("[Firmware] Failed to write synthesized firmware to: %s", fwPath.c_str());
        return false;
    }
    out.write((const char*)fw.data(), fw.size());
    out.flush();
    LOGI("[Firmware] Successfully wrote 128KB clean DS Lite firmware with valid Wi-Fi CRC (0x%04x) to %s",
         wifiCrc, fwPath.c_str());
    return true;
}

static void cb_log(enum retro_log_level level, const char *fmt, ...) {
    va_list args;
    va_start(args, fmt);
    int androidLevel = ANDROID_LOG_INFO;
    if (level == RETRO_LOG_DEBUG) androidLevel = ANDROID_LOG_DEBUG;
    else if (level == RETRO_LOG_INFO) androidLevel = ANDROID_LOG_INFO;
    else if (level == RETRO_LOG_WARN) androidLevel = ANDROID_LOG_WARN;
    else if (level == RETRO_LOG_ERROR) androidLevel = ANDROID_LOG_ERROR;
    __android_log_vprint(androidLevel, "melonDS_Core", fmt, args);
    va_end(args);
}

// Libretro Environment Callback
static bool cb_environment(unsigned cmd, void *data) {
    switch (cmd) {
        case RETRO_ENVIRONMENT_SET_PIXEL_FORMAT: {
            unsigned fmt = *(const unsigned *)data;
            if (fmt == RETRO_PIXEL_FORMAT_RGB565 ||
                fmt == RETRO_PIXEL_FORMAT_XRGB8888 ||
                fmt == RETRO_PIXEL_FORMAT_0RGB1555) {
                sPixelFormat = fmt;
                return true;
            }
            return false;
        }
        case RETRO_ENVIRONMENT_GET_VARIABLE: {
            struct retro_variable *var = (struct retro_variable *)data;
            if (var != nullptr && var->key != nullptr) {
                if (strcmp(var->key, "melonds_boot_directly") == 0) {
                    var->value = sDirectBoot ? "enabled" : "disabled";
                    LOGI("[cb_environment] melonds_boot_directly -> %s", var->value);
                    return true;
                }
                if (strcmp(var->key, "melonds_screen_layout") == 0) {
                    var->value = "Top/Bottom";
                    return true;
                }
                if (strcmp(var->key, "melonds_jit_enable") == 0) {
                    var->value = "enabled";
                    return true;
                }
                if (strcmp(var->key, "melonds_threaded_renderer") == 0) {
                    var->value = "enabled";
                    return true;
                }
                if (strcmp(var->key, "melonds_console_mode") == 0) {
                    var->value = "DS";
                    return true;
                }
                if (strcmp(var->key, "melonds_touch_mode") == 0) {
                    var->value = "Touch";
                    return true;
                }
                if (strcmp(var->key, "melonds_use_fw_settings") == 0) {
                    var->value = "enabled";
                    LOGI("[cb_environment] melonds_use_fw_settings -> enabled");
                    return true;
                }
                if (strcmp(var->key, "melonds_randomize_mac_address") == 0) {
                    var->value = "disabled";
                    LOGI("[cb_environment] melonds_randomize_mac_address -> disabled");
                    return true;
                }
                if (strcmp(var->key, "melonds_language") == 0) {
                    var->value = "English";
                    return true;
                }
                if (strcmp(var->key, "melonds_audio_interpolation") == 0) {
                    var->value = "none";
                    return true;
                }
                LOGI("[cb_environment] Unhandled GET_VARIABLE key: %s", var->key);
            }
            return false;
        }
        case RETRO_ENVIRONMENT_SET_VARIABLES: {
            return true;
        }
        case RETRO_ENVIRONMENT_GET_VARIABLE_UPDATE: {
            if (data != nullptr) {
                *(bool *)data = false;
                return true;
            }
            return false;
        }
        case RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY: {
            if (data != nullptr) {
                *(const char **)data = sSystemDir.c_str();
                return true;
            }
            return false;
        }
        case RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY: {
            if (data != nullptr) {
                const std::string& saveDir = !sSaveDir.empty() ? sSaveDir : sSystemDir;
                *(const char **)data = saveDir.c_str();
                return true;
            }
            return false;
        }
        case RETRO_ENVIRONMENT_GET_CAN_DUPE: {
            if (data != nullptr) {
                *(bool *)data = true;
                return true;
            }
            return false;
        }
        case RETRO_ENVIRONMENT_GET_LOG_INTERFACE: {
            struct retro_log_callback *cb = (struct retro_log_callback *)data;
            if (cb != nullptr) {
                cb->log = cb_log;
                return true;
            }
            return false;
        }
        case RETRO_ENVIRONMENT_GET_USERNAME: {
            if (data != nullptr) {
                *(const char **)data = "Oarfish";
                return true;
            }
            return false;
        }
        case RETRO_ENVIRONMENT_GET_LANGUAGE: {
            if (data != nullptr) {
                *(unsigned *)data = RETRO_LANGUAGE_ENGLISH;
                LOGI("[cb_environment] RETRO_ENVIRONMENT_GET_LANGUAGE -> ENGLISH (0)");
                return true;
            }
            return false;
        }
        default:
            LOGI("[cb_environment] Unhandled cmd: %u", cmd);
            return false;
    }
}

// Converts core RGB565/XRGB8888/0RGB1555 pixel buffer to standard RGBA8888
static void cb_video_refresh(const void *data, unsigned width, unsigned height, size_t pitch) {
    if (data == nullptr || width == 0 || height == 0) return;

    sCurrentWidth = width;
    sCurrentHeight = height;

    size_t totalPixels = width * height;
    if (sRgbaBuffer.size() < totalPixels * 4) {
        sRgbaBuffer.resize(totalPixels * 4);
    }

    uint8_t* dst = sRgbaBuffer.data();

    if (sPixelFormat == RETRO_PIXEL_FORMAT_RGB565) {
        for (unsigned y = 0; y < height; ++y) {
            const uint16_t* srcLine = (const uint16_t*)((const uint8_t*)data + y * pitch);
            uint8_t* dstLine = dst + (y * width * 4);
            for (unsigned x = 0; x < width; ++x) {
                uint16_t pixel = srcLine[x];
                uint8_t r = ((pixel >> 11) & 0x1F); r = (r << 3) | (r >> 2);
                uint8_t g = ((pixel >> 5) & 0x3F);  g = (g << 2) | (g >> 4);
                uint8_t b = (pixel & 0x1F);         b = (b << 3) | (b >> 2);
                dstLine[x * 4 + 0] = r;
                dstLine[x * 4 + 1] = g;
                dstLine[x * 4 + 2] = b;
                dstLine[x * 4 + 3] = 0xFF;
            }
        }
    } else if (sPixelFormat == RETRO_PIXEL_FORMAT_XRGB8888) {
        for (unsigned y = 0; y < height; ++y) {
            const uint32_t* srcLine = (const uint32_t*)((const uint8_t*)data + y * pitch);
            uint8_t* dstLine = dst + (y * width * 4);
            for (unsigned x = 0; x < width; ++x) {
                uint32_t pixel = srcLine[x];
                dstLine[x * 4 + 0] = (pixel >> 16) & 0xFF; // R
                dstLine[x * 4 + 1] = (pixel >> 8) & 0xFF;  // G
                dstLine[x * 4 + 2] = pixel & 0xFF;         // B
                dstLine[x * 4 + 3] = 0xFF;                 // A
            }
        }
    } else if (sPixelFormat == RETRO_PIXEL_FORMAT_0RGB1555) {
        for (unsigned y = 0; y < height; ++y) {
            const uint16_t* srcLine = (const uint16_t*)((const uint8_t*)data + y * pitch);
            uint8_t* dstLine = dst + (y * width * 4);
            for (unsigned x = 0; x < width; ++x) {
                uint16_t pixel = srcLine[x];
                uint8_t r = ((pixel >> 10) & 0x1F); r = (r << 3) | (r >> 2);
                uint8_t g = ((pixel >> 5) & 0x1F);  g = (g << 3) | (g >> 2);
                uint8_t b = (pixel & 0x1F);         b = (b << 3) | (b >> 2);
                dstLine[x * 4 + 0] = r;
                dstLine[x * 4 + 1] = g;
                dstLine[x * 4 + 2] = b;
                dstLine[x * 4 + 3] = 0xFF;
            }
        }
    }
}

static void cb_input_poll(void) {}

static int16_t cb_input_state(unsigned port, unsigned device, unsigned index, unsigned id) {
    if (port != 0) return 0;
    const uint32_t keymask = sKeyMask.load();

    if (device == RETRO_DEVICE_JOYPAD) {
        switch (id) {
            case RETRO_DEVICE_ID_JOYPAD_A:      return (keymask & (1 << 0)) ? 1 : 0;
            case RETRO_DEVICE_ID_JOYPAD_B:      return (keymask & (1 << 1)) ? 1 : 0;
            case RETRO_DEVICE_ID_JOYPAD_SELECT: return (keymask & (1 << 2)) ? 1 : 0;
            case RETRO_DEVICE_ID_JOYPAD_START:  return (keymask & (1 << 3)) ? 1 : 0;
            case RETRO_DEVICE_ID_JOYPAD_RIGHT:  return (keymask & (1 << 4)) ? 1 : 0;
            case RETRO_DEVICE_ID_JOYPAD_LEFT:   return (keymask & (1 << 5)) ? 1 : 0;
            case RETRO_DEVICE_ID_JOYPAD_UP:     return (keymask & (1 << 6)) ? 1 : 0;
            case RETRO_DEVICE_ID_JOYPAD_DOWN:   return (keymask & (1 << 7)) ? 1 : 0;
            case RETRO_DEVICE_ID_JOYPAD_R:      return (keymask & (1 << 8)) ? 1 : 0;
            case RETRO_DEVICE_ID_JOYPAD_L:      return (keymask & (1 << 9)) ? 1 : 0;
            case RETRO_DEVICE_ID_JOYPAD_X:      return (keymask & (1 << 10)) ? 1 : 0;
            case RETRO_DEVICE_ID_JOYPAD_Y:      return (keymask & (1 << 11)) ? 1 : 0;
            default: return 0;
        }
    }
    if (device == RETRO_DEVICE_POINTER) {
        if (id == RETRO_DEVICE_ID_POINTER_PRESSED) {
            bool isDown = sTouchDown.load(std::memory_order_acquire);
            if (isDown) {
                sTouchHasBeenPolled.store(true, std::memory_order_release);
                return 1;
            }
            // Rapid tap latch: if a touch down and release occurred before this frame polled,
            // report pressed for this single frame so the quick tap is not lost.
            if (!sTouchHasBeenPolled.exchange(true, std::memory_order_acq_rel)) {
                return 1;
            }
            return 0;
        }
        if (id == RETRO_DEVICE_ID_POINTER_X) {
            int tx = sTouchX.load(std::memory_order_relaxed);
            if (tx < 0) tx = 0;
            if (tx > 255) tx = 255;
            // Libretro pointer X across 256-width viewport (-32768 to 32767).
            // melonDS formula: ds_x = ((raw_x + 32768) * 256) >> 16
            return (int16_t)round(((tx + 0.5f) / 256.0f * 65536.0f) - 32768.0f);
        }
        if (id == RETRO_DEVICE_ID_POINTER_Y) {
            int ty = sTouchY.load(std::memory_order_relaxed);
            if (ty < 0) ty = 0;
            if (ty > 191) ty = 191;
            // Libretro pointer Y across melonDS's stacked 256x384 canvas:
            // Top screen: lines 0..191 (Libretro Y: -32768..0)
            // Bottom screen: lines 192..383 (Libretro Y: 0..32767)
            // melonDS formula: total_y = ((raw_y + 32768) * 384) >> 16; ds_y = total_y - 192
            return (int16_t)round(((192.0f + ty + 0.5f) / 384.0f * 65536.0f) - 32768.0f);
        }
    }
    return 0;
}

// Directly presents frame to Android SurfaceTexture via ANativeWindow
static void presentFrameToWindows() {
    std::lock_guard<std::mutex> lock(sWindowMutex);

    if (sActivePlatform == 0) {
        // GBA: Single 240x160 window
        if (sWindowTop != nullptr && sCurrentWidth == 240 && sCurrentHeight == 160) {
            ANativeWindow_Buffer buffer;
            if (ANativeWindow_lock(sWindowTop, &buffer, nullptr) == 0) {
                uint8_t* dst = (uint8_t*)buffer.bits;
                const uint8_t* src = sRgbaBuffer.data();
                for (int y = 0; y < 160; ++y) {
                    memcpy(dst + y * buffer.stride * 4, src + y * 240 * 4, 240 * 4);
                }
                ANativeWindow_unlockAndPost(sWindowTop);
            }
        }
    } else {
        // NDS: melonDS outputs stacked 256x384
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
                const uint8_t* src = sRgbaBuffer.data() + (192 * 256 * 4);
                for (int y = 0; y < 192; ++y) {
                    memcpy(dst + y * bufferBottom.stride * 4, src + y * 256 * 4, 256 * 4);
                }
                ANativeWindow_unlockAndPost(sWindowBottom);
            }
        }
    }
}

// Background thread running retro_run() continuously at ~60 FPS
static void emulationLoop() {
    LOGI("Emulation thread started (Platform=%d)", sActivePlatform);
    auto lastDirtySync = std::chrono::steady_clock::now();

    while (sEmulationRunning.load()) {
        auto frameStart = std::chrono::steady_clock::now();

        if (sEmulationPaused.load()) {
            std::this_thread::sleep_for(std::chrono::milliseconds(50));
            continue;
        }

        {
            std::lock_guard<std::mutex> lock(sCoreMutex);
            if (sCoreRun != nullptr && sGameLoaded) {
                sCoreRun();
                presentFrameToWindows();

                // Zero-stutter dirty SRAM sync every 3s so force-stop loses <= 3s of saves
                auto now = std::chrono::steady_clock::now();
                auto sinceSyncMs = std::chrono::duration_cast<std::chrono::milliseconds>(now - lastDirtySync).count();
                if (sinceSyncMs >= 3000 && !sActiveSlotSavPath.empty()) {
                    flushActiveBatterySaveLocked(sActiveSlotSavPath, true);
                    lastDirtySync = now;
                }
            }
        }

        // Target: ~60 FPS (~16666 microseconds), adjusted by fast-forward multiplier
        double speed = sFastForward.load();
        if (speed < 0.5) speed = 1.0;
        int targetMicroseconds = (int)(16666.0 / speed);

        auto frameEnd = std::chrono::steady_clock::now();
        auto elapsed = std::chrono::duration_cast<std::chrono::microseconds>(frameEnd - frameStart).count();

        if (elapsed < targetMicroseconds) {
            std::this_thread::sleep_for(std::chrono::microseconds(targetMicroseconds - elapsed));
        }
    }

    LOGI("Emulation thread stopped");
}

static void stopEmulationThread() {
    if (sEmulationRunning.load()) {
        sEmulationRunning.store(false);
        if (sEmuThread.joinable()) {
            sEmuThread.join();
        }
    }
}

static void unloadCurrentCore() {
    stopEmulationThread();
    shutdownAudioEngine();

    std::lock_guard<std::mutex> lock(sCoreMutex);
    if (sCoreHandle != nullptr) {
        if (sGameLoaded) {
            // 1. Capture battery save before unload
            if (!sActiveSlotSavPath.empty()) {
                flushActiveBatterySaveLocked(sActiveSlotSavPath, false);
            }
            if (sCoreUnloadGame) {
                sCoreUnloadGame();
            }
            // 2. Capture any final SRAM written by core during retro_unload_game (e.g. melonDS)
            if (sActivePlatform == 1 && !sActiveSlotSavPath.empty()) {
                flushActiveBatterySaveLocked(sActiveSlotSavPath, false);
            }
            sGameLoaded = false;
        }
        if (sCoreDeinit) {
            sCoreDeinit();
        }
        dlclose(sCoreHandle);
        sCoreHandle = nullptr;
    }
    sCoreInit = nullptr;
    sCoreDeinit = nullptr;
    sCoreGetSystemInfo = nullptr;
    sCoreSetEnvironment = nullptr;
    sCoreSetVideoRefresh = nullptr;
    sCoreSetAudioSample = nullptr;
    sCoreSetAudioSampleBatch = nullptr;
    sCoreSetInputPoll = nullptr;
    sCoreSetInputState = nullptr;
    sCoreLoadGame = nullptr;
    sCoreUnloadGame = nullptr;
    sCoreRun = nullptr;
    sCoreGetMemoryData = nullptr;
    sCoreGetMemorySize = nullptr;
    sCoreSerializeSize = nullptr;
    sCoreSerialize = nullptr;
    sCoreUnserialize = nullptr;

    // Clean up any core scratch saves (NDS .sav / GBA .srm) inside ephemeral sSaveDir
    if (!sSaveDir.empty()) {
        DIR* dir = opendir(sSaveDir.c_str());
        if (dir) {
            struct dirent* entry;
            while ((entry = readdir(dir)) != nullptr) {
                std::string name(entry->d_name);
                if (name == "." || name == "..") continue;
                if (name.rfind(".sav") != std::string::npos ||
                    name.rfind(".srm") != std::string::npos) {
                    std::string full = sSaveDir + "/" + name;
                    remove(full.c_str());
                }
            }
            closedir(dir);
        }
    }

    // Force-free native vector heap capacities to prevent memory retention after exit
    std::vector<uint8_t>().swap(sRomBuffer);
    std::vector<uint8_t>().swap(sRgbaBuffer);
    sCurrentWidth = 0;
    sCurrentHeight = 0;
    sActiveRomPath.clear();
    sActiveSlotSavPath.clear();
    sSaveDir.clear();
    sHasSyncedSramHash = false;
    sLastSyncedSramHash = 0;
    sLastMelonSavMtimeNs = 0;
    sLastMelonSavSize = 0;
}

static bool readSaveSourceBytes(const std::string& sourcePath, std::vector<uint8_t>& outBytes) {
    if (sourcePath.empty()) return false;
    if (isSafSaveRef(sourcePath)) {
        if (!callKotlinReadSafSave(sourcePath, outBytes)) {
            return false;
        }
    } else {
        std::ifstream in(sourcePath, std::ios::binary | std::ios::ate);
        if (!in.is_open()) return false;
        std::streamsize fileLen = in.tellg();
        if (fileLen <= 0) return false;
        in.seekg(0, std::ios::beg);
        outBytes.resize((size_t)fileLen);
        if (!in.read(reinterpret_cast<char*>(outBytes.data()), fileLen)) {
            outBytes.clear();
            return false;
        }
    }
    if (sActivePlatform == 1 && !outBytes.empty()) {
        stripOptionalDesmumeFooter(outBytes);
    }
    return !outBytes.empty();
}

static jboolean loadRomInternal(
    const std::string& romPathOrVirtual,
    int romFd,
    const std::string& savPathStr) {

    if (sCoreHandle == nullptr || !sCoreLoadGame) {
        if (romFd >= 0) close(romFd);
        return JNI_FALSE;
    }

    sActiveRomPath = romPathOrVirtual;
    sActiveSlotSavPath = savPathStr;
    sHasSyncedSramHash = false;
    sLastSyncedSramHash = 0;
    sLastMelonSavMtimeNs = 0;
    sLastMelonSavSize = 0;
    sLastSaveError.clear();

    // Keep sSaveDir consistent with nativeInit's GET_SAVE_DIRECTORY (already cached by retro_init).
    // Clean any stale temp/core scratch files left inside sSaveDir from an interrupted run.
    if (sSaveDir.empty() && !savPathStr.empty()) {
        sSaveDir = deriveIsolatedSaveDir(savPathStr, sEphemeralCoreSaveRoot);
    }
    if (!isSafSaveRef(savPathStr) && !savPathStr.empty()) {
        cleanupInterruptedTemps(getParentDir(savPathStr));
    }
    if (!sSaveDir.empty()) {
        cleanupInterruptedTemps(sSaveDir);
        DIR* scratch = opendir(sSaveDir.c_str());
        if (scratch) {
            struct dirent* entry;
            while ((entry = readdir(scratch)) != nullptr) {
                std::string fname(entry->d_name);
                if (fname == "." || fname == "..") continue;
                if (fname.size() >= 4 &&
                    (fname.compare(fname.size() - 4, 4, ".sav") == 0 ||
                     fname.compare(fname.size() - 4, 4, ".srm") == 0)) {
                    std::string stale = sSaveDir + "/" + fname;
                    remove(stale.c_str());
                }
            }
            closedir(scratch);
        }
    }

    bool needFullPath = false;
    if (sCoreGetSystemInfo) {
        struct retro_system_info sysInfo = {};
        sCoreGetSystemInfo(&sysInfo);
        needFullPath = sysInfo.need_fullpath;
    }

    size_t romSize = 0;
    if (romFd >= 0) {
        struct stat st;
        if (fstat(romFd, &st) != 0 || st.st_size <= 0) {
            LOGE("Invalid ROM file descriptor size.");
            close(romFd);
            return JNI_FALSE;
        }
        romSize = (size_t)st.st_size;
        sRomBuffer.resize(romSize);
        size_t totalRead = 0;
        while (totalRead < romSize) {
            ssize_t r = read(romFd, sRomBuffer.data() + totalRead, romSize - totalRead);
            if (r < 0) {
                if (errno == EINTR) continue;
                LOGE("Failed reading ROM from descriptor: %s", strerror(errno));
                std::vector<uint8_t>().swap(sRomBuffer);
                close(romFd);
                return JNI_FALSE;
            }
            if (r == 0) break;
            totalRead += (size_t)r;
        }
        close(romFd);
        romFd = -1;
        if (totalRead != romSize) {
            LOGE("Incomplete ROM read from descriptor (%zu != %zu)", totalRead, romSize);
            std::vector<uint8_t>().swap(sRomBuffer);
            return JNI_FALSE;
        }
        needFullPath = false;
    } else if (!needFullPath) {
        std::ifstream file(romPathOrVirtual, std::ios::binary | std::ios::ate);
        if (!file.is_open()) {
            LOGE("Could not open ROM file at: %s", romPathOrVirtual.c_str());
            return JNI_FALSE;
        }
        romSize = (size_t)file.tellg();
        file.seekg(0, std::ios::beg);
        sRomBuffer.resize(romSize);
        if (!file.read(reinterpret_cast<char*>(sRomBuffer.data()), romSize)) {
            LOGE("Failed to read ROM bytes from: %s", romPathOrVirtual.c_str());
            std::vector<uint8_t>().swap(sRomBuffer);
            return JNI_FALSE;
        }
    }

    // For melonDS (Nintendo DS): stage active instance save into isolated scratch dir BEFORE retro_load_game
    if (sActivePlatform == 1) {
        std::string melonSav = getMelonSavePath(romPathOrVirtual);
        if (!melonSav.empty()) {
            std::vector<uint8_t> stagedSave;
            if (readSaveSourceBytes(savPathStr, stagedSave)) {
                if (writeBytesAtomically(melonSav, stagedSave.data(), stagedSave.size())) {
                    struct stat st;
                    if (stat(melonSav.c_str(), &st) == 0) {
                        sLastMelonSavMtimeNs = (long long)st.st_mtim.tv_sec * 1000000000LL + (long long)st.st_mtim.tv_nsec;
                        sLastMelonSavSize = st.st_size;
                    }
                    LOGI("[Oarfish Save] Staged NDS save (%zu bytes) -> %s", stagedSave.size(), melonSav.c_str());
                } else {
                    LOGE("[Oarfish Save] Failed staging NDS save -> %s: %s", melonSav.c_str(), sLastSaveError.c_str());
                }
            } else {
                remove(melonSav.c_str());
                LOGI("[Oarfish Save] Fresh NDS instance: ensured clean scratch at %s", melonSav.c_str());
            }
        }
    }

    struct retro_game_info game;
    game.path = romPathOrVirtual.c_str();
    game.data = needFullPath ? nullptr : sRomBuffer.data();
    game.size = romSize;
    game.meta = nullptr;

    sGameLoaded = sCoreLoadGame(&game);
    LOGI("retro_load_game result: %d for ROM: %s (%zu bytes, need_fullpath=%d)",
         sGameLoaded, romPathOrVirtual.c_str(), romSize, needFullPath ? 1 : 0);

    // Release temporary host ROM buffer capacity immediately; core owns its internal memory copy.
    std::vector<uint8_t>().swap(sRomBuffer);

    if (sActivePlatform == 0) {
        sCurrentWidth = 240;
        sCurrentHeight = 160;
    } else {
        sCurrentWidth = 256;
        sCurrentHeight = 384;
    }
    sRgbaBuffer.resize(sCurrentWidth * sCurrentHeight * 4, 0);

    // Initialize native audio output pipeline (32,768 Hz stereo 16-bit PCM)
    if (sGameLoaded) {
        initAudioEngine(32768);
    }

    return sGameLoaded ? JNI_TRUE : JNI_FALSE;
}

extern "C" {

JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM* vm, void* reserved) {
    sJavaVm = vm;
    JNIEnv* env = nullptr;
    if (vm->GetEnv(reinterpret_cast<void**>(&env), JNI_VERSION_1_6) == JNI_OK && env != nullptr) {
        jclass local = env->FindClass("com/example/pokemon/EmulatorBridge");
        if (local != nullptr) {
            sBridgeClassGlobalRef = reinterpret_cast<jclass>(env->NewGlobalRef(local));
            env->DeleteLocalRef(local);
        }
    }
    return JNI_VERSION_1_6;
}

JNIEXPORT jboolean JNICALL
Java_com_example_pokemon_EmulatorBridge_nativeInit(
    JNIEnv* env, jclass clazz, jint platform, jstring nativeLibDir, jstring biosDir, jstring saveDir, jboolean directBoot) {

    if (sJavaVm == nullptr) {
        env->GetJavaVM(&sJavaVm);
    }
    if (sBridgeClassGlobalRef == nullptr && clazz != nullptr) {
        sBridgeClassGlobalRef = reinterpret_cast<jclass>(env->NewGlobalRef(clazz));
    }

    unloadCurrentCore();

    sActivePlatform = platform;
    sDirectBoot = (directBoot == JNI_TRUE);

    const char* libDirChars = env->GetStringUTFChars(nativeLibDir, nullptr);
    std::string libDir(libDirChars ? libDirChars : "");
    env->ReleaseStringUTFChars(nativeLibDir, libDirChars);

    const char* biosDirChars = env->GetStringUTFChars(biosDir, nullptr);
    sSystemDir = biosDirChars ? biosDirChars : "";
    env->ReleaseStringUTFChars(biosDir, biosDirChars);

    const char* saveDirChars = saveDir ? env->GetStringUTFChars(saveDir, nullptr) : nullptr;
    sSaveDir = (saveDirChars && strlen(saveDirChars) > 0) ? saveDirChars : sSystemDir;
    if (saveDirChars) env->ReleaseStringUTFChars(saveDir, saveDirChars);
    sEphemeralCoreSaveRoot = sSaveDir;
    if (!sSaveDir.empty()) {
        ensureDirRecursive(sSaveDir);
    }

    // For melonDS (Nintendo DS): ensure valid clean DS Lite firmware exists in bios directory
    // with valid Wi-Fi calibration table and CRCs before core initialization
    if (platform == 1 && !sSystemDir.empty()) {
        ensureCleanFirmwareBinary(sSystemDir);
    }

    std::string coreBaseName = (platform == 0) ? "mgba_libretro_android.so" : "melonds_libretro_android.so";
    std::vector<std::string> searchPaths = {
        libDir + "/lib" + coreBaseName,
        libDir + "/" + coreBaseName,
        "lib" + coreBaseName,
        coreBaseName
    };

    for (const auto& path : searchPaths) {
        sCoreHandle = dlopen(path.c_str(), RTLD_NOW);
        if (sCoreHandle != nullptr) {
            LOGI("Loaded libretro core: %s", path.c_str());
            break;
        }
    }

    if (sCoreHandle == nullptr) {
        LOGE("Failed to dlopen core %s: %s", coreBaseName.c_str(), dlerror());
        return JNI_FALSE;
    }

    sCoreInit = (retro_init_t)dlsym(sCoreHandle, "retro_init");
    sCoreDeinit = (retro_deinit_t)dlsym(sCoreHandle, "retro_deinit");
    sCoreGetSystemInfo = (retro_get_system_info_t)dlsym(sCoreHandle, "retro_get_system_info");
    sCoreSetEnvironment = (retro_set_environment_t)dlsym(sCoreHandle, "retro_set_environment");
    sCoreSetVideoRefresh = (retro_set_video_refresh_t)dlsym(sCoreHandle, "retro_set_video_refresh");
    sCoreSetAudioSample = (retro_set_audio_sample_t)dlsym(sCoreHandle, "retro_set_audio_sample");
    sCoreSetAudioSampleBatch = (retro_set_audio_sample_batch_t)dlsym(sCoreHandle, "retro_set_audio_sample_batch");
    sCoreSetInputPoll = (retro_set_input_poll_t)dlsym(sCoreHandle, "retro_set_input_poll");
    sCoreSetInputState = (retro_set_input_state_t)dlsym(sCoreHandle, "retro_set_input_state");
    sCoreLoadGame = (retro_load_game_t)dlsym(sCoreHandle, "retro_load_game");
    sCoreUnloadGame = (retro_unload_game_t)dlsym(sCoreHandle, "retro_unload_game");
    sCoreRun = (retro_run_t)dlsym(sCoreHandle, "retro_run");
    sCoreGetMemoryData = (retro_get_memory_data_t)dlsym(sCoreHandle, "retro_get_memory_data");
    sCoreGetMemorySize = (retro_get_memory_size_t)dlsym(sCoreHandle, "retro_get_memory_size");
    sCoreSerializeSize = (retro_serialize_size_t)dlsym(sCoreHandle, "retro_serialize_size");
    sCoreSerialize = (retro_serialize_t)dlsym(sCoreHandle, "retro_serialize");
    sCoreUnserialize = (retro_unserialize_t)dlsym(sCoreHandle, "retro_unserialize");

    if (!sCoreInit || !sCoreSetEnvironment || !sCoreSetVideoRefresh || !sCoreRun || !sCoreLoadGame) {
        LOGE("Required libretro symbols missing.");
        unloadCurrentCore();
        return JNI_FALSE;
    }

    sCoreSetEnvironment(cb_environment);
    sCoreSetVideoRefresh(cb_video_refresh);
    sCoreSetAudioSample(cb_audio_sample);
    sCoreSetAudioSampleBatch(cb_audio_sample_batch);
    sCoreSetInputPoll(cb_input_poll);
    sCoreSetInputState(cb_input_state);
    sCoreInit();

    LOGI("melonDS/mGBA core initialized successfully (directBoot=%d, systemDir=%s)",
         sDirectBoot, sSystemDir.c_str());
    return JNI_TRUE;
}

JNIEXPORT jboolean JNICALL
Java_com_example_pokemon_EmulatorBridge_nativeLoadRom(
    JNIEnv* env, jclass clazz, jstring romPath, jstring savPath) {
    const char* pathStr = env->GetStringUTFChars(romPath, nullptr);
    std::string path(pathStr ? pathStr : "");
    env->ReleaseStringUTFChars(romPath, pathStr);

    const char* savStr = savPath ? env->GetStringUTFChars(savPath, nullptr) : nullptr;
    std::string savPathStr(savStr ? savStr : "");
    if (savStr) env->ReleaseStringUTFChars(savPath, savStr);

    return loadRomInternal(path, -1, savPathStr);
}

JNIEXPORT jboolean JNICALL
Java_com_example_pokemon_EmulatorBridge_nativeLoadRomFromFd(
    JNIEnv* env, jclass clazz, jint fd, jstring romVirtualPath, jstring savPath) {
    const char* pathStr = romVirtualPath ? env->GetStringUTFChars(romVirtualPath, nullptr) : nullptr;
    std::string virtualPath(pathStr ? pathStr : "game.rom");
    if (pathStr) env->ReleaseStringUTFChars(romVirtualPath, pathStr);

    const char* savStr = savPath ? env->GetStringUTFChars(savPath, nullptr) : nullptr;
    std::string savPathStr(savStr ? savStr : "");
    if (savStr) env->ReleaseStringUTFChars(savPath, savStr);

    return loadRomInternal(virtualPath, (int)fd, savPathStr);
}

JNIEXPORT void JNICALL
Java_com_example_pokemon_EmulatorBridge_nativeSetSurface(
    JNIEnv* env, jclass clazz, jint screenIndex, jobject surface, jint width, jint height) {

    std::lock_guard<std::mutex> lock(sWindowMutex);

    if (screenIndex == 0) {
        if (sWindowTop != nullptr) {
            ANativeWindow_release(sWindowTop);
            sWindowTop = nullptr;
        }
        if (surface != nullptr) {
            sWindowTop = ANativeWindow_fromSurface(env, surface);
            if (sWindowTop != nullptr) {
                ANativeWindow_setBuffersGeometry(sWindowTop, width, height, WINDOW_FORMAT_RGBA_8888);
                LOGI("Attached Native Window Top (%dx%d)", width, height);
            }
        }
    } else if (screenIndex == 1) {
        if (sWindowBottom != nullptr) {
            ANativeWindow_release(sWindowBottom);
            sWindowBottom = nullptr;
        }
        if (surface != nullptr) {
            sWindowBottom = ANativeWindow_fromSurface(env, surface);
            if (sWindowBottom != nullptr) {
                ANativeWindow_setBuffersGeometry(sWindowBottom, width, height, WINDOW_FORMAT_RGBA_8888);
                LOGI("Attached Native Window Bottom (%dx%d)", width, height);
            }
        }
    }
}

JNIEXPORT jboolean JNICALL
Java_com_example_pokemon_EmulatorBridge_nativeStartEmulation(JNIEnv* env, jclass clazz) {
    if (!sGameLoaded || sEmulationRunning.load()) return JNI_FALSE;

    sEmulationRunning.store(true);
    sEmulationPaused.store(false);
    sEmuThread = std::thread(emulationLoop);
    return JNI_TRUE;
}

JNIEXPORT void JNICALL
Java_com_example_pokemon_EmulatorBridge_nativePauseEmulation(JNIEnv* env, jclass clazz) {
    sEmulationPaused.store(true);
    pauseAudioEngine();
}

JNIEXPORT void JNICALL
Java_com_example_pokemon_EmulatorBridge_nativeResumeEmulation(JNIEnv* env, jclass clazz) {
    sEmulationPaused.store(false);
    resumeAudioEngine();
}

JNIEXPORT void JNICALL
Java_com_example_pokemon_EmulatorBridge_nativeStopEmulation(JNIEnv* env, jclass clazz) {
    stopEmulationThread();
    pauseAudioEngine();
}

JNIEXPORT void JNICALL
Java_com_example_pokemon_EmulatorBridge_nativeSetMute(JNIEnv* env, jclass clazz, jboolean isMuted) {
    sAudioMuted.store(isMuted == JNI_TRUE);
    LOGI("[OpenSL Audio] Audio mute state set to: %d", isMuted == JNI_TRUE);
}

JNIEXPORT void JNICALL
Java_com_example_pokemon_EmulatorBridge_nativeSetVolume(JNIEnv* env, jclass clazz, jdouble volume) {
    float vol = (float)volume;
    if (vol < 0.0f) vol = 0.0f;
    if (vol > 1.0f) vol = 1.0f;
    sAudioVolume.store(vol);
    LOGI("[OpenSL Audio] Audio volume set to: %.2f", vol);
}

JNIEXPORT jboolean JNICALL
Java_com_example_pokemon_EmulatorBridge_nativeSaveState(JNIEnv* env, jclass clazz, jstring statePath) {
    std::lock_guard<std::mutex> lock(sCoreMutex);
    if (sCoreHandle == nullptr || !sCoreSerializeSize || !sCoreSerialize || !sGameLoaded) {
        LOGE("[PokéVault State] nativeSaveState failed: core not ready or symbols missing");
        return JNI_FALSE;
    }

    const char* pathStr = env->GetStringUTFChars(statePath, nullptr);
    std::string path(pathStr ? pathStr : "");
    env->ReleaseStringUTFChars(statePath, pathStr);

    if (path.empty()) return JNI_FALSE;

    size_t stateSize = sCoreSerializeSize();
    if (stateSize == 0) {
        LOGE("[PokéVault State] Core reports serialize size = 0");
        return JNI_FALSE;
    }

    std::vector<uint8_t> stateBuffer(stateSize);
    bool serialized = sCoreSerialize(stateBuffer.data(), stateSize);
    if (!serialized) {
        LOGE("[PokéVault State] retro_serialize returned false");
        return JNI_FALSE;
    }

    // Write file with header: Magic "PVSS", uint32_t platform, uint32_t stateSize, then payload
    std::string tempPath = path + ".tmp";
    std::ofstream out(tempPath, std::ios::binary | std::ios::trunc);
    if (!out.is_open()) {
        LOGE("[PokéVault State] Could not open temp file for writing: %s", tempPath.c_str());
        return JNI_FALSE;
    }

    const char magic[4] = {'P', 'V', 'S', 'S'};
    uint32_t platform = (uint32_t)sActivePlatform;
    uint32_t size32 = (uint32_t)stateSize;

    out.write(magic, 4);
    out.write(reinterpret_cast<const char*>(&platform), sizeof(platform));
    out.write(reinterpret_cast<const char*>(&size32), sizeof(size32));
    out.write(reinterpret_cast<const char*>(stateBuffer.data()), stateSize);
    out.flush();
    out.close();

    // Atomic rename
    if (rename(tempPath.c_str(), path.c_str()) != 0) {
        LOGE("[PokéVault State] Failed to rename temp state file %s -> %s", tempPath.c_str(), path.c_str());
        return JNI_FALSE;
    }

    LOGI("[PokéVault State] Successfully saved state (%zu bytes, platform=%u) to %s",
         stateSize, platform, path.c_str());
    return JNI_TRUE;
}

JNIEXPORT jboolean JNICALL
Java_com_example_pokemon_EmulatorBridge_nativeLoadState(JNIEnv* env, jclass clazz, jstring statePath) {
    std::lock_guard<std::mutex> lock(sCoreMutex);
    if (sCoreHandle == nullptr || !sCoreUnserialize || !sGameLoaded) {
        LOGE("[PokéVault State] nativeLoadState failed: core not ready or symbols missing");
        return JNI_FALSE;
    }

    const char* pathStr = env->GetStringUTFChars(statePath, nullptr);
    std::string path(pathStr ? pathStr : "");
    env->ReleaseStringUTFChars(statePath, pathStr);

    if (path.empty()) return JNI_FALSE;

    std::ifstream in(path, std::ios::binary | std::ios::ate);
    if (!in.is_open()) {
        LOGE("[PokéVault State] Could not open state file for reading: %s", path.c_str());
        return JNI_FALSE;
    }

    size_t fileSize = in.tellg();
    constexpr size_t HEADER_SIZE = 4 + sizeof(uint32_t) + sizeof(uint32_t); // 12 bytes
    if (fileSize <= HEADER_SIZE) {
        LOGE("[PokéVault State] State file too small (%zu bytes)", fileSize);
        return JNI_FALSE;
    }

    in.seekg(0, std::ios::beg);
    char magic[4];
    uint32_t filePlatform = 0;
    uint32_t storedSize = 0;

    in.read(magic, 4);
    in.read(reinterpret_cast<char*>(&filePlatform), sizeof(filePlatform));
    in.read(reinterpret_cast<char*>(&storedSize), sizeof(storedSize));

    if (memcmp(magic, "PVSS", 4) != 0) {
        LOGE("[PokéVault State] Invalid state magic in %s", path.c_str());
        return JNI_FALSE;
    }

    if (filePlatform != (uint32_t)sActivePlatform) {
        LOGE("[PokéVault State] State platform mismatch: file has %u, current active is %d",
             filePlatform, sActivePlatform);
        return JNI_FALSE;
    }

    if (fileSize != HEADER_SIZE + storedSize) {
        LOGE("[PokéVault State] File size (%zu) does not match header payload (%zu + %u)",
             fileSize, HEADER_SIZE, storedSize);
        return JNI_FALSE;
    }

    std::vector<uint8_t> stateBuffer(storedSize);
    in.read(reinterpret_cast<char*>(stateBuffer.data()), storedSize);
    in.close();

    bool ok = sCoreUnserialize(stateBuffer.data(), storedSize);
    if (!ok) {
        LOGE("[PokéVault State] retro_unserialize returned false");
        return JNI_FALSE;
    }

    LOGI("[PokéVault State] Successfully loaded state (%u bytes) from %s", storedSize, path.c_str());
    return JNI_TRUE;
}

JNIEXPORT jbyteArray JNICALL
Java_com_example_pokemon_EmulatorBridge_nativeRunFrame(JNIEnv* env, jclass clazz) {
    std::lock_guard<std::mutex> lock(sCoreMutex);
    if (sCoreHandle == nullptr || !sCoreRun || !sGameLoaded) return nullptr;

    sCoreRun();
    presentFrameToWindows();

    size_t totalBytes = sCurrentWidth * sCurrentHeight * 4;
    if (totalBytes == 0 || sRgbaBuffer.size() < totalBytes) return nullptr;

    jbyteArray result = env->NewByteArray(totalBytes);
    env->SetByteArrayRegion(result, 0, totalBytes, (const jbyte*)sRgbaBuffer.data());
    return result;
}

JNIEXPORT jint JNICALL
Java_com_example_pokemon_EmulatorBridge_nativeGetFrameWidth(JNIEnv* env, jclass clazz) {
    return (jint)sCurrentWidth;
}

JNIEXPORT jint JNICALL
Java_com_example_pokemon_EmulatorBridge_nativeGetFrameHeight(JNIEnv* env, jclass clazz) {
    return (jint)sCurrentHeight;
}

JNIEXPORT void JNICALL
Java_com_example_pokemon_EmulatorBridge_nativeSetKeys(JNIEnv* env, jclass clazz, jint keymask) {
    sKeyMask.store((uint32_t)keymask);
}

JNIEXPORT void JNICALL
Java_com_example_pokemon_EmulatorBridge_nativeSetTouch(JNIEnv* env, jclass clazz, jint x, jint y, jboolean isTouching) {
    if (x < 0) x = 0;
    if (x > 255) x = 255;
    if (y < 0) y = 0;
    if (y > 191) y = 191;

    sTouchX.store(x, std::memory_order_relaxed);
    sTouchY.store(y, std::memory_order_relaxed);
    if (isTouching == JNI_TRUE) {
        sTouchDown.store(true, std::memory_order_release);
        sTouchHasBeenPolled.store(false, std::memory_order_release);
    } else {
        sTouchDown.store(false, std::memory_order_release);
    }
}

JNIEXPORT void JNICALL
Java_com_example_pokemon_EmulatorBridge_nativeSetFastForward(JNIEnv* env, jclass clazz, jdouble multiplier) {
    sFastForward.store(multiplier);
}

JNIEXPORT jboolean JNICALL
Java_com_example_pokemon_EmulatorBridge_nativeSaveBattery(JNIEnv* env, jclass clazz, jstring savPath) {
    std::lock_guard<std::mutex> lock(sCoreMutex);
    if (sCoreHandle == nullptr) {
        sLastSaveError = "Emulator core handle is null.";
        return JNI_FALSE;
    }

    const char* pathStr = env->GetStringUTFChars(savPath, nullptr);
    std::string targetPath(pathStr ? pathStr : "");
    env->ReleaseStringUTFChars(savPath, pathStr);

    if (targetPath.empty()) {
        sLastSaveError = "Target save path is empty.";
        return JNI_FALSE;
    }

    return flushActiveBatterySaveLocked(targetPath, false) ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jboolean JNICALL
Java_com_example_pokemon_EmulatorBridge_nativeFlushActiveSave(JNIEnv* env, jclass clazz) {
    std::lock_guard<std::mutex> lock(sCoreMutex);
    if (sCoreHandle == nullptr || !sGameLoaded || sActiveSlotSavPath.empty()) {
        return JNI_TRUE;
    }
    return flushActiveBatterySaveLocked(sActiveSlotSavPath, false) ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jstring JNICALL
Java_com_example_pokemon_EmulatorBridge_nativeGetLastSaveError(JNIEnv* env, jclass clazz) {
    std::lock_guard<std::mutex> lock(sCoreMutex);
    return env->NewStringUTF(sLastSaveError.c_str());
}

JNIEXPORT void JNICALL
Java_com_example_pokemon_EmulatorBridge_nativeSetGameMode(JNIEnv* env, jclass clazz, jint gameMode) {
    sGameMode.store((int)gameMode);
}

JNIEXPORT jboolean JNICALL
Java_com_example_pokemon_EmulatorBridge_nativeLoadBattery(JNIEnv* env, jclass clazz, jstring savPath) {
    std::lock_guard<std::mutex> lock(sCoreMutex);
    if (sCoreHandle == nullptr) return JNI_FALSE;

    const char* pathStr = env->GetStringUTFChars(savPath, nullptr);
    std::string sourcePath(pathStr ? pathStr : "");
    env->ReleaseStringUTFChars(savPath, pathStr);

    if (sourcePath.empty()) {
        sLastSaveError = "nativeLoadBattery called with empty sourcePath.";
        return JNI_FALSE;
    }

    std::vector<uint8_t> loadedBytes;
    if (!readSaveSourceBytes(sourcePath, loadedBytes)) {
        if (sLastSaveError.empty()) {
            sLastSaveError = "Could not read battery save bytes from: " + sourcePath;
        }
        LOGE("[Oarfish Save] nativeLoadBattery failed to read %s: %s",
             sourcePath.c_str(), sLastSaveError.c_str());
        return JNI_FALSE;
    }

    // For melonDS (Nintendo DS):
    if (sActivePlatform == 1) {
        std::string melonSav = getMelonSavePath(sActiveRomPath);
        if (!melonSav.empty() && writeBytesAtomically(melonSav, loadedBytes.data(), loadedBytes.size())) {
            struct stat st;
            if (stat(melonSav.c_str(), &st) == 0) {
                sLastMelonSavMtimeNs = (long long)st.st_mtim.tv_sec * 1000000000LL + (long long)st.st_mtim.tv_nsec;
                sLastMelonSavSize = st.st_size;
            }
            sLastSaveError.clear();
            LOGI("[Oarfish Save] nativeLoadBattery (NDS): staged %zu bytes -> %s (from %s)",
                 loadedBytes.size(), melonSav.c_str(), sourcePath.c_str());
            return JNI_TRUE;
        }
        if (sLastSaveError.empty()) {
            sLastSaveError = "Failed staging NDS battery save into core scratch directory.";
        }
        LOGE("[Oarfish Save] nativeLoadBattery (NDS) failed: %s", sLastSaveError.c_str());
        return JNI_FALSE;
    }

    // For mGBA (GBA):
    if (sCoreGetMemoryData && sCoreGetMemorySize) {
        void* sram = sCoreGetMemoryData(RETRO_MEMORY_SAVE_RAM);
        size_t size = sCoreGetMemorySize(RETRO_MEMORY_SAVE_RAM);
        LOGI("[Oarfish Save] nativeLoadBattery (GBA): src=%s srcBytes=%zu coreSramPtr=%p coreSramSize=%zu",
             sourcePath.c_str(), loadedBytes.size(), sram, size);
        if (sram != nullptr && size > 0) {
            size_t toCopy = (loadedBytes.size() < size) ? loadedBytes.size() : size;
            memcpy(sram, loadedBytes.data(), toCopy);
            sLastSyncedSramHash = computeFnv1a64(static_cast<const uint8_t*>(sram), size);
            sHasSyncedSramHash = true;
            sLastSaveError.clear();
            LOGI("[Oarfish Save] Loaded GBA battery save (%zu bytes applied into %zu byte core SRAM)",
                 toCopy, size);
            return JNI_TRUE;
        }
        sLastSaveError = "GBA core SRAM buffer unavailable (size=" + std::to_string(size) + ").";
        LOGE("[Oarfish Save] nativeLoadBattery (GBA) failed: %s", sLastSaveError.c_str());
        return JNI_FALSE;
    }

    sLastSaveError = "Libretro memory callbacks unavailable in loaded core.";
    return JNI_FALSE;
}

JNIEXPORT void JNICALL
Java_com_example_pokemon_EmulatorBridge_nativeDeinit(JNIEnv* env, jclass clazz) {
    unloadCurrentCore();
    {
        std::lock_guard<std::mutex> lock(sWindowMutex);
        if (sWindowTop != nullptr) {
            ANativeWindow_release(sWindowTop);
            sWindowTop = nullptr;
        }
        if (sWindowBottom != nullptr) {
            ANativeWindow_release(sWindowBottom);
            sWindowBottom = nullptr;
        }
    }
}

} // extern "C"
