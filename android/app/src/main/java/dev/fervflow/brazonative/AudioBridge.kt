// SPDX-License-Identifier: GPL-3.0-only
package dev.fervflow.brazonative

/**
 * JNI bridge to libbrazo-audio.so: reads the guest PulseAudio pipe-sink FIFO
 * (raw S16LE PCM) and plays it through Android AAudio.
 */
object AudioBridge {
    init {
        System.loadLibrary("brazo-audio")
    }

    external fun nativeStart(fifoPath: String, sampleRate: Int, channels: Int): Boolean
    external fun nativeStop()
}
