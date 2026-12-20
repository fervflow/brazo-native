/* SPDX-License-Identifier: GPL-3.0-only
 *
 * Brazo Native host audio bridge (Gate 3).
 *
 * Reads raw S16LE PCM from the guest PulseAudio pipe-sink FIFO
 * ($XDG_RUNTIME_DIR/brazo-audio.fifo) and plays it through Android AAudio.
 * The FIFO is opened non-blocking so stop/shutdown never hangs when the guest
 * has not started or has already exited.
 */
#include <jni.h>
#include <aaudio/AAudio.h>
#include <android/log.h>

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define LOG_TAG "BrazoAudio"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, LOG_TAG, __VA_ARGS__)
#define LOGW(...) __android_log_print(ANDROID_LOG_WARN, LOG_TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, __VA_ARGS__)

static pthread_t g_thread;
static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;
static bool g_running;
static bool g_started;
static char *g_path;
static int g_rate = 48000;
static int g_channels = 2;

static bool sleep_interruptible_us(long us) {
    struct timespec ts = { .tv_sec = us / 1000000, .tv_nsec = (us % 1000000) * 1000 };
    nanosleep(&ts, NULL);
    return __atomic_load_n(&g_running, __ATOMIC_RELAXED);
}

static AAudioStream *open_stream(int rate, int channels) {
    AAudioStreamBuilder *builder = NULL;
    AAudioStream *stream = NULL;
    aaudio_result_t r = AAudio_createStreamBuilder(&builder);
    if (r != AAUDIO_OK || !builder) {
        LOGE("AAudio_createStreamBuilder failed: %s", AAudio_convertResultToText(r));
        return NULL;
    }
    AAudioStreamBuilder_setDirection(builder, AAUDIO_DIRECTION_OUTPUT);
    AAudioStreamBuilder_setPerformanceMode(builder, AAUDIO_PERFORMANCE_MODE_LOW_LATENCY);
    AAudioStreamBuilder_setSharingMode(builder, AAUDIO_SHARING_MODE_SHARED);
    AAudioStreamBuilder_setFormat(builder, AAUDIO_FORMAT_PCM_I16);
    AAudioStreamBuilder_setSampleRate(builder, rate);
    AAudioStreamBuilder_setChannelCount(builder, channels);
    AAudioStreamBuilder_setBufferCapacityInFrames(builder, 4096);
    r = AAudioStreamBuilder_openStream(builder, &stream);
    AAudioStreamBuilder_delete(builder);
    if (r != AAUDIO_OK || !stream) {
        LOGE("AAudio openStream failed: %s", AAudio_convertResultToText(r));
        return NULL;
    }
    r = AAudioStream_requestStart(stream);
    if (r != AAUDIO_OK) {
        LOGE("AAudio requestStart failed: %s", AAudio_convertResultToText(r));
        AAudioStream_close(stream);
        return NULL;
    }
    LOGI("AAudio stream started: %d Hz, %d ch", rate, channels);
    return stream;
}

static void close_stream(AAudioStream *stream) {
    if (!stream) return;
    AAudioStream_requestStop(stream);
    AAudioStream_close(stream);
}

