// SPDX-License-Identifier: GPL-3.0-only
package dev.fervflow.brazonative

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.AccessibilityServiceInfo
import android.util.Log
import android.view.KeyEvent
import android.view.accessibility.AccessibilityEvent

/**
 * Accessibility key filter used on Android builds without the native window
 * keyboard-capture API (Android 16 QPR2/API 36.1+). Filtering is requested only
 * while a locked Brazo session owns the screen, so normal Android keyboard use
 * is unaffected when Brazo is not focused or the lock is off.
 */
class BrazoKeyService : AccessibilityService() {
    @Volatile private var filterEnabled = false

    override fun onServiceConnected() {
        super.onServiceConnected()
        Log.i(KeyCapture.TAG, "accessibility key service connected")
        filterEnabled = false
        KeyCapture.onServiceConnected(this)
    }

    override fun onDestroy() {
        Log.i(KeyCapture.TAG, "accessibility key service destroyed")
        KeyCapture.onServiceDisconnected(this)
        super.onDestroy()
    }

    override fun onInterrupt() {
        Log.w(KeyCapture.TAG, "accessibility key service interrupted")
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {}

    override fun onKeyEvent(event: KeyEvent): Boolean {
        return try {
            KeyCapture.onKeyEvent(event)
        } catch (t: Throwable) {
            Log.e(KeyCapture.TAG, "onKeyEvent failed: ${t.javaClass.simpleName}: ${t.message}")
            false
        }
    }

    /** Request or release the system key-event filter flag. */
    fun setFilterEnabled(enabled: Boolean) {
        if (enabled == filterEnabled) return
        try {
            val info = serviceInfo ?: AccessibilityServiceInfo()
            info.flags = if (enabled) {
                AccessibilityServiceInfo.FLAG_REQUEST_FILTER_KEY_EVENTS
            } else {
                0
            }
            serviceInfo = info
            filterEnabled = enabled
            Log.i(KeyCapture.TAG, "accessibility key filter=${if (enabled) "on" else "off"}")
        } catch (t: Throwable) {
            Log.w(KeyCapture.TAG, "failed to update key filter: ${t.javaClass.simpleName}: ${t.message}")
        }
    }
}
