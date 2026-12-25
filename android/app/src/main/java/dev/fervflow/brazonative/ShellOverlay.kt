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
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.text.TextUtils
import android.util.Log
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.SeekBar
import android.widget.TextView
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Gate 4 floating shell UI. All controls live in overlay views above the
 * full-screen SurfaceView: an edge-docked launcher button, an expandable menu
 * with status/session/keyboard/image controls, a draggable extra-keys panel,
 * keyboard move/close controls and a dismissible output card.
 */
class ShellOverlay(
    private val activity: Activity,
    private val root: FrameLayout,
    private val prefs: SharedPreferences,
    private val listener: Listener,
) {
    interface Listener {
        fun onToggleKeyboard()
        fun onCloseKeyboard()
        fun onStartStop()
        fun onOskConfigChanged(mode: String, size: String, floating: Boolean)
        fun onSplitGapChanged(gapPercent: Int, finished: Boolean)
        fun onDisplayResolutionChanged(width: Int, height: Int)
        fun onDisplayScaleChanged(percent: Int)
        fun onImportImage()
        fun onDownloadImage()
        fun onRollbackImage()
        fun onExportLogs()
        fun onShowStorage()
        fun onEraseHome()
        fun onKeyboardMoved(x: Int, y: Int, finished: Boolean)
        fun onKeysLockChanged(locked: Boolean)
        fun onRequestKeyCaptureSetup()
    }

    private val density = activity.resources.displayMetrics.density
    private val uiHandler = Handler(Looper.getMainLooper())

    private fun dp(v: Int): Int = (v * density).toInt()

    // Palette.
    private val accent = 0xFF4F8CFF.toInt()
    private val success = 0xFF3DD68C.toInt()
    private val warning = 0xFFF5A524.toInt()
    private val danger = 0xFFE5484D.toInt()
    private val textPrimary = 0xFFF2F5FA.toInt()
    private val textSecondary = 0xFF9AA6BA.toInt()
    private val panelColor = 0xD9141720.toInt()
    private val keysPanelColor = 0x99141720.toInt()
    private val shortcutsPanelColor = 0x59141720.toInt()
    private val panelBorder = 0x33FFFFFF.toInt()
    private val chipIdle = 0x26FFFFFF.toInt()
    private val keyIdle = 0x9E242A36.toInt()
    private val keyBorder = 0x30FFFFFF.toInt()
    private val keyActive = 0xE64F8CFF.toInt()

    // Keyboard options state (mirrors SharedPreferences).
    private var oskMode = prefs.getString("osk_mode", "full") ?: "full"
    private var oskSize = prefs.getString("osk_size", "normal") ?: "normal"
    private var oskFloating = prefs.getBoolean("osk_float", false)
    private var oskSplitGap = prefs.getInt("osk_split_gap", 32).coerceIn(8, 48)
    private var displayResW = prefs.getInt("display_res_w", 2560)
    private var displayResH = prefs.getInt("display_res_h", 1600)
    private var displayScalePct = normalizeDisplayScalePct(prefs.getInt("display_scale_pct", 100))
    // Guest (Hyprland logical) coordinate unit -> Android overlay pixels.
    private var guestToScreenX = 1f
    private var guestToScreenY = 1f

    private var sessionRunning = false
    private var sessionStopping = false
    private var keyboardVisible = false
    private var keysVisible = prefs.getBoolean("keys_visible", false)
    private var keysLocked = prefs.getBoolean("keys_locked", true)
    private var keyCaptureNative = false
    private var keyCaptureServiceEnabled = false
    private var keyCaptureActive = false
    private var shortcutsVisible = false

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
    private var kbHandleDragging = false
    private var kbDownRawX = 0f
    private var kbDownRawY = 0f
    private var kbStartX = 0
    private var kbStartY = 0

    private var menuOpen = false
    private var updatingSplitSeek = false
    private var hintHideRunnable: Runnable? = null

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
    private val lockKeysChip: ChipButton
    private val shortcutsChip: ChipButton
    private val keyCaptureStatus: TextView
    private val modeChips = linkedMapOf<String, ChipButton>()
    private val sizeChips = linkedMapOf<String, ChipButton>()
    private val placementDockedChip: ChipButton
    private val placementFloatingChip: ChipButton
    private val splitRow: LinearLayout
    private val splitSeek: SeekBar
    private val splitValue: TextView
    private val resChips = linkedMapOf<Pair<Int, Int>, ChipButton>()
    private val scaleChips = linkedMapOf<Int, ChipButton>()

    private val keysPanel: LinearLayout
    private val keysBody: LinearLayout

    private val kbHandle: LinearLayout
    private val kbMoveBtn: FrameLayout
    private val kbCloseBtn: FrameLayout

    private val outputCard: LinearLayout
    private val outputView: TextView
    private val outputScroll: ScrollView

    private val shortcutsPanel: ScrollView
    private val shortcutsContent: LinearLayout

    private val hintToast: TextView

    init {
        // ---- Floating extra-keys panel --------------------------------
        keysPanel = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(8), dp(6), dp(8), dp(8))
            background = rounded(keysPanelColor, 18f, panelBorder, 1f)
            elevation = dp(8).toFloat()
            visibility = if (keysVisible) View.VISIBLE else View.GONE
        }
        val keysHeader = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        val keysHandle = FrameLayout(activity).apply {
            contentDescription = "Move extra keys"
            background = ripple(rounded(0x1AFFFFFF, 10f))
            layoutParams = LinearLayout.LayoutParams(dp(34), dp(34))
        }
        keysHandle.addView(MoveHandleView(activity).apply {
            layoutParams = FrameLayout.LayoutParams(dp(18), dp(18), Gravity.CENTER)
        })
        attachKeysDragHandle(keysHandle)
        keysHeader.addView(keysHandle)
        val keysClose = FrameLayout(activity).apply {
            contentDescription = "Close extra keys"
            background = ripple(rounded(0x1AFFFFFF, 10f))
            layoutParams = LinearLayout.LayoutParams(dp(34), dp(34)).apply {
                marginStart = dp(2)
            }
            setOnClickListener { setKeysVisible(false) }
        }
        keysClose.addView(iconView(R.drawable.ic_close, 15, textPrimary).apply {
            layoutParams = FrameLayout.LayoutParams(dp(15), dp(15), Gravity.CENTER)
        })
        keysHeader.addView(keysClose)
        keysHeader.addView(TextView(activity).apply {
            text = "EXTRA KEYS"
            textSize = 9f
            letterSpacing = 0.1f
            setTextColor(textSecondary)
            typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
            gravity = Gravity.END
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        })
        keysPanel.addView(keysHeader, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        keysBody = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(0, dp(2), 0, 0)
        }
        keysPanel.addView(keysBody, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        root.addView(keysPanel, FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        // ---- Keyboard move / close handle bar -------------------------
        kbHandle = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(2), dp(2), dp(2), dp(2))
            background = rounded(0xCC161A24.toInt(), 18f, 0x44FFFFFF.toInt(), 1f)
            elevation = dp(12).toFloat()
            visibility = View.GONE
        }
        kbMoveBtn = FrameLayout(activity).apply {
            contentDescription = "Move floating keyboard"
            background = ripple(rounded(0x1FFFFFFF, 13f))
            layoutParams = LinearLayout.LayoutParams(dp(44), dp(34))
        }
        kbMoveBtn.addView(MoveHandleView(activity).apply {
            layoutParams = FrameLayout.LayoutParams(dp(19), dp(19), Gravity.CENTER)
        })
        attachKeyboardDragHandle(kbMoveBtn)
        kbHandle.addView(kbMoveBtn)
        kbCloseBtn = FrameLayout(activity).apply {
            contentDescription = "Close keyboard"
            background = ripple(rounded(0x1FFFFFFF, 13f))
            layoutParams = LinearLayout.LayoutParams(dp(40), dp(34))
            setOnClickListener { listener.onCloseKeyboard() }
        }
        kbCloseBtn.addView(iconView(R.drawable.ic_close, 15, textPrimary).apply {
            layoutParams = FrameLayout.LayoutParams(dp(15), dp(15), Gravity.CENTER)
        })
        kbHandle.addView(kbCloseBtn)
        root.addView(kbHandle, FrameLayout.LayoutParams(dp(88), dp(38)))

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
        outputHeader.addView(ChipButton(activity, "", compact = true, iconRes = R.drawable.ic_close).apply {
            contentDescription = "Close output"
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

        // ---- Centered translucent keyboard-shortcut sheet ---------------
        shortcutsPanel = ScrollView(activity).apply {
            background = rounded(shortcutsPanelColor, 22f, 0x44FFFFFF.toInt(), 1f)
            elevation = dp(18).toFloat()
            isVerticalScrollBarEnabled = false
            clipToOutline = true
            visibility = View.GONE
            isClickable = true
            setOnClickListener {}
        }
        shortcutsContent = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(18), dp(14), dp(18), dp(14))
        }
        shortcutsPanel.addView(shortcutsContent, FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        buildShortcutsPanel()
        root.addView(shortcutsPanel, FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        // ---- Floating menu --------------------------------------------
        menuLayer = FrameLayout(activity).apply { visibility = View.GONE }
        menuScrim = View(activity).apply {
            setBackgroundColor(0x33000000)
            isClickable = true
            setOnClickListener { closeMenu() }
        }
        menuLayer.addView(menuScrim, FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))

        menuCard = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(16), dp(10), dp(16), dp(8))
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
        header.addView(ChipButton(activity, "", compact = true, iconRes = R.drawable.ic_close).apply {
            contentDescription = "Close menu"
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
            setPadding(0, dp(8), 0, dp(2))
        }
        startStopChip = ChipButton(activity, "Start", iconRes = R.drawable.ic_play).apply {
            layoutParams = LinearLayout.LayoutParams(0, dp(36), 1f).apply { marginEnd = dp(4) }
            setOnClickListener { listener.onStartStop() }
        }
        keyboardChip = ChipButton(activity, "Keyboard", iconRes = R.drawable.ic_keyboard).apply {
            layoutParams = LinearLayout.LayoutParams(0, dp(36), 1f).apply {
                marginStart = dp(4); marginEnd = dp(4)
            }
            setOnClickListener { listener.onToggleKeyboard() }
        }
        keysChip = ChipButton(activity, "Keys", iconRes = R.drawable.ic_keys).apply {
            layoutParams = LinearLayout.LayoutParams(0, dp(36), 1f).apply { marginStart = dp(4) }
            setOnClickListener { setKeysVisible(!keysVisible) }
        }
        quickRow.addView(startStopChip)
        quickRow.addView(keyboardChip)
        quickRow.addView(keysChip)
        menuCard.addView(quickRow)

        val captureRow = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(0, dp(6), 0, dp(1))
        }
        lockKeysChip = ChipButton(activity, "Lock keys", iconRes = R.drawable.ic_lock).apply {
            layoutParams = LinearLayout.LayoutParams(0, dp(36), 1f).apply { marginEnd = dp(4) }
            setOnClickListener {
                keysLocked = !keysLocked
                prefs.edit().putBoolean("keys_locked", keysLocked).apply()
                refreshKeyCaptureStatus()
                listener.onKeysLockChanged(keysLocked)
            }
        }
        shortcutsChip = ChipButton(activity, "Shortcuts", iconRes = R.drawable.ic_shortcuts).apply {
            layoutParams = LinearLayout.LayoutParams(0, dp(36), 1f).apply { marginStart = dp(4) }
            contentDescription = "Show keyboard shortcuts"
            setOnClickListener { toggleShortcuts() }
        }
        captureRow.addView(lockKeysChip)
        captureRow.addView(shortcutsChip)
        menuCard.addView(captureRow)

        keyCaptureStatus = TextView(activity).apply {
            textSize = 10f
            maxLines = 2
            setLineSpacing(0f, 1.08f)
            setPadding(dp(6), dp(4), dp(6), dp(4))
            setOnClickListener { listener.onRequestKeyCaptureSetup() }
        }
        menuCard.addView(keyCaptureStatus, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
            topMargin = dp(4)
        })

        // Keyboard options.
        menuCard.addView(sectionLabel("KEYBOARD"))
        val modeRow = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(0, dp(2), 0, 0)
        }
        for ((mode, label, icon) in listOf(
            Triple("full", "Full", R.drawable.ic_layout_full),
            Triple("left", "Left", R.drawable.ic_layout_left),
            Triple("right", "Right", R.drawable.ic_layout_right),
            Triple("split", "Split", R.drawable.ic_layout_split))) {
            val chip = ChipButton(activity, label, small = true, iconRes = icon).apply {
                layoutParams = LinearLayout.LayoutParams(0, dp(30), 1f).apply {
                    marginEnd = dp(4); marginStart = dp(4)
                }
                setOnClickListener {
                    if (!keyboardConfigAllowed()) { showKeyboardHint(); return@setOnClickListener }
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
            setPadding(0, dp(2), 0, 0)
        }
        for ((size, label, icon) in listOf(
            Triple("compact", "Compact", R.drawable.ic_height_compact),
            Triple("normal", "Normal", R.drawable.ic_height_normal),
            Triple("large", "Large", R.drawable.ic_height_large))) {
            val chip = ChipButton(activity, label, small = true, iconRes = icon).apply {
                layoutParams = LinearLayout.LayoutParams(0, dp(30), 1f).apply {
                    marginEnd = dp(4); marginStart = dp(4)
                }
                setOnClickListener {
                    if (!keyboardConfigAllowed()) { showKeyboardHint(); return@setOnClickListener }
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
            setPadding(0, dp(2), 0, 0)
        }
        placementDockedChip = ChipButton(activity, "Docked", small = true, iconRes = R.drawable.ic_docked).apply {
            layoutParams = LinearLayout.LayoutParams(0, dp(30), 1f).apply {
                marginEnd = dp(4); marginStart = dp(4)
            }
            setOnClickListener {
                if (!keyboardConfigAllowed()) { showKeyboardHint(); return@setOnClickListener }
                if (oskFloating) {
                    oskFloating = false
                    refreshOskChips()
                    listener.onOskConfigChanged(oskMode, oskSize, oskFloating)
                }
            }
        }
        placementFloatingChip = ChipButton(activity, "Floating", small = true, iconRes = R.drawable.ic_floating).apply {
            layoutParams = LinearLayout.LayoutParams(0, dp(30), 1f).apply {
                marginEnd = dp(4); marginStart = dp(4)
            }
            setOnClickListener {
                if (!keyboardConfigAllowed()) { showKeyboardHint(); return@setOnClickListener }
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

        // Split gap slider (visible in Split mode).
        splitRow = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(0, dp(8), 0, 0)
            visibility = if (oskMode == "split") View.VISIBLE else View.GONE
        }
        val splitTop = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(4), 0, dp(4), 0)
        }
        splitTop.addView(iconView(R.drawable.ic_gap, 14, textSecondary))
        splitTop.addView(TextView(activity).apply {
            text = "Split gap"
            textSize = 11.5f
            setTextColor(textPrimary)
            setPadding(dp(6), 0, 0, 0)
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        })
        splitValue = TextView(activity).apply {
            text = "${oskSplitGap}%"
            textSize = 11.5f
            setTextColor(textSecondary)
            typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
        }
        splitTop.addView(splitValue)
        splitRow.addView(splitTop, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        splitSeek = SeekBar(activity).apply {
            max = 40 // 8% .. 48%
            progress = (oskSplitGap - 8).coerceIn(0, max)
            progressTintList = ColorStateList.valueOf(accent)
            thumbTintList = ColorStateList.valueOf(accent)
            progressBackgroundTintList = ColorStateList.valueOf(0x40FFFFFF.toInt())
            setPadding(dp(6), 0, dp(6), 0)
            splitTrack = false
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, dp(34))
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onProgressChanged(seekBar: SeekBar?, progress: Int, fromUser: Boolean) {
                    if (!fromUser || updatingSplitSeek) return
                    if (!keyboardConfigAllowed()) {
                        showKeyboardHint()
                        return
                    }
                    oskSplitGap = (progress + 8).coerceIn(8, 48)
                    splitValue.text = "$oskSplitGap%"
                    listener.onSplitGapChanged(oskSplitGap, false)
                }
                override fun onStartTrackingTouch(seekBar: SeekBar?) {}
                override fun onStopTrackingTouch(seekBar: SeekBar?) {
                    if (!keyboardConfigAllowed()) return
                    listener.onSplitGapChanged(oskSplitGap, true)
                }
            })
        }
        splitRow.addView(splitSeek)
        splitRow.setOnClickListener {
            if (!keyboardConfigAllowed()) showKeyboardHint()
        }
        menuCard.addView(splitRow)

        menuCard.addView(hintLabel(
            "Enable the keyboard to configure these controls."))

        // Display configuration.
        menuCard.addView(sectionLabel("DISPLAY"))
        val resLabelRow = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(4), 0, dp(4), dp(2))
        }
        resLabelRow.addView(iconView(R.drawable.ic_display, 13, textSecondary))
        resLabelRow.addView(TextView(activity).apply {
            text = "Resolution"
            textSize = 10.5f
            setTextColor(textSecondary)
            setPadding(dp(6), 0, 0, 0)
        })
        menuCard.addView(resLabelRow)
        val resList = listOf(
            2560 to 1600, 2240 to 1400, 1920 to 1200,
            1600 to 1000, 1280 to 800, 960 to 600,
        )
        for ((rowIdx, slice) in resList.chunked(3).withIndex()) {
            val resRow = LinearLayout(activity).apply {
                orientation = LinearLayout.HORIZONTAL
                setPadding(0, if (rowIdx == 0) 0 else dp(3), 0, 0)
            }
            for ((w, h) in slice) {
                val chip = ChipButton(activity, "$w×$h", small = true).apply {
                    textSize = 10.5f
                    setPadding(dp(3), 0, dp(3), 0)
                    layoutParams = LinearLayout.LayoutParams(0, dp(28), 1f).apply {
                        marginStart = dp(3); marginEnd = dp(3)
                    }
                    setOnClickListener {
                        if (displayResW == w && displayResH == h) return@setOnClickListener
                        displayResW = w
                        displayResH = h
                        prefs.edit()
                            .putInt("display_res_w", w)
                            .putInt("display_res_h", h)
                            .apply()
                        refreshDisplayChips()
                        listener.onDisplayResolutionChanged(w, h)
                    }
                }
                resChips[w to h] = chip
                resRow.addView(chip)
            }
            menuCard.addView(resRow)
        }
        val scaleLabelRow = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(4), dp(6), dp(4), dp(2))
        }
        scaleLabelRow.addView(iconView(R.drawable.ic_scale, 13, textSecondary))
        scaleLabelRow.addView(TextView(activity).apply {
            text = "Scale"
            textSize = 10.5f
            setTextColor(textSecondary)
            setPadding(dp(6), 0, 0, 0)
        })
        menuCard.addView(scaleLabelRow)
        val scaleRow = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
        }
        for (pct in listOf(100, 125, 133, 160, 200)) {
            val chip = ChipButton(activity, "$pct%", small = true).apply {
                textSize = 10.5f
                setPadding(dp(3), 0, dp(3), 0)
                layoutParams = LinearLayout.LayoutParams(0, dp(28), 1f).apply {
                    marginStart = dp(3); marginEnd = dp(3)
                }
                setOnClickListener {
                    if (displayScalePct == pct) return@setOnClickListener
                    displayScalePct = pct
                    prefs.edit().putInt("display_scale_pct", pct).apply()
                    refreshDisplayChips()
                    listener.onDisplayScaleChanged(pct)
                }
            }
            scaleChips[pct] = chip
            scaleRow.addView(chip)
        }
        menuCard.addView(scaleRow)

        // Image & session actions.
        menuCard.addView(sectionLabel("IMAGE & SESSION"))
        menuCard.addView(actionRow("Import image from external files", R.drawable.ic_import) { listener.onImportImage() })
        menuCard.addView(actionRow("Install or update image from URL", R.drawable.ic_download) { listener.onDownloadImage() })
        menuCard.addView(actionRow("Rollback to previous image", R.drawable.ic_rollback) { listener.onRollbackImage() })
        menuCard.addView(actionRow("Storage and images", R.drawable.ic_storage) { listener.onShowStorage() })
        menuCard.addView(actionRow("Export logs", R.drawable.ic_logs) { listener.onExportLogs() })
        menuCard.addView(actionRow("Erase persistent home", R.drawable.ic_erase, dangerText = true) { listener.onEraseHome() })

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
                topMargin = dp(5); marginEnd = dp(5)
            }
        }
        dockButton.addView(dockDot)
        attachDockTouch()
        root.addView(dockButton, FrameLayout.LayoutParams(dp(44), dp(64)))

        // ---- Hint toast (animated transient message) -------------------
        hintToast = TextView(activity).apply {
            visibility = View.GONE
            textSize = 12.5f
            setTextColor(Color.WHITE)
            typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
            gravity = Gravity.CENTER
            setPadding(dp(16), dp(10), dp(16), dp(10))
            background = rounded(0xF0202430.toInt(), 16f, 0x55FFFFFF.toInt(), 1f)
            elevation = dp(20).toFloat()
            maxLines = 2
            maxWidth = dp(420)
        }
        root.addView(hintToast, FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT,
            Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply {
            bottomMargin = dp(56)
        })

        root.addOnLayoutChangeListener { _, l, t, r, b, ol, ot, or, ob ->
            if (r - l != or - ol || b - t != ob - ot) layoutOverlay()
        }
        refreshOskChips()
        refreshDisplayChips()
        refreshQuickChips()
        refreshKeyCaptureStatus()
        refreshDockDot()
        applyKeysVisibility()
    }

    private fun buildShortcutsPanel() {
        // Header.
        val headerRow = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        headerRow.addView(TextView(activity).apply {
            text = "Keyboard shortcuts"
            textSize = 16f
            setTextColor(textPrimary)
            typeface = Typeface.create("sans-serif-medium", Typeface.BOLD)
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        })
        headerRow.addView(ChipButton(activity, "", compact = true, iconRes = R.drawable.ic_close).apply {
            contentDescription = "Close shortcuts"
            setOnClickListener { hideShortcuts() }
        })
        shortcutsContent.addView(headerRow, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        shortcutsContent.addView(TextView(activity).apply {
            text = "Super = Windows / Meta key · Left Alt also acts as Super"
            textSize = 10.5f
            setTextColor(textSecondary)
            setPadding(0, dp(3), 0, dp(2))
        })

        val columns = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.TOP
            setPadding(0, dp(4), 0, 0)
        }
        val leftColumn = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply {
                marginEnd = dp(10)
            }
        }
        val rightColumn = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply {
                marginStart = dp(10)
            }
        }

        addShortcutSection(leftColumn, "APPS", listOf(
            ShortcutSpec(listOf("Super", "R"), "Open app launcher (fuzzel)"),
            ShortcutSpec(listOf("Super", "Return"), "Open terminal (Kitty)"),
            ShortcutSpec(listOf("Super", "B"), "Open Firefox"),
            ShortcutSpec(listOf("Super", "E"), "Open Files (Luciole)"),
            ShortcutSpec(listOf("Super", "Z"), "Open Zed editor"),
        ))
        addShortcutSection(leftColumn, "WINDOWS", listOf(
            ShortcutSpec(listOf("Super", "Q"), "Close focused window"),
            ShortcutSpec(listOf("Super", "V"), "Toggle floating window"),
            ShortcutSpec(listOf("Super", "← ↑ ↓ →"), "Focus window in direction"),
            ShortcutSpec(listOf("Super", "Shift", "left-drag"), "Move focused window"),
            ShortcutSpec(listOf("Super", "Shift", "right-drag"), "Resize focused window"),
        ))

        addShortcutSection(rightColumn, "WORKSPACES", listOf(
            ShortcutSpec(listOf("Super", "1 … 0"), "Switch to workspace 1–10"),
            ShortcutSpec(listOf("Super", "Shift", "1 … 0"), "Move window to workspace 1–10"),
            ShortcutSpec(listOf("Super", "wheel"), "Previous / next workspace"),
        ))
        addShortcutSection(rightColumn, "SESSION", listOf(
            ShortcutSpec(listOf("Super", "Shift", "M"), "Exit the Linux session"),
            ShortcutSpec(listOf("Left Alt", "any key"), "Acts as the Super / Meta key"),
        ))

        columns.addView(leftColumn)
        columns.addView(rightColumn)
        shortcutsContent.addView(columns, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        shortcutsContent.addView(TextView(activity).apply {
            text = "Lock keys (on by default) captures physical keys for Linux before " +
                "Android shortcuts. Turn it off in the Brazo controls menu to give " +
                "system shortcuts back to Android. Touch: tap = click, drag = pointer drag."
            textSize = 10f
            setTextColor(textSecondary)
            setLineSpacing(dp(2).toFloat(), 1.12f)
            setPadding(dp(2), dp(10), dp(2), 0)
        })
    }

    private fun addShortcutSection(column: LinearLayout, title: String, rows: List<ShortcutSpec>) {
        column.addView(TextView(activity).apply {
            text = title
            textSize = 9.5f
            letterSpacing = 0.1f
            setTextColor(0xFF9FC0FF.toInt())
            typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
            setPadding(dp(2), dp(8), dp(2), dp(3))
        })
        for (row in rows) {
            val rowView = LinearLayout(activity).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(dp(2), dp(2), dp(2), dp(2))
                contentDescription = row.keys.joinToString(" plus ") + ": " + row.label
            }
            val keysBox = LinearLayout(activity).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                layoutParams = LinearLayout.LayoutParams(dp(164), ViewGroup.LayoutParams.WRAP_CONTENT)
            }
            row.keys.forEachIndexed { i, key ->
                if (i > 0) {
                    keysBox.addView(TextView(activity).apply {
                        text = "+"
                        textSize = 9f
                        setTextColor(textSecondary)
                        setPadding(dp(2), 0, dp(2), 0)
                    })
                }
                keysBox.addView(keycapView(key))
            }
            rowView.addView(keysBox)
            rowView.addView(TextView(activity).apply {
                text = row.label
                textSize = 10.5f
                setTextColor(textPrimary)
                setLineSpacing(0f, 1.08f)
                maxLines = 2
                layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
            })
            column.addView(rowView, LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        }
    }

    private fun keycapView(text: String): TextView = TextView(activity).apply {
        this.text = text
        textSize = 9.5f
        setTextColor(0xFFF2F5FA.toInt())
        typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
        gravity = Gravity.CENTER
        includeFontPadding = false
        setPadding(dp(5), dp(3), dp(5), dp(3))
        background = rounded(0x3DFFFFFF, 6f, 0x59FFFFFF, 1f)
    }

    private fun iconView(resId: Int, sizeDp: Int, tint: Int): ImageView =
        ImageView(activity).apply {
            setImageResource(resId)
            imageTintList = ColorStateList.valueOf(tint)
            scaleType = ImageView.ScaleType.FIT_CENTER
            layoutParams = LinearLayout.LayoutParams(dp(sizeDp), dp(sizeDp))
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
        refreshOskChips()
        refreshDockDot()
        refreshKeyboardHandleVisibility()
    }

    fun setKeyboardVisible(visible: Boolean) {
        keyboardVisible = visible
        refreshQuickChips()
        refreshOskChips()
        refreshKeyboardHandleVisibility()
    }

    fun setKeysVisible(visible: Boolean) {
        keysVisible = visible
        prefs.edit().putBoolean("keys_visible", visible).apply()
        applyKeysVisibility()
        refreshQuickChips()
        if (visible) {
            keysPanel.post {
                measureKeysPanel()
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

    fun setKeyCaptureState(
        locked: Boolean,
        nativeCapture: Boolean,
        serviceEnabled: Boolean,
        captureActive: Boolean,
    ) {
        keysLocked = locked
        keyCaptureNative = nativeCapture
        keyCaptureServiceEnabled = serviceEnabled
        keyCaptureActive = captureActive
        refreshKeyCaptureStatus()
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
        if (outputCard.visibility == View.VISIBLE) outputScroll.scrollTo(0, 0)
    }

    fun hideOutput() {
        outputCard.visibility = View.GONE
        updateGestureExclusion()
    }

    fun onDisplayChanged() {
        closeMenu()
        hideShortcuts()
        onDisplayMetricsChanged()
    }

    fun onDisplayMetricsChanged() {
        keysPanel.post {
            if (keysVisible) {
                measureKeysPanel()
                positionKeysPanel()
            }
            layoutOverlay()
        }
    }

    fun openMenu() {
        if (root.width == 0 || root.height == 0) return
        hideShortcuts()
        menuOpen = true
        menuLayer.visibility = View.VISIBLE
        positionMenu()
        updateGestureExclusion()
    }

    fun openShortcuts() {
        if (root.width == 0 || root.height == 0) return
        closeMenu()
        shortcutsVisible = true
        shortcutsPanel.visibility = View.VISIBLE
        shortcutsPanel.post {
            positionShortcutsPanel()
            updateGestureExclusion()
        }
    }

    fun hideShortcuts() {
        if (!shortcutsVisible) return
        shortcutsVisible = false
        shortcutsPanel.visibility = View.GONE
        updateGestureExclusion()
    }

    private fun toggleShortcuts() {
        if (shortcutsVisible) hideShortcuts() else openShortcuts()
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
    /* Keyboard config gating & hint toast                                 */
    /* ------------------------------------------------------------------ */

    private fun keyboardConfigAllowed(): Boolean = sessionRunning && keyboardVisible

    private fun showKeyboardHint() {
        val message = if (!sessionRunning) {
            "Start the session and enable the keyboard to change these settings."
        } else {
            "Enable the keyboard to change these settings."
        }
        showHint(message)
    }

    private fun showHint(message: String) {
        Log.i(ImageManager.TAG, "hint: $message")
        hintHideRunnable?.let { uiHandler.removeCallbacks(it) }
        hintToast.animate().cancel()
        hintToast.text = message
        hintToast.visibility = View.VISIBLE
        hintToast.alpha = 0f
        hintToast.translationY = dp(12).toFloat()
        hintToast.animate()
            .alpha(1f)
            .translationY(0f)
            .setDuration(180)
            .start()
        val hide = Runnable {
            hintToast.animate()
                .alpha(0f)
                .translationY(dp(8).toFloat())
                .setDuration(220)
                .withEndAction { hintToast.visibility = View.GONE }
                .start()
        }
        hintHideRunnable = hide
        uiHandler.postDelayed(hide, 2000)
    }

    /* ------------------------------------------------------------------ */
    /* Layout & positioning                                                */
    /* ------------------------------------------------------------------ */

    private fun layoutOverlay() {
        if (root.width == 0 || root.height == 0) return
        positionDock()
        if (keysVisible) {
            measureKeysPanel()
            positionKeysPanel()
        }
        positionKeyboardHandle()
        positionOutputCard()
        if (shortcutsVisible) positionShortcutsPanel()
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
        if (shortcutsVisible) add(shortcutsPanel)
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
                        lp.leftMargin = (dockStartLeft + dx.toInt()).coerceIn(0, max(0, root.width - w))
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
        val maxH = (parentH * 0.96f).toInt()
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

    private fun keysPanelWidth(): Int = min(dp(320), max(dp(180), root.width - dp(16)))

    private fun measureKeysPanel() {
        if (root.width == 0) return
        val panelW = keysPanelWidth()
        keysPanel.measure(
            View.MeasureSpec.makeMeasureSpec(panelW, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(root.height, View.MeasureSpec.AT_MOST))
    }

    private fun positionKeysPanel() {
        val parentW = root.width
        val parentH = root.height
        if (parentW == 0 || parentH == 0) return
        val panelW = keysPanelWidth()
        val panelH = if (keysPanel.measuredHeight > 0) keysPanel.measuredHeight else dp(280)
        val lp = keysPanel.layoutParams as FrameLayout.LayoutParams
        lp.width = panelW
        lp.height = ViewGroup.LayoutParams.WRAP_CONTENT
        lp.gravity = Gravity.TOP or Gravity.START
        val xFrac = prefs.getFloat("keys_x_frac", -1f)
        val yFrac = prefs.getFloat("keys_y_frac", -1f)
        val x = if (xFrac < 0f) (parentW - panelW) / 2 else (parentW * xFrac).roundToInt()
        val y = if (yFrac < 0f) dp(12) else (parentH * yFrac).roundToInt()
        lp.leftMargin = x.coerceIn(0, max(0, parentW - panelW))
        lp.topMargin = y.coerceIn(0, max(0, parentH - panelH))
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
                    lp.leftMargin = (keysStartLeft + dx).coerceIn(0, max(0, root.width - keysPanel.width))
                    lp.topMargin = (keysStartTop + dy).coerceIn(0, max(0, root.height - keysPanel.height))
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
        val floatingNow = oskFloating
        kbMoveBtn.visibility = if (floatingNow) View.VISIBLE else View.GONE
        val pillW = if (floatingNow) dp(88) else dp(44)
        val pillH = dp(38)
        val gx = (kbGeomX * guestToScreenX).roundToInt()
        val gy = (kbGeomY * guestToScreenY).roundToInt()
        val gw = (kbGeomW * guestToScreenX).roundToInt()
        val x: Int
        val y: Int
        if (floatingNow) {
            x = gx + gw / 2 - pillW / 2
            // Fully above the keyboard top edge, not overlapping the keys.
            y = gy - pillH - dp(4)
        } else {
            x = gx + gw - pillW - dp(8)
            y = gy - pillH - dp(4)
        }
        val lp = kbHandle.layoutParams as FrameLayout.LayoutParams
        lp.width = pillW
        lp.height = pillH
        lp.gravity = Gravity.TOP or Gravity.START
        lp.leftMargin = x.coerceIn(0, max(0, root.width - pillW))
        lp.topMargin = y.coerceIn(0, max(0, root.height - pillH))
        kbHandle.layoutParams = lp
    }

    private fun refreshKeyboardHandleVisibility() {
        val show = keyboardVisible && sessionRunning && kbGeomW > 0
        kbHandle.visibility = if (show) View.VISIBLE else View.GONE
        if (show) positionKeyboardHandle()
        updateGestureExclusion()
    }

    private fun attachKeyboardDragHandle(handle: View) {
        handle.setOnTouchListener { _, ev ->
            when (ev.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    if (kbGeomW <= 0 || root.width == 0 || !oskFloating) return@setOnTouchListener false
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
                    val dx = ((ev.rawX - kbDownRawX) / guestToScreenX).roundToInt()
                    val dy = ((ev.rawY - kbDownRawY) / guestToScreenY).roundToInt()
                    val logicalW = (root.width / guestToScreenX).roundToInt()
                    val logicalH = (root.height / guestToScreenY).roundToInt()
                    kbGeomX = (kbStartX + dx).coerceIn(0, max(0, logicalW - kbGeomW))
                    kbGeomY = (kbStartY + dy).coerceIn(0, max(0, logicalH - kbGeomH))
                    positionKeyboardHandle()
                    updateGestureExclusion()
                    listener.onKeyboardMoved(kbGeomX, kbGeomY, false)
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    if (!kbHandleDragging) return@setOnTouchListener false
                    kbHandleDragging = false
                    handle.alpha = 1f
                    val logicalW = root.width / guestToScreenX
                    val logicalH = root.height / guestToScreenY
                    if (logicalW > 0f && logicalH > 0f) {
                        prefs.edit()
                            .putFloat("osk_float_x_frac", kbGeomX / logicalW)
                            .putFloat("osk_float_y_frac", kbGeomY / logicalH)
                            .apply()
                    }
                    listener.onKeyboardMoved(kbGeomX, kbGeomY, true)
                    true
                }
                else -> false
            }
        }
    }

    private fun positionShortcutsPanel() {
        if (!shortcutsVisible || root.width == 0 || root.height == 0) return
        val cardW = min(dp(900), root.width - dp(32))
        val maxH = (root.height * 0.9f).toInt()
        shortcutsPanel.measure(
            View.MeasureSpec.makeMeasureSpec(cardW, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(maxH, View.MeasureSpec.AT_MOST))
        val h = shortcutsPanel.measuredHeight.coerceIn(dp(160), maxH)
        val lp = shortcutsPanel.layoutParams as FrameLayout.LayoutParams
        lp.width = cardW
        lp.height = h
        lp.gravity = Gravity.CENTER
        lp.leftMargin = 0
        lp.topMargin = 0
        shortcutsPanel.layoutParams = lp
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
        startStopChip.setIcon(if (sessionRunning || sessionStopping) R.drawable.ic_stop else R.drawable.ic_play)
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
        lockKeysChip.setActive(keysLocked)
        lockKeysChip.contentDescription = if (keysLocked) {
            "Lock keys: locked to Linux"
        } else {
            "Lock keys: Android shortcuts enabled"
        }
        refreshKeyCaptureStatus()
    }

    private fun refreshKeyCaptureStatus() {
        lockKeysChip.setActive(keysLocked)
        lockKeysChip.contentDescription = if (keysLocked) {
            "Lock keys: locked to Linux"
        } else {
            "Lock keys: Android shortcuts enabled"
        }
        when {
            !keysLocked -> {
                keyCaptureStatus.text = "Lock keys off — Android keeps its system shortcuts."
                keyCaptureStatus.setTextColor(textSecondary)
                keyCaptureStatus.background = null
                keyCaptureStatus.isClickable = false
                keyCaptureStatus.setOnClickListener(null)
            }
            keyCaptureActive || keyCaptureNative || keyCaptureServiceEnabled -> {
                val via = if (keyCaptureNative) "window capture" else "accessibility capture"
                keyCaptureStatus.text = "Physical keyboard captured for Linux ($via)."
                keyCaptureStatus.setTextColor(0xFF9FE3C0.toInt())
                keyCaptureStatus.background = rounded(0x2612A36A, 10f, 0x3312A36A, 1f)
                keyCaptureStatus.isClickable = false
                keyCaptureStatus.setOnClickListener(null)
            }
            else -> {
                keyCaptureStatus.text =
                    "Keyboard capture off — tap to enable in Accessibility."
                keyCaptureStatus.setTextColor(0xFFFFD08A.toInt())
                keyCaptureStatus.background = ripple(
                    rounded(0x33F5A524, 10f, 0x66F5A524, 1f),
                )
                keyCaptureStatus.isClickable = true
                keyCaptureStatus.setOnClickListener { listener.onRequestKeyCaptureSetup() }
            }
        }
    }

    private fun refreshOskChips() {
        val allowed = keyboardConfigAllowed()
        val dim = !allowed
        for ((mode, chip) in modeChips) {
            chip.setActive(mode == oskMode)
            chip.setDimmed(dim)
        }
        for ((size, chip) in sizeChips) {
            chip.setActive(size == oskSize)
            chip.setDimmed(dim)
        }
        placementDockedChip.setActive(!oskFloating)
        placementDockedChip.setDimmed(dim)
        placementFloatingChip.setActive(oskFloating)
        placementFloatingChip.setDimmed(dim)
        splitRow.visibility = if (oskMode == "split") View.VISIBLE else View.GONE
        updatingSplitSeek = true
        splitSeek.progress = (oskSplitGap - 8).coerceIn(0, splitSeek.max)
        updatingSplitSeek = false
        splitValue.text = "$oskSplitGap%"
        splitRow.alpha = if (dim) 0.5f else 1f
        splitSeek.isEnabled = allowed
    }

    fun setDisplayState(resW: Int, resH: Int, scalePct: Int) {
        displayResW = resW
        displayResH = resH
        displayScalePct = normalizeDisplayScalePct(scalePct)
        refreshDisplayChips()
    }

    fun setGuestToScreenScale(scaleX: Float, scaleY: Float) {
        if (scaleX <= 0f || scaleY <= 0f) return
        guestToScreenX = scaleX
        guestToScreenY = scaleY
        if (kbGeomW > 0) {
            positionKeyboardHandle()
            updateGestureExclusion()
        }
    }

    private fun refreshDisplayChips() {
        for ((key, chip) in resChips) {
            chip.setActive(key.first == displayResW && key.second == displayResH)
        }
        for ((pct, chip) in scaleChips) {
            chip.setActive(pct == displayScalePct)
        }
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
        setPadding(0, dp(9), 0, dp(2))
    }

    private fun hintLabel(text: String): TextView = TextView(activity).apply {
        this.text = text
        textSize = 10f
        setTextColor(textSecondary)
        setPadding(dp(4), dp(5), dp(4), 0)
    }

    private fun actionRow(
        label: String,
        iconRes: Int,
        dangerText: Boolean = false,
        onClick: () -> Unit,
    ): TextView = TextView(activity).apply {
        text = label
        textSize = 13f
        val fg = if (dangerText) 0xFFFF8A8A.toInt() else textPrimary
        setTextColor(fg)
        typeface = Typeface.create("sans-serif", Typeface.NORMAL)
        gravity = Gravity.CENTER_VERTICAL
        setPadding(dp(10), 0, dp(10), 0)
        minHeight = dp(36)
        layoutParams = LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, dp(36)).apply { topMargin = dp(1) }
        setCompoundDrawablesRelativeWithIntrinsicBounds(iconRes, 0, 0, 0)
        compoundDrawablePadding = dp(12)
        compoundDrawableTintList = ColorStateList.valueOf(fg)
        background = ripple(rounded(0x14FFFFFF, 10f))
        setOnClickListener { onClick() }
    }

    /** Create a styled extra-keys button for the floating keys panel. */
    fun createKeyButton(label: String): TextView = TextView(activity).apply {
        text = label
        textSize = 12.5f
        setTextColor(0xFFE8EDF6.toInt())
        typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
        isAllCaps = false
        gravity = Gravity.CENTER
        minWidth = 0
        minimumWidth = 0
        includeFontPadding = false
        setPadding(dp(4), 0, dp(4), 0)
        background = ripple(rounded(keyIdle, 10f, keyBorder, 1f))
    }

    /** Add one grid row of keys to the floating extra-keys panel. */
    fun addKeysRow(keys: List<TextView>, weights: List<Float>? = null) {
        val row = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        keys.forEachIndexed { i, b ->
            val weight = weights?.getOrNull(i) ?: 1f
            val lp = LinearLayout.LayoutParams(0, dp(40), weight)
            lp.setMargins(dp(3), dp(3), dp(3), dp(3))
            b.layoutParams = lp
            row.addView(b)
        }
        keysBody.addView(row, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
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
        private var iconRes: Int? = null,
    ) : TextView(context) {
        private var active = false
        private var filledColor: Int? = null
        private var enabledState = true
        private var dimmed = false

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
                setPadding(dp(5), 0, dp(5), 0)
                layoutParams = LinearLayout.LayoutParams(dp(32), dp(30))
            } else if (small) {
                setPadding(dp(5), 0, dp(5), 0)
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
            active = false
            style()
        }

        fun setDimmed(value: Boolean) {
            dimmed = value
            style()
        }

        fun setIcon(resId: Int?) {
            iconRes = resId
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
            val icon = iconRes
            if (icon != null) {
                setCompoundDrawablesRelativeWithIntrinsicBounds(icon, 0, 0, 0)
                compoundDrawablePadding = if (text.isNullOrEmpty()) 0 else dp(4)
                compoundDrawableTintList = ColorStateList.valueOf(fg)
            } else {
                setCompoundDrawablesRelativeWithIntrinsicBounds(0, 0, 0, 0)
            }
            alpha = when {
                dimmed -> 0.42f
                !enabledState -> 0.7f
                else -> 1f
            }
        }
    }

    /** Four-arrow move handle drawn without relying on font glyph coverage. */
    private class MoveHandleView(context: Context) : View(context) {
        private val density = resources.displayMetrics.density
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = 0xFFE8EDF6.toInt()
            style = Paint.Style.STROKE
            strokeWidth = 1.8f * density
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
            val arm = 3.8f * density
            val arrow = 2.8f * density
            canvas.drawLine(cx - arm, cy, cx + arm, cy, paint)
            canvas.drawLine(cx, cy - arm, cx, cy + arm, paint)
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

private data class ShortcutSpec(val keys: List<String>, val label: String)

internal fun normalizeDisplayScalePct(pct: Int): Int {
    val allowed = listOf(100, 125, 133, 160, 200)
    return allowed.minByOrNull { kotlin.math.abs(it - pct) } ?: 100
}
