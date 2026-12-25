// SPDX-License-Identifier: GPL-3.0-only
package dev.fervflow.brazonative

import android.os.SystemClock
import android.util.Log
import android.view.KeyEvent
import android.view.Window
import java.lang.ref.WeakReference

/**
 * Routes physical keyboard keys to the guest Wayland seat before Android handles
 * its system shortcuts.
 *
 * On Android 16 QPR2+ (API 36.1) the focused window can capture system shortcuts
 * natively with WindowManager.LayoutParams.setKeyboardCaptureEnabled() and the
 * normal CAPTURE_KEYBOARD permission. On this tablet's Android 16.0 build that
 * API is absent, so an AccessibilityService requests FLAG_REQUEST_FILTER_KEY_EVENTS
 * while a locked session is focused. The service only requests filtering while
 * the capture is actually wanted; otherwise it leaves keys to Android.
 */
object KeyCapture {
    const val TAG = "BrazoKeyCapture"

    @Volatile var locked: Boolean = true
    @Volatile var sessionRunning: Boolean = false
    @Volatile var activityFocused: Boolean = false
    @Volatile var serviceEnabled: Boolean = false

    @Volatile var nativeSupported: Boolean = false
        private set
    @Volatile var captureActive: Boolean = false
        private set

    @Volatile private var service: BrazoKeyService? = null
    @Volatile private var windowRef: WeakReference<Window>? = null
    @Volatile private var lastLoggedState: String? = null

    /** Invoked when the accessibility service connects/disconnects (main thread). */
    @Volatile var serviceStateListener: (() -> Unit)? = null

    private val capturedDown = HashMap<Int, Int>() // Android keyCode -> evdev code
    private val capturedUnmapped = HashSet<Int>()
    private val captureLock = Any()

    fun attachWindow(window: Window?) {
        windowRef = if (window == null) null else WeakReference(window)
        detectNativeSupport()
        refresh()
    }

    fun detachWindow() {
        val win = windowRef?.get()
        windowRef = null
        if (win != null && nativeSupported) {
            applyNativeWindowCapture(win, false)
        }
        refresh()
    }

    fun updateState(
        locked: Boolean,
        sessionRunning: Boolean,
        activityFocused: Boolean,
        serviceEnabled: Boolean,
    ) {
        this.locked = locked
        this.sessionRunning = sessionRunning
        this.activityFocused = activityFocused
        this.serviceEnabled = serviceEnabled
        refresh()
    }

    fun isServiceConnected(): Boolean = service != null

    fun isCaptureReady(): Boolean = nativeSupported || service != null

    fun onServiceConnected(s: BrazoKeyService) {
        service = s
        s.setFilterEnabled(false)
        refresh()
        serviceStateListener?.invoke()
    }

    fun onServiceDisconnected(s: BrazoKeyService) {
        if (service === s) {
            service = null
        }
        releaseCapturedKeys()
        refresh()
        serviceStateListener?.invoke()
    }

    private fun detectNativeSupport() {
        if (nativeSupported) return
        val win = windowRef?.get() ?: return
        nativeSupported = runCatching {
            val cls = win.attributes.javaClass
            cls.getMethod("setKeyboardCaptureEnabled", Boolean::class.javaPrimitiveType)
            cls.getMethod("hasKeyboardCapture")
            true
        }.getOrDefault(false)
        if (nativeSupported) {
            Log.i(TAG, "native window keyboard capture API is available")
        }
    }

    private fun refresh() {
        val wanted = locked && sessionRunning && activityFocused
        val svc = service

        if (nativeSupported) {
            val win = windowRef?.get()
            val ok = if (win != null) applyNativeWindowCapture(win, wanted) else true
            if (win != null && !ok) {
                nativeSupported = false
                Log.w(TAG, "native window capture failed; falling back to accessibility")
                svc?.setFilterEnabled(wanted)
            } else {
                svc?.setFilterEnabled(false)
            }
        } else {
            svc?.setFilterEnabled(wanted)
        }

        val activeNow = wanted && (nativeSupported || svc != null)
        if (captureActive && !activeNow) {
            releaseCapturedKeys()
        }
        captureActive = activeNow

        val state = buildString {
            append("locked=").append(locked)
            append(" session=").append(sessionRunning)
            append(" focused=").append(activityFocused)
            append(" native=").append(nativeSupported)
            append(" serviceEnabled=").append(serviceEnabled)
            append(" serviceConnected=").append(svc != null)
            append(" active=").append(captureActive)
        }
        if (state != lastLoggedState) {
            lastLoggedState = state
            Log.i(TAG, "capture state $state")
        }
    }

