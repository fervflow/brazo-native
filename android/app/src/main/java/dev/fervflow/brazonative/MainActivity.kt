// SPDX-License-Identifier: GPL-3.0-only
package dev.fervflow.brazonative

import android.app.Activity
import android.os.Bundle
import android.util.Log
import android.view.Gravity
import android.view.ViewGroup
import android.widget.TextView

/**
 * WP0 empty scaffold activity. Proves the debug APK builds, installs and
 * launches on the reference tablet; Gate 1+ work replaces this with the real
 * session UI.
 */
class MainActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val placeholder = TextView(this).apply {
            text = getString(R.string.wp0_placeholder)
            textSize = 20f
            gravity = Gravity.CENTER
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
        }
        setContentView(placeholder)

        Log.i(TAG, "MainActivity created (WP0 empty scaffold), package=$packageName")
    }

    private companion object {
        const val TAG = "BrazoNative"
    }
}
