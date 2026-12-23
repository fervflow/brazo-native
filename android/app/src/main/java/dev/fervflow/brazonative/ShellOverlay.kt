// SPDX-License-Identifier: GPL-3.0-only
package dev.fervflow.brazonative

import android.app.Activity
import android.content.Context
import android.content.SharedPreferences
import android.content.res.ColorStateList
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.os.SystemClock
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Gate 4 floating shell UI. All controls live in overlay views above the
 * full-screen SurfaceView: an edge-docked launcher button, an expandable menu
 * with status/session/keyboard/image controls, a draggable extra-keys panel,
 * the floating keyboard move handle and a dismissible output card.
 */
class ShellOverlay(
    private val activity: Activity,
    private val root: FrameLayout,
    private val prefs: SharedPreferences,
    private val listener: Listener,
) {
    interface Listener {
        fun onToggleKeyboard()
        fun onStartStop()
        fun onOskConfigChanged(mode: String, size: String, floating: Boolean)
        fun onImportImage()
        fun onDownloadImage()
        fun onRollbackImage()
        fun onExportLogs()
        fun onShowStorage()
        fun onEraseHome()
        fun onKeyboardMoved(x: Int, y: Int, finished: Boolean)
    }

    private val density = activity.resources.displayMetrics.density

    private fun dp(v: Int): Int = (v * density).toInt()

    // Palette.
    private val accent = 0xFF4F8CFF.toInt()
    private val accentPressed = 0xFF3B74E0.toInt()
    private val success = 0xFF3DD68C.toInt()
    private val warning = 0xFFF5A524.toInt()
    private val danger = 0xFFE5484D.toInt()
    private val textPrimary = 0xFFF2F5FA.toInt()
    private val textSecondary = 0xFF9AA6BA.toInt()
    private val panelColor = 0xD9141720.toInt()
    private val keysPanelColor = 0xB8141720.toInt()
    private val panelBorder = 0x33FFFFFF.toInt()
    private val chipIdle = 0x26FFFFFF.toInt()
    private val keyIdle = 0xB3242A36.toInt()
    private val keyBorder = 0x33FFFFFF.toInt()
    private val keyActive = 0xFF4F8CFF.toInt()

    // Keyboard options state (mirrors SharedPreferences).
    private var oskMode = prefs.getString("osk_mode", "full") ?: "full"
    private var oskSize = prefs.getString("osk_size", "normal") ?: "normal"
    private var oskFloating = prefs.getBoolean("osk_float", false)

    private var sessionRunning = false
    private var sessionStopping = false
    private var keyboardVisible = false
    private var keysVisible = prefs.getBoolean("keys_visible", false)

    // Dock state.
    private var dockSide = prefs.getInt("dock_side", 1) // 0 = left, 1 = right
    private var dockYFrac = prefs.getFloat("dock_y_frac", 0.5f)
    private var dockPressed = false
    private var dockDragging = false
    private var dockDownRawX = 0f
    private var dockDownRawY = 0f
    private var dockStartLeft = 0
    private var dockStartTop = 0
    private var dockDownTime = 0L

    // Keys panel state.
    private var keysDragging = false
    private var keysDownRawX = 0f
    private var keysDownRawY = 0f
    private var keysStartLeft = 0
    private var keysStartTop = 0

    // Floating keyboard geometry & handle drag state.
    private var kbGeomX = 0
    private var kbGeomY = 0
    private var kbGeomW = 0
    private var kbGeomH = 0
    private var kbHandleVisible = false
    private var kbHandleDragging = false
    private var kbDownRawX = 0f
    private var kbDownRawY = 0f
    private var kbStartX = 0
    private var kbStartY = 0

    private var menuOpen = false

    val keysRow: LinearLayout

    private val dockButton: FrameLayout
    private val dockDot: View
    private val dockIcon: DockIconView

    private val menuLayer: FrameLayout
    private val menuScrim: View
    private val menuScroll: ScrollView
    private val menuCard: LinearLayout
    private val statusLabel: TextView
    private val startStopChip: ChipButton
    private val keyboardChip: ChipButton
    private val keysChip: ChipButton
    private val modeChips = linkedMapOf<String, ChipButton>()
    private val sizeChips = linkedMapOf<String, ChipButton>()
    private val placementDockedChip: ChipButton
    private val placementFloatingChip: ChipButton

    private val keysPanel: LinearLayout
    private val keysScroll: HorizontalScrollView

    private val kbHandle: FrameLayout

    private val outputCard: LinearLayout
    private val outputView: TextView
    private val outputScroll: ScrollView

    init {
        // ---- Floating extra-keys panel --------------------------------
        keysPanel = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(6), dp(6), dp(8), dp(6))
            background = rounded(keysPanelColor, 16f, panelBorder, 1f)
            elevation = dp(8).toFloat()
            visibility = if (keysVisible) View.VISIBLE else View.GONE
        }
        val keysHandle = FrameLayout(activity).apply {
            contentDescription = "Move extra keys"
            background = ripple(rounded(0x1FFFFFFF, 10f))
            layoutParams = LinearLayout.LayoutParams(dp(30), dp(44))
        }
        keysHandle.addView(MoveHandleView(activity).apply {
            layoutParams = FrameLayout.LayoutParams(dp(22), dp(22), Gravity.CENTER)
        })
        attachKeysDragHandle(keysHandle)
        keysPanel.addView(keysHandle)
        keysScroll = HorizontalScrollView(activity).apply {
            isHorizontalScrollBarEnabled = false
            overScrollMode = View.OVER_SCROLL_NEVER
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT)
        }
        keysRow = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        keysScroll.addView(keysRow)
        keysPanel.addView(keysScroll)
        root.addView(keysPanel, FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        // ---- Floating keyboard move handle ----------------------------
        kbHandle = FrameLayout(activity).apply {
            contentDescription = "Move floating keyboard"
            background = rounded(0xCC161A24.toInt(), 14f, 0x55FFFFFF.toInt(), 1f)
            elevation = dp(10).toFloat()
            visibility = View.GONE
        }
        kbHandle.addView(MoveHandleView(activity).apply {
            layoutParams = FrameLayout.LayoutParams(dp(20), dp(20), Gravity.CENTER)
        })
        attachKeyboardDragHandle(kbHandle)
        root.addView(kbHandle, FrameLayout.LayoutParams(dp(56), dp(30)))

        // ---- Output card ----------------------------------------------
        outputCard = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            background = rounded(0xF2131620.toInt(), 16f, panelBorder, 1f)
            elevation = dp(12).toFloat()
            visibility = View.GONE
        }
        val outputHeader = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(14), dp(8), dp(8), 0)
        }
        outputHeader.addView(TextView(activity).apply {
            text = "Output"
            textSize = 12f
            setTextColor(textSecondary)
            typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        })
        outputHeader.addView(ChipButton(activity, "✕", compact = true).apply {
            setOnClickListener { hideOutput() }
        })
        outputCard.addView(outputHeader)
        outputScroll = ScrollView(activity).apply {
            setPadding(dp(14), dp(4), dp(14), dp(12))
            isVerticalScrollBarEnabled = true
        }
        outputView = TextView(activity).apply {
            textSize = 11f
            typeface = Typeface.MONOSPACE
            setTextColor(0xFFE6ECF5.toInt())
            setTextIsSelectable(true)
            setLineSpacing(dp(2).toFloat(), 1f)
        }
        outputScroll.addView(outputView)
        outputCard.addView(outputScroll)
        root.addView(outputCard, FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        // ---- Floating menu --------------------------------------------
        menuLayer = FrameLayout(activity).apply {
            visibility = View.GONE
        }
        menuScrim = View(activity).apply {
            setBackgroundColor(0x33000000)
            isClickable = true
            setOnClickListener { closeMenu() }
        }
        menuLayer.addView(menuScrim, FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))

        menuCard = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(16), dp(14), dp(16), dp(12))
        }
        menuScroll = ScrollView(activity).apply {
            background = rounded(panelColor, 20f, panelBorder, 1f)
            elevation = dp(16).toFloat()
            isFillViewport = true
            clipToOutline = false
        }
        menuScroll.addView(menuCard)

        // Header.
        val header = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        header.addView(TextView(activity).apply {
            text = "Brazo Native"
            textSize = 17f
            setTextColor(textPrimary)
            typeface = Typeface.create("sans-serif-medium", Typeface.BOLD)
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        })
        header.addView(ChipButton(activity, "✕", compact = true).apply {
            setOnClickListener { closeMenu() }
        })
        menuCard.addView(header)

        statusLabel = TextView(activity).apply {
            text = activity.getString(R.string.wp0_placeholder)
            textSize = 12f
            setTextColor(textSecondary)
            maxLines = 3
            ellipsize = TextUtils.TruncateAt.END
            setLineSpacing(0f, 1.15f)
            setPadding(0, dp(4), 0, 0)
        }
        menuCard.addView(statusLabel)

        // Quick controls.
        val quickRow = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(0, dp(12), 0, dp(2))
        }
        startStopChip = ChipButton(activity, "Start").apply {
            layoutParams = LinearLayout.LayoutParams(0, dp(40), 1f).apply {
                marginEnd = dp(4)
            }
            setOnClickListener { listener.onStartStop() }
        }
        keyboardChip = ChipButton(activity, "Keyboard").apply {
            layoutParams = LinearLayout.LayoutParams(0, dp(40), 1f).apply {
                marginStart = dp(4)
                marginEnd = dp(4)
            }
            setOnClickListener { listener.onToggleKeyboard() }
        }
        keysChip = ChipButton(activity, "Keys").apply {
            layoutParams = LinearLayout.LayoutParams(0, dp(40), 1f).apply {
                marginStart = dp(4)
            }
            setOnClickListener { setKeysVisible(!keysVisible) }
        }
        quickRow.addView(startStopChip)
        quickRow.addView(keyboardChip)
        quickRow.addView(keysChip)
        menuCard.addView(quickRow)

        // Keyboard options.
        menuCard.addView(sectionLabel("KEYBOARD"))
        val modeRow = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(0, dp(4), 0, 0)
        }
        for ((mode, label) in listOf(
            "full" to "Full", "left" to "Left", "right" to "Right", "split" to "Split")) {
            val chip = ChipButton(activity, label, small = true).apply {
                layoutParams = LinearLayout.LayoutParams(0, dp(34), 1f).apply {
                    marginEnd = dp(4)
                    marginStart = dp(4)
                }
                setOnClickListener {
                    oskMode = mode
                    refreshOskChips()
                    listener.onOskConfigChanged(oskMode, oskSize, oskFloating)
                }
            }
            modeChips[mode] = chip
            modeRow.addView(chip)
        }
        menuCard.addView(modeRow)

        val sizeRow = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(0, dp(6), 0, 0)
        }
        for ((size, label) in listOf(
            "compact" to "Compact", "normal" to "Normal", "large" to "Large")) {
            val chip = ChipButton(activity, label, small = true).apply {
                layoutParams = LinearLayout.LayoutParams(0, dp(34), 1f).apply {
                    marginEnd = dp(4)
                    marginStart = dp(4)
                }
                setOnClickListener {
                    oskSize = size
                    refreshOskChips()
                    listener.onOskConfigChanged(oskMode, oskSize, oskFloating)
                }
            }
            sizeChips[size] = chip
            sizeRow.addView(chip)
        }
        menuCard.addView(sizeRow)

        val placementRow = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(0, dp(6), 0, 0)
        }
        placementDockedChip = ChipButton(activity, "Docked", small = true).apply {
            layoutParams = LinearLayout.LayoutParams(0, dp(34), 1f).apply {
                marginEnd = dp(4)
                marginStart = dp(4)
            }
            setOnClickListener {
                if (oskFloating) {
                    oskFloating = false
                    refreshOskChips()
                    listener.onOskConfigChanged(oskMode, oskSize, oskFloating)
                }
            }
        }
        placementFloatingChip = ChipButton(activity, "Floating", small = true).apply {
            layoutParams = LinearLayout.LayoutParams(0, dp(34), 1f).apply {
                marginEnd = dp(4)
                marginStart = dp(4)
            }
            setOnClickListener {
                if (!oskFloating) {
                    oskFloating = true
                    refreshOskChips()
                    listener.onOskConfigChanged(oskMode, oskSize, oskFloating)
                }
            }
        }
        placementRow.addView(placementDockedChip)
        placementRow.addView(placementFloatingChip)
        menuCard.addView(placementRow)

        menuCard.addView(hintLabel(
            "Floating keyboard overlays the desktop and moves by its top handle."))

        // Image & session actions.
        menuCard.addView(sectionLabel("IMAGE & SESSION"))
        menuCard.addView(actionRow("Import image from external files") { listener.onImportImage() })
        menuCard.addView(actionRow("Install or update image from URL") { listener.onDownloadImage() })
        menuCard.addView(actionRow("Rollback to previous image") { listener.onRollbackImage() })
        menuCard.addView(actionRow("Storage and images") { listener.onShowStorage() })
        menuCard.addView(actionRow("Export logs") { listener.onExportLogs() })
        menuCard.addView(actionRow("Erase persistent home", dangerText = true) { listener.onEraseHome() })

        menuLayer.addView(menuScroll, FrameLayout.LayoutParams(
            dp(380), ViewGroup.LayoutParams.WRAP_CONTENT))
        root.addView(menuLayer, FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))

        // ---- Edge-docked launcher button ------------------------------
        dockButton = FrameLayout(activity).apply {
            background = ripple(rounded(0xBF202430.toInt(), 16f, 0x44FFFFFF.toInt(), 1f))
            elevation = dp(10).toFloat()
            contentDescription = "Brazo controls"
            isClickable = true
        }
        dockIcon = DockIconView(activity).apply {
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
        }
        dockButton.addView(dockIcon)
        dockDot = View(activity).apply {
            background = oval(success)
            layoutParams = FrameLayout.LayoutParams(dp(10), dp(10), Gravity.TOP or Gravity.END).apply {
                topMargin = dp(5)
                marginEnd = dp(5)
            }
        }
        dockButton.addView(dockDot)
        attachDockTouch()
        root.addView(dockButton, FrameLayout.LayoutParams(dp(44), dp(64)))

        root.addOnLayoutChangeListener { _, l, t, r, b, ol, ot, or, ob ->
            if (r - l != or - ol || b - t != ob - ot) {
                layoutOverlay()
            }
        }
        refreshOskChips()
        refreshQuickChips()
        refreshDockDot()
        applyKeysVisibility()
    }

    /* ------------------------------------------------------------------ */
    /* Public state updates                                                */
    /* ------------------------------------------------------------------ */

    fun setStatusText(text: String) {
        statusLabel.text = text
        dockButton.contentDescription = "Brazo controls: $text"
    }

    fun setRunning(running: Boolean, stopping: Boolean = false) {
        sessionRunning = running
        sessionStopping = stopping
        refreshQuickChips()
        refreshDockDot()
        refreshKeyboardHandleVisibility()
    }

    fun setKeyboardVisible(visible: Boolean) {
        keyboardVisible = visible
        refreshQuickChips()
        refreshKeyboardHandleVisibility()
    }

    fun setKeysVisible(visible: Boolean) {
        keysVisible = visible
        prefs.edit().putBoolean("keys_visible", visible).apply()
        applyKeysVisibility()
        refreshQuickChips()
        if (visible) {
            keysPanel.post {
                keysPanel.measure(
                    View.MeasureSpec.makeMeasureSpec(root.width, View.MeasureSpec.AT_MOST),
                    View.MeasureSpec.makeMeasureSpec(root.height, View.MeasureSpec.AT_MOST))
                positionKeysPanel()
                updateGestureExclusion()
            }
        } else {
            updateGestureExclusion()
        }
    }

    fun setOskConfig(mode: String, size: String, floating: Boolean) {
        oskMode = mode
        oskSize = size
        oskFloating = floating
        refreshOskChips()
        refreshKeyboardHandleVisibility()
    }

    /** Geometry (output pixels) reported by the guest wvkbd. */
    fun updateKeyboardGeometry(x: Int, y: Int, w: Int, h: Int) {
        kbGeomX = x
        kbGeomY = y
        kbGeomW = w
        kbGeomH = h
        positionKeyboardHandle()
        refreshKeyboardHandleVisibility()
    }

    fun showOutput(text: String) {
        outputView.text = text
        outputCard.visibility = View.VISIBLE
        outputScroll.scrollTo(0, 0)
        layoutOverlay()
        updateGestureExclusion()
    }

    fun setOutputText(text: String) {
        outputView.text = text
        if (outputCard.visibility == View.VISIBLE) {
            outputScroll.scrollTo(0, 0)
        }
    }

    fun hideOutput() {
        outputCard.visibility = View.GONE
        updateGestureExclusion()
    }

    fun onDisplayChanged() {
        closeMenu()
        keysPanel.post {
            keysPanel.measure(
                View.MeasureSpec.makeMeasureSpec(root.width, View.MeasureSpec.AT_MOST),
                View.MeasureSpec.makeMeasureSpec(root.height, View.MeasureSpec.AT_MOST))
            positionKeysPanel()
            layoutOverlay()
        }
    }

    fun openMenu() {
        if (root.width == 0 || root.height == 0) return
        menuOpen = true
        menuLayer.visibility = View.VISIBLE
        positionMenu()
        updateGestureExclusion()
    }

    fun closeMenu() {
        if (!menuOpen) return
        menuOpen = false
        menuLayer.visibility = View.GONE
        updateGestureExclusion()
    }

    fun toggleMenu() {
        if (menuOpen) closeMenu() else openMenu()
    }

    /* ------------------------------------------------------------------ */
    /* Layout & positioning                                                */
    /* ------------------------------------------------------------------ */

    private fun layoutOverlay() {
        if (root.width == 0 || root.height == 0) return
        positionDock()
        positionKeysPanel()
        positionKeyboardHandle()
        positionOutputCard()
        if (menuOpen) positionMenu()
        updateGestureExclusion()
    }

    /**
     * Keep Android's edge-back/home gestures from stealing touches that start
     * on the edge-docked button or floating controls.
     */
    private fun updateGestureExclusion() {
        if (android.os.Build.VERSION.SDK_INT < 29) return
        val rects = ArrayList<Rect>()
        fun add(view: View) {
            if (view.visibility != View.VISIBLE) return
            val r = Rect()
            if (view.getGlobalVisibleRect(r) && !r.isEmpty) rects.add(r)
        }
        add(dockButton)
        add(keysPanel)
        add(kbHandle)
        add(outputCard)
        if (menuOpen) add(menuScroll)
        try {
            activity.window?.setSystemGestureExclusionRects(rects)
        } catch (_: Exception) {
        }
    }

    private fun positionDock() {
        val w = dp(44)
        val h = dp(64)
        val parentW = root.width
        val parentH = root.height
        if (parentW == 0 || parentH == 0) return
        val x = if (dockSide == 0) 0 else parentW - w
        val centerY = (parentH * dockYFrac).roundToInt()
        val y = (centerY - h / 2).coerceIn(dp(8), max(dp(8), parentH - h - dp(8)))
        val lp = dockButton.layoutParams as FrameLayout.LayoutParams
        lp.width = w
        lp.height = h
        lp.gravity = Gravity.TOP or Gravity.START
        lp.leftMargin = x
        lp.topMargin = y
        dockButton.layoutParams = lp
    }

    private fun attachDockTouch() {
        val slop = dp(8)
        dockButton.setOnTouchListener { _, ev ->
            when (ev.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    dockPressed = true
                    dockDragging = false
                    dockDownRawX = ev.rawX
                    dockDownRawY = ev.rawY
                    dockDownTime = SystemClock.uptimeMillis()
                    val lp = dockButton.layoutParams as FrameLayout.LayoutParams
                    dockStartLeft = lp.leftMargin
                    dockStartTop = lp.topMargin
                    dockButton.alpha = 0.85f
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    if (!dockPressed) return@setOnTouchListener false
                    val dx = ev.rawX - dockDownRawX
                    val dy = ev.rawY - dockDownRawY
                    if (!dockDragging && (abs(dx) > slop || abs(dy) > slop)) {
                        dockDragging = true
                        closeMenu()
                    }
                    if (dockDragging) {
                        val w = dockButton.width
                        val h = dockButton.height
                        val lp = dockButton.layoutParams as FrameLayout.LayoutParams
                        lp.leftMargin = (dockStartLeft + dx.toInt())
                            .coerceIn(0, max(0, root.width - w))
                        lp.topMargin = (dockStartTop + dy.toInt())
                            .coerceIn(dp(4), max(dp(4), root.height - h - dp(4)))
                        dockButton.layoutParams = lp
                        updateGestureExclusion()
                    }
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    if (!dockPressed) return@setOnTouchListener false
                    dockPressed = false
                    dockButton.alpha = 1f
                    if (dockDragging) {
                        dockDragging = false
                        val lp = dockButton.layoutParams as FrameLayout.LayoutParams
                        dockSide = if (lp.leftMargin + dockButton.width / 2 < root.width / 2) 0 else 1
                        dockYFrac = ((lp.topMargin + dockButton.height / 2f) / root.height)
                            .coerceIn(0.02f, 0.98f)
                        prefs.edit()
                            .putInt("dock_side", dockSide)
                            .putFloat("dock_y_frac", dockYFrac)
                            .apply()
                        positionDock()
                        updateGestureExclusion()
                        if (ev.actionMasked == MotionEvent.ACTION_UP &&
                            SystemClock.uptimeMillis() - dockDownTime < 250) {
                            // No click on a drag.
                        }
                    } else if (ev.actionMasked == MotionEvent.ACTION_UP) {
                        dockButton.performClick()
                        toggleMenu()
                    }
                    true
                }
                else -> false
            }
        }
    }

    private fun positionMenu() {
        val parentW = root.width
        val parentH = root.height
        if (parentW == 0 || parentH == 0) return
        val cardW = min(dp(380), parentW - dp(24))
        val maxH = (parentH * 0.86f).toInt()
        val dockLp = dockButton.layoutParams as FrameLayout.LayoutParams
        val dockCenterY = dockLp.topMargin + dockButton.height / 2
        val specW = View.MeasureSpec.makeMeasureSpec(cardW, View.MeasureSpec.EXACTLY)
        val specH = View.MeasureSpec.makeMeasureSpec(maxH, View.MeasureSpec.AT_MOST)
        menuScroll.measure(specW, specH)
        val cardH = menuScroll.measuredHeight.coerceIn(dp(120), maxH)
        val gap = dp(8)
        val x = if (dockSide == 1) {
            (parentW - dockButton.width - cardW - gap).coerceAtLeast(dp(8))
        } else {
            (dockButton.width + gap).coerceAtMost(max(dp(8), parentW - cardW - dp(8)))
        }
        val y = (dockCenterY - cardH / 2)
            .coerceIn(dp(8), max(dp(8), parentH - cardH - dp(8)))
        val lp = menuScroll.layoutParams as FrameLayout.LayoutParams
        lp.width = cardW
        lp.height = cardH
        lp.gravity = Gravity.TOP or Gravity.START
        lp.leftMargin = x
        lp.topMargin = y
        menuScroll.layoutParams = lp
    }

    private fun positionKeysPanel() {
        val parentW = root.width
        val parentH = root.height
        if (parentW == 0 || parentH == 0) return
        val maxW = max(dp(80), parentW - dp(16))
        val pw = if (keysPanel.measuredWidth > 0) min(keysPanel.measuredWidth, maxW)
        else ViewGroup.LayoutParams.WRAP_CONTENT
        val ph = if (keysPanel.measuredHeight > 0) keysPanel.measuredHeight else dp(56)
        val lp = keysPanel.layoutParams as FrameLayout.LayoutParams
        if (pw != ViewGroup.LayoutParams.WRAP_CONTENT) {
            lp.width = pw
        }
        lp.gravity = Gravity.TOP or Gravity.START
        val xFrac = prefs.getFloat("keys_x_frac", -1f)
        val yFrac = prefs.getFloat("keys_y_frac", -1f)
        val x = if (xFrac < 0f) {
            (parentW - (if (pw == ViewGroup.LayoutParams.WRAP_CONTENT) dp(800) else pw)) / 2
        } else {
            (parentW * xFrac).roundToInt()
        }
        val y = if (yFrac < 0f) dp(12) else (parentH * yFrac).roundToInt()
        lp.leftMargin = x.coerceIn(0, max(0, parentW - max(dp(40), if (pw == ViewGroup.LayoutParams.WRAP_CONTENT) dp(400) else pw)))
        lp.topMargin = y.coerceIn(0, max(0, parentH - ph))
        keysPanel.layoutParams = lp
    }

    private fun attachKeysDragHandle(handle: View) {
        handle.setOnTouchListener { _, ev ->
            when (ev.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    keysDragging = true
                    keysDownRawX = ev.rawX
                    keysDownRawY = ev.rawY
                    val lp = keysPanel.layoutParams as FrameLayout.LayoutParams
                    keysStartLeft = lp.leftMargin
                    keysStartTop = lp.topMargin
                    handle.alpha = 0.7f
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    if (!keysDragging) return@setOnTouchListener false
                    val lp = keysPanel.layoutParams as FrameLayout.LayoutParams
                    val dx = (ev.rawX - keysDownRawX).toInt()
                    val dy = (ev.rawY - keysDownRawY).toInt()
                    lp.leftMargin = (keysStartLeft + dx)
                        .coerceIn(0, max(0, root.width - keysPanel.width))
                    lp.topMargin = (keysStartTop + dy)
                        .coerceIn(0, max(0, root.height - keysPanel.height))
                    keysPanel.layoutParams = lp
                    updateGestureExclusion()
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    if (!keysDragging) return@setOnTouchListener false
                    keysDragging = false
                    handle.alpha = 1f
                    val lp = keysPanel.layoutParams as FrameLayout.LayoutParams
                    prefs.edit()
                        .putFloat("keys_x_frac", lp.leftMargin / root.width.toFloat())
                        .putFloat("keys_y_frac", lp.topMargin / root.height.toFloat())
                        .apply()
                    true
                }
                else -> false
            }
        }
    }

    private fun positionKeyboardHandle() {
        if (kbGeomW <= 0 || kbGeomH <= 0) return
        val hw = dp(56)
        val hh = dp(30)
        val cx = kbGeomX + kbGeomW / 2
        val x = (cx - hw / 2).coerceIn(0, max(0, root.width - hw))
        val y = (kbGeomY - hh / 2).coerceIn(0, max(0, root.height - hh))
        val lp = kbHandle.layoutParams as FrameLayout.LayoutParams
        lp.width = hw
        lp.height = hh
        lp.gravity = Gravity.TOP or Gravity.START
        lp.leftMargin = x
        lp.topMargin = y
        kbHandle.layoutParams = lp
    }

    private fun refreshKeyboardHandleVisibility() {
        val show = keyboardVisible && oskFloating && sessionRunning && kbGeomW > 0
        kbHandleVisible = show
        kbHandle.visibility = if (show) View.VISIBLE else View.GONE
        if (show) positionKeyboardHandle()
        updateGestureExclusion()
    }

    private fun attachKeyboardDragHandle(handle: View) {
        handle.setOnTouchListener { _, ev ->
            when (ev.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    if (kbGeomW <= 0 || root.width == 0) return@setOnTouchListener false
                    kbHandleDragging = true
                    kbDownRawX = ev.rawX
                    kbDownRawY = ev.rawY
                    kbStartX = kbGeomX
                    kbStartY = kbGeomY
                    handle.alpha = 0.8f
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    if (!kbHandleDragging) return@setOnTouchListener false
                    val dx = (ev.rawX - kbDownRawX).toInt()
                    val dy = (ev.rawY - kbDownRawY).toInt()
                    kbGeomX = (kbStartX + dx).coerceIn(0, max(0, root.width - kbGeomW))
                    kbGeomY = (kbStartY + dy).coerceIn(0, max(0, root.height - kbGeomH))
                    positionKeyboardHandle()
                    updateGestureExclusion()
                    listener.onKeyboardMoved(kbGeomX, kbGeomY, false)
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    if (!kbHandleDragging) return@setOnTouchListener false
                    kbHandleDragging = false
                    handle.alpha = 1f
                    if (root.width > 0 && root.height > 0) {
                        prefs.edit()
                            .putFloat("osk_float_x_frac", kbGeomX / root.width.toFloat())
                            .putFloat("osk_float_y_frac", kbGeomY / root.height.toFloat())
                            .apply()
                    }
                    listener.onKeyboardMoved(kbGeomX, kbGeomY, true)
                    true
                }
                else -> false
            }
        }
    }

    private fun positionOutputCard() {
        if (outputCard.visibility != View.VISIBLE) return
        val parentW = root.width
        val parentH = root.height
        if (parentW == 0 || parentH == 0) return
        val cardW = min(dp(700), parentW - dp(32))
        val maxH = (parentH * 0.45f).toInt()
        outputScroll.measure(
            View.MeasureSpec.makeMeasureSpec(cardW - dp(28), View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(maxH, View.MeasureSpec.AT_MOST))
        val h = min(maxH, outputScroll.measuredHeight + dp(44))
        val lp = outputCard.layoutParams as FrameLayout.LayoutParams
        lp.width = cardW
        lp.height = h
        lp.gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
        lp.bottomMargin = dp(14)
        outputCard.layoutParams = lp
    }

    /* ------------------------------------------------------------------ */
    /* Chip state & helpers                                                */
    /* ------------------------------------------------------------------ */

    private fun refreshQuickChips() {
        startStopChip.text = when {
            sessionStopping -> "Stopping…"
            sessionRunning -> "Stop"
            else -> "Start"
        }
        startStopChip.setFilled(
            when {
                sessionStopping -> warning
                sessionRunning -> danger
                else -> accent
            },
            enabled = !sessionStopping,
        )
        keyboardChip.setActive(keyboardVisible)
        keysChip.setActive(keysVisible)
    }

    private fun refreshOskChips() {
        for ((mode, chip) in modeChips) chip.setActive(mode == oskMode)
        for ((size, chip) in sizeChips) chip.setActive(size == oskSize)
        placementDockedChip.setActive(!oskFloating)
        placementFloatingChip.setActive(oskFloating)
    }

    private fun refreshDockDot() {
        val color = when {
            sessionStopping -> warning
            sessionRunning -> success
            else -> 0xFF7C879B.toInt()
        }
        dockDot.background = oval(color)
    }

    private fun applyKeysVisibility() {
        keysPanel.visibility = if (keysVisible) View.VISIBLE else View.GONE
    }

    private fun sectionLabel(text: String): TextView = TextView(activity).apply {
        this.text = text
        textSize = 10f
        letterSpacing = 0.08f
        setTextColor(textSecondary)
        typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
        setPadding(0, dp(14), 0, dp(2))
    }

    private fun hintLabel(text: String): TextView = TextView(activity).apply {
        this.text = text
        textSize = 10.5f
        setTextColor(textSecondary)
        setPadding(dp(4), dp(8), dp(4), 0)
    }

    private fun actionRow(label: String, dangerText: Boolean = false, onClick: () -> Unit): TextView =
        TextView(activity).apply {
            text = label
            textSize = 13.5f
            setTextColor(if (dangerText) 0xFFFF8A8A.toInt() else textPrimary)
            typeface = Typeface.create("sans-serif", Typeface.NORMAL)
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(10), 0, dp(10), 0)
            minHeight = dp(42)
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, dp(42)).apply {
                topMargin = dp(2)
            }
            background = ripple(rounded(0x14FFFFFF, 10f))
            setOnClickListener { onClick() }
        }

    /** Create a styled extra-keys button for the floating keys panel. */
    fun createKeyButton(label: String): TextView = TextView(activity).apply {
        text = label
        textSize = 13f
        setTextColor(0xFFE8EDF6.toInt())
        typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
        isAllCaps = false
        gravity = Gravity.CENTER
        minWidth = dp(40)
        minHeight = dp(40)
        setPadding(dp(10), 0, dp(10), 0)
        layoutParams = LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT, dp(40)).apply {
            marginStart = dp(2)
            marginEnd = dp(2)
        }
        background = ripple(rounded(keyIdle, 10f, keyBorder, 1f))
    }

    fun styleKeyButton(button: TextView, active: Boolean) {
        button.background = ripple(
            if (active) rounded(keyActive, 10f, 0x66FFFFFF.toInt(), 1f)
            else rounded(keyIdle, 10f, keyBorder, 1f))
        button.setTextColor(if (active) Color.WHITE else 0xFFE8EDF6.toInt())
    }

    /* ------------------------------------------------------------------ */
    /* Drawables & custom views                                            */
    /* ------------------------------------------------------------------ */

    private fun rounded(
        color: Int,
        radiusDp: Float,
        strokeColor: Int? = null,
        strokeDp: Float = 0f,
    ): GradientDrawable = GradientDrawable().apply {
        shape = GradientDrawable.RECTANGLE
        cornerRadius = radiusDp * density
        setColor(color)
        if (strokeColor != null && strokeDp > 0f) {
            setStroke((strokeDp * density).roundToInt().coerceAtLeast(1), strokeColor)
        }
    }

    private fun oval(color: Int): GradientDrawable = GradientDrawable().apply {
        shape = GradientDrawable.OVAL
        setColor(color)
    }

    private fun ripple(normal: GradientDrawable, rippleColor: Int = 0x40FFFFFF): RippleDrawable =
        RippleDrawable(ColorStateList.valueOf(rippleColor), normal, null)

    private inner class ChipButton(
        context: Context,
        label: String,
        small: Boolean = false,
        compact: Boolean = false,
    ) : TextView(context) {
        private var active = false
        private var filledColor: Int? = null
        private var enabledState = true

        init {
            text = label
            textSize = when {
                compact -> 14f
                small -> 11.5f
                else -> 12.5f
            }
            typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
            gravity = Gravity.CENTER
            isAllCaps = false
            isClickable = true
            isFocusable = true
            minWidth = 0
            minimumWidth = 0
            includeFontPadding = false
            if (compact) {
                setPadding(dp(10), 0, dp(10), 0)
                layoutParams = LinearLayout.LayoutParams(dp(32), dp(30))
            } else {
                setPadding(dp(8), 0, dp(8), 0)
            }
            style()
        }

        fun setActive(value: Boolean) {
            active = value
            filledColor = null
            style()
        }

        fun setFilled(color: Int, enabled: Boolean = true) {
            filledColor = color
            enabledState = enabled
            this.isEnabled = enabled
            alpha = if (enabled) 1f else 0.7f
            active = false
            style()
        }

        private fun style() {
            val bgColor = when {
                filledColor != null -> filledColor!!
                active -> accent
                else -> chipIdle
            }
            val fg = when {
                filledColor != null -> Color.WHITE
                active -> Color.WHITE
                else -> 0xFFDCE3F0.toInt()
            }
            background = ripple(rounded(bgColor, 12f, if (filledColor != null) null else 0x22FFFFFF, 1f))
            setTextColor(fg)
        }
    }

    /** Four-arrow move handle drawn without relying on font glyph coverage. */
    private class MoveHandleView(context: Context) : View(context) {
        private val density = resources.displayMetrics.density
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = 0xFFE8EDF6.toInt()
            style = Paint.Style.STROKE
            strokeWidth = 1.9f * density
            strokeCap = Paint.Cap.ROUND
            strokeJoin = Paint.Join.ROUND
        }
        private val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = 0xFFE8EDF6.toInt()
            style = Paint.Style.FILL
        }
        private val path = Path()

        override fun onDraw(canvas: Canvas) {
            val cx = width / 2f
            val cy = height / 2f
            val arm = 4.2f * density
            val arrow = 3.0f * density
            canvas.drawLine(cx - arm, cy, cx + arm, cy, paint)
            canvas.drawLine(cx, cy - arm, cx, cy + arm, paint)
            // Arrow heads.
            path.reset()
            path.moveTo(cx + arm + arrow, cy)
            path.lineTo(cx + arm - arrow * 0.3f, cy - arrow)
            path.lineTo(cx + arm - arrow * 0.3f, cy + arrow)
            path.close()
            canvas.drawPath(path, fill)
            path.reset()
            path.moveTo(cx - arm - arrow, cy)
            path.lineTo(cx - arm + arrow * 0.3f, cy - arrow)
            path.lineTo(cx - arm + arrow * 0.3f, cy + arrow)
            path.close()
            canvas.drawPath(path, fill)
            path.reset()
            path.moveTo(cx, cy + arm + arrow)
            path.lineTo(cx - arrow, cy + arm - arrow * 0.3f)
            path.lineTo(cx + arrow, cy + arm - arrow * 0.3f)
            path.close()
            canvas.drawPath(path, fill)
            path.reset()
            path.moveTo(cx, cy - arm - arrow)
            path.lineTo(cx - arrow, cy - arm + arrow * 0.3f)
            path.lineTo(cx + arrow, cy - arm + arrow * 0.3f)
            path.close()
            canvas.drawPath(path, fill)
        }
    }

    /** Simple three-bar menu glyph. */
    private class DockIconView(context: Context) : View(context) {
        private val density = resources.displayMetrics.density
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = 0xFFF2F5FA.toInt()
            style = Paint.Style.STROKE
            strokeWidth = 2.2f * density
            strokeCap = Paint.Cap.ROUND
        }

        override fun onDraw(canvas: Canvas) {
            val cx = width / 2f
            val cy = height / 2f
            val half = 7.5f * density
            val gap = 4.6f * density
            canvas.drawLine(cx - half, cy - gap, cx + half, cy - gap, paint)
            canvas.drawLine(cx - half, cy, cx + half, cy, paint)
            canvas.drawLine(cx - half, cy + gap, cx + half, cy + gap, paint)
        }
    }
}