    private fun applyNativeWindowCapture(window: Window, enabled: Boolean): Boolean {
        return try {
            val params = window.attributes
            val cls = params.javaClass
            val has = cls.getMethod("hasKeyboardCapture").invoke(params) as Boolean
            if (has == enabled) return true
            cls.getMethod("setKeyboardCaptureEnabled", Boolean::class.javaPrimitiveType)
                .invoke(params, enabled)
            window.attributes = params
            Log.i(TAG, "native keyboard capture=${if (enabled) "on" else "off"}")
            true
        } catch (t: Throwable) {
            Log.w(TAG, "native keyboard capture unavailable: ${t.javaClass.simpleName}: ${t.message}")
            false
        }
    }

    /** Called from BrazoKeyService.onKeyEvent on the main thread. */
    fun onKeyEvent(event: KeyEvent): Boolean {
        if (!captureActive || !locked || !sessionRunning || !activityFocused) return false
        val keyCode = event.keyCode
        if (isAndroidSystemKey(keyCode)) return false

        val action = event.action
        if (action != KeyEvent.ACTION_DOWN && action != KeyEvent.ACTION_UP) {
            // Consume unknown/multiple keyboard events while locked.
            return true
        }

        if (action == KeyEvent.ACTION_DOWN) {
            if (event.repeatCount > 0) {
                // Wayland clients perform key repeat from wl_keyboard.repeat_info.
                val held = synchronized(captureLock) {
                    capturedDown.containsKey(keyCode) || capturedUnmapped.contains(keyCode)
                }
                return held
            }
            val evdev = KeyMap.evdevFromKeyEvent(event, leftAltAsMeta = true)
            synchronized(captureLock) {
                if (evdev == null) {
                    capturedUnmapped.add(keyCode)
                } else {
                    capturedDown[keyCode] = evdev
                }
            }
            if (evdev == null) {
                Log.w(
                    TAG,
                    "unmapped physical key keyCode=$keyCode scanCode=${event.scanCode} " +
                        "unicode=${event.unicodeChar} meta=${event.metaState}",
                )
            } else {
                DisplayServer.nativeKey(evdev, true, event.eventTime)
            }
            return true
        }

        // ACTION_UP: only consume events whose down we consumed, keeping the
        // stream handed to Android well formed if capture toggled mid-press.
        val evdev: Int?
        val wasUnmapped: Boolean
        synchronized(captureLock) {
            evdev = capturedDown.remove(keyCode)
            wasUnmapped = capturedUnmapped.remove(keyCode)
        }
        if (evdev == null && !wasUnmapped) return false
        if (evdev != null) {
            DisplayServer.nativeKey(evdev, false, event.eventTime)
        }
        return true
    }

    private fun releaseCapturedKeys() {
        val codes: List<Int>
        synchronized(captureLock) {
            codes = capturedDown.values.toList()
            capturedDown.clear()
            capturedUnmapped.clear()
        }
        if (codes.isEmpty()) return
        val now = SystemClock.uptimeMillis()
        for (evdev in codes) {
            DisplayServer.nativeKey(evdev, false, now)
        }
    }

    private fun isAndroidSystemKey(keyCode: Int): Boolean = when (keyCode) {
        // Reserved Android navigation / hardware controls stay with Android so
        // the user can always leave the app and adjust volume or brightness.
        KeyEvent.KEYCODE_HOME,
        KeyEvent.KEYCODE_APP_SWITCH,
        KeyEvent.KEYCODE_POWER,
        KeyEvent.KEYCODE_VOLUME_UP,
        KeyEvent.KEYCODE_VOLUME_DOWN,
        KeyEvent.KEYCODE_VOLUME_MUTE,
        KeyEvent.KEYCODE_BRIGHTNESS_UP,
        KeyEvent.KEYCODE_BRIGHTNESS_DOWN,
        KeyEvent.KEYCODE_SLEEP,
        KeyEvent.KEYCODE_WAKEUP -> true
        else -> false
    }
}