static void *audio_thread(void *arg) {
    (void)arg;
    AAudioStream *stream = NULL;
    int fd = -1;
    uint8_t *buf = NULL;
    const size_t buf_size = 4096;

    buf = malloc(buf_size);
    if (!buf) return NULL;

    while (__atomic_load_n(&g_running, __ATOMIC_RELAXED)) {
        if (fd < 0) {
            fd = open(g_path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
            if (fd < 0) {
                sleep_interruptible_us(100000);
                continue;
            }
            LOGI("opened audio FIFO %s", g_path);
        }
        if (!stream) {
            stream = open_stream(g_rate, g_channels);
            if (!stream) {
                sleep_interruptible_us(250000);
                continue;
            }
        }

        struct pollfd pfd = { .fd = fd, .events = POLLIN };
        int pr = poll(&pfd, 1, 100);
        if (pr < 0) {
            if (errno == EINTR) continue;
            close_stream(stream);
            stream = NULL;
            close(fd);
            fd = -1;
            continue;
        }
        if (pr == 0) continue;
        if (pfd.revents & (POLLERR | POLLNVAL)) {
            close_stream(stream);
            stream = NULL;
            close(fd);
            fd = -1;
            sleep_interruptible_us(50000);
            continue;
        }
        if (!(pfd.revents & POLLIN)) {
            /* POLLHUP with no writer: wait for the next guest session writer. */
            sleep_interruptible_us(50000);
            continue;
        }

        ssize_t n = read(fd, buf, buf_size);
        if (n < 0) {
            if (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) continue;
            close_stream(stream);
            stream = NULL;
            close(fd);
            fd = -1;
            continue;
        }
        if (n == 0) {
            sleep_interruptible_us(50000);
            continue;
        }
        if (n % (2 * g_channels) != 0) {
            n -= n % (2 * g_channels);
            if (n == 0) continue;
        }
        int32_t frames = (int32_t)(n / (2 * g_channels));
        const uint8_t *p = buf;
        while (frames > 0 && __atomic_load_n(&g_running, __ATOMIC_RELAXED)) {
            int32_t written = AAudioStream_write(stream, p, frames, 200000000LL);
            if (written < 0) {
                LOGW("AAudioStream_write error: %s", AAudio_convertResultToText(written));
                close_stream(stream);
                stream = NULL;
                break;
            }
            p += (size_t)written * 2 * (size_t)g_channels;
            frames -= written;
        }
    }

    close_stream(stream);
    if (fd >= 0) close(fd);
    free(buf);
    return NULL;
}

JNIEXPORT jboolean JNICALL
Java_dev_fervflow_brazonative_AudioBridge_nativeStart(
    JNIEnv *env, jclass clazz, jstring path, jint sample_rate, jint channels) {
    (void)clazz;
    pthread_mutex_lock(&g_lock);
    if (g_started) {
        pthread_mutex_unlock(&g_lock);
        return JNI_TRUE;
    }
    const char *utf = (*env)->GetStringUTFChars(env, path, NULL);
    if (!utf) {
        pthread_mutex_unlock(&g_lock);
        return JNI_FALSE;
    }
    g_path = strdup(utf);
    (*env)->ReleaseStringUTFChars(env, path, utf);
    if (!g_path) {
        pthread_mutex_unlock(&g_lock);
        return JNI_FALSE;
    }
    g_rate = sample_rate > 0 ? sample_rate : 48000;
    g_channels = channels > 0 ? channels : 2;
    __atomic_store_n(&g_running, true, __ATOMIC_RELAXED);
    if (pthread_create(&g_thread, NULL, audio_thread, NULL) != 0) {
        free(g_path);
        g_path = NULL;
        __atomic_store_n(&g_running, false, __ATOMIC_RELAXED);
        pthread_mutex_unlock(&g_lock);
        return JNI_FALSE;
    }
    g_started = true;
    pthread_mutex_unlock(&g_lock);
    return JNI_TRUE;
}

JNIEXPORT void JNICALL
Java_dev_fervflow_brazonative_AudioBridge_nativeStop(JNIEnv *env, jclass clazz) {
    (void)env;
    (void)clazz;
    pthread_mutex_lock(&g_lock);
    if (!g_started) {
        pthread_mutex_unlock(&g_lock);
        return;
    }
    __atomic_store_n(&g_running, false, __ATOMIC_RELAXED);
    pthread_mutex_unlock(&g_lock);
    pthread_join(g_thread, NULL);
    pthread_mutex_lock(&g_lock);
    g_started = false;
    free(g_path);
    g_path = NULL;
    pthread_mutex_unlock(&g_lock);
}
