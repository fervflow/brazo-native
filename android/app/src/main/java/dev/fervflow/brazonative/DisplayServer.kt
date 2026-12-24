// SPDX-License-Identifier: GPL-3.0-only
package dev.fervflow.brazonative

import android.view.Surface

/**
 * JNI bridge to libbrazo-display.so (the app-hosted Wayland server).
 * All methods are safe to call from the UI thread; native injects events
 * through an eventfd into the Wayland display thread.
 */
object DisplayServer {
    init {
        System.loadLibrary("brazo-display")
    }

    external fun nativeStart(
        socketPath: String,
        width: Int,
        height: Int,
        refreshHz: Int,
    ): Boolean

    external fun nativeStop()
    external fun nativeAttachSurface(surface: Surface, width: Int, height: Int): Boolean
    external fun nativeDetachSurface()
    external fun nativeResize(width: Int, height: Int)
    /** Change the guest output resolution advertised to Hyprland (rotates with the tablet). */
    fun setOutputSize(width: Int, height: Int) = nativeResize(width, height)
    external fun nativeKey(evdev: Int, pressed: Boolean, timeMs: Long)
    external fun nativeTouchDown(id: Int, x: Float, y: Float, timeMs: Long)
    external fun nativeTouchMove(id: Int, x: Float, y: Float, timeMs: Long)
    external fun nativeTouchUp(id: Int, x: Float, y: Float, timeMs: Long)
    external fun nativeTouchCancel(timeMs: Long)
}
