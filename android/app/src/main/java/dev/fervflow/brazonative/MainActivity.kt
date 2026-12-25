// SPDX-License-Identifier: GPL-3.0-only
package dev.fervflow.brazonative

import android.app.Activity
import android.app.AlertDialog
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.res.Configuration
import android.graphics.Color
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.system.Os
import android.util.Log
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import java.io.File
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.nio.file.StandardOpenOption
import java.util.concurrent.Executors
import kotlin.math.roundToInt

/**
 * Gate 2 main UI: a full-screen SurfaceView hosting the app's Wayland display
 * server, a compact top status bar, an extra-keys overlay (with sticky
 * modifiers) and a Gate 1-visible log panel. Gate 1 automation intents remain
 * supported:
 *   --ez import true
 *   --es command "<shell command>" | --es script_file <file>
 *   --es result <file> --el timeout_ms <n>
 * and Gate 2 session intents:
 *   --ez start_session true [--es session_cmd "<guest command>"]
 *   [--es session_log <file>] [--es result <file>]
 *   --ez stop_session true
 */
class MainActivity : Activity(), SurfaceHolder.Callback {

    private lateinit var manager: ImageManager
    private lateinit var prefs: SharedPreferences
    private lateinit var overlay: ShellOverlay
    private lateinit var surfaceView: SurfaceView

    private val worker = Executors.newSingleThreadExecutor { r ->
        Thread(r, "BrazoNativeWorker").apply { isDaemon = true }
    }
    private val mainHandler = Handler(Looper.getMainLooper())

    private val stickyModifiers = linkedMapOf<Int, Boolean>()
    private val stickyButtons = mutableMapOf<Int, TextView>()
    private var displayStarted = false
    private var surfaceAttached = false
    private var surfaceReady = false
    private var sessionRunning = false
    private var sessionStopping = false
    private var sessionHandle: GuestSession.Handle? = null
    private var sessionGeneration = 0
    private var audioStarted = false
    private var oskMode = "full"
    private var oskSize = "normal"
    private var oskFloating = false
    private var oskSplitGap = 32
    private var oskVisible = false
    private var keysLocked = true
    private var keyServiceEnabled = false
    private var oskCtlChannel: FileChannel? = null
    private var outputW = 2560
    private var outputH = 1600
    private var displayResW = 2560
    private var displayResH = 1600
    private var displayScalePct = 100

    private var clipboardManager: ClipboardManager? = null
    private val clipboardListener = ClipboardManager.OnPrimaryClipChangedListener {
        onAndroidClipboardChanged()
    }
    @Volatile private var clipboardPolling = true
    @Volatile private var lastAndroidClip: String? = null
    @Volatile private var lastObservedGuestFile: String? = null
    private val maxClipboardChars = 1_000_000

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        if (android.os.Build.VERSION.SDK_INT >= 30) {
            window.setDecorFitsSystemWindows(false)
        }
        manager = ImageManager(this)
        manager.recoverInterruptedUpdate()?.let { Log.i(ImageManager.TAG, it) }

        buildUi()
        KeyCapture.attachWindow(window)
        KeyCapture.serviceStateListener = {
            mainHandler.post { if (!isFinishing) updateKeyCaptureState() }
        }
        keyServiceEnabled = isKeyServiceEnabled()
        KeyCapture.updateState(keysLocked, sessionRunning, false, keyServiceEnabled)
        updateKeyCaptureState()
        startDisplayServer()
        clipboardManager = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
        clipboardManager?.addPrimaryClipChangedListener(clipboardListener)
        startClipboardWatcher()
        refreshStatus()
        handleIntent(intent)
    }

    override fun onResume() {
        super.onResume()
        autoEnableKeyServiceIfAllowed()
        updateKeyCaptureState()
    }

    override fun onPause() {
        KeyCapture.updateState(keysLocked, sessionRunning, false, keyServiceEnabled)
        super.onPause()
    }

    /* ------------------------------------------------------------------ */
    /* UI                                                                  */
    /* ------------------------------------------------------------------ */

    private fun buildUi() {
        prefs = getSharedPreferences("brazo", MODE_PRIVATE)
        oskMode = prefs.getString("osk_mode", "full") ?: "full"
        oskSize = prefs.getString("osk_size", "normal") ?: "normal"
        oskFloating = prefs.getBoolean("osk_float", false)
        oskSplitGap = prefs.getInt("osk_split_gap", 32).coerceIn(8, 48)
        keysLocked = prefs.getBoolean("keys_locked", true)
        displayResW = prefs.getInt("display_res_w", 2560)
        displayResH = prefs.getInt("display_res_h", 1600)
        displayScalePct = normalizeDisplayScalePct(prefs.getInt("display_scale_pct", 100))

        val root = FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
        }
        val surfaceHolder = SurfaceView(this).also { surfaceView = it }.holder
        surfaceHolder.addCallback(this)
        surfaceView.setOnTouchListener { _, ev ->
            handleTouch(ev)
            true
        }
        root.addView(surfaceView, FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))

        overlay = ShellOverlay(this, root, prefs, object : ShellOverlay.Listener {
            override fun onToggleKeyboard() = toggleOsk()
            override fun onCloseKeyboard() { if (oskVisible) toggleOsk() }
            override fun onStartStop() {
                if (sessionRunning) stopSession() else startSession(null, null, null)
            }
            override fun onOskConfigChanged(mode: String, size: String, floating: Boolean) =
                setOskConfig(mode, size, floating)
            override fun onSplitGapChanged(gapPercent: Int, finished: Boolean) {
                oskSplitGap = gapPercent
                prefs.edit().putInt("osk_split_gap", gapPercent).apply()
                sendOskControl("gap $gapPercent")
                if (finished) {
                    val (lw, lh) = logicalOutputSizeInt()
                    val pos = currentFloatPos(lw, lh)
                    worker.execute {
                        writeOskConfFile(oskMode, oskSize, oskFloating, pos[0], pos[1], oskSplitGap)
                    }
                }
            }
            override fun onDisplayResolutionChanged(width: Int, height: Int) {
                displayResW = width
                displayResH = height
                writeDisplayConf()
                val (w, h) = effectiveOutputSize()
                val oldGeom = readOskGeometryFile()
                if (w != outputW || h != outputH) {
                    outputW = w
                    outputH = h
                    if (displayStarted) DisplayServer.setOutputSize(w, h)
                }
                overlay.setDisplayState(displayResW, displayResH, displayScalePct)
                updateOverlayDisplayMapping()
                overlay.onDisplayMetricsChanged()
                if (sessionRunning && oskVisible) refreshOskGeometryAfter(oldGeom, 700L)
            }
            override fun onDisplayScaleChanged(percent: Int) {
                displayScalePct = percent
                writeDisplayConf()
                overlay.setDisplayState(displayResW, displayResH, displayScalePct)
                updateOverlayDisplayMapping()
                overlay.onDisplayMetricsChanged()
                if (!sessionRunning) return
                val oldGeom = readOskGeometryFile()
                val kbVisible = oskVisible
                worker.execute {
                    val r = GuestRunner.run(manager, "exec /usr/local/bin/brazo-display-apply", 6_000L)
                    if (r.exitCode != 0 || r.timedOut) {
                        val reason = r.stderr.trim().ifEmpty {
                            if (r.timedOut) "timed out" else "exit ${r.exitCode}"
                        }
                        Log.w(ImageManager.TAG, "display scale apply failed ($reason)")
                    }
                    val geom = if (kbVisible) waitOskGeometryChanged(oldGeom, 3_000L) else null
                    mainHandler.post {
                        if (isFinishing) return@post
                        overlay.setDisplayState(displayResW, displayResH, displayScalePct)
                        updateOverlayDisplayMapping()
                        if (geom != null && sessionRunning) {
                            overlay.updateKeyboardGeometry(geom[0], geom[1], geom[2], geom[3])
                        }
                        overlay.onDisplayMetricsChanged()
                    }
                }
            }
            override fun onImportImage() = runMenuImport()
            override fun onDownloadImage() = promptDownloadUrl()
            override fun onRollbackImage() = runMenuRollback()
            override fun onExportLogs() = runMenuExportLogs()
            override fun onShowStorage() = runMenuStorage()
            override fun onEraseHome() = confirmEraseHome()
            override fun onKeyboardMoved(x: Int, y: Int, finished: Boolean) {
                sendOskControl("move $x $y")
                if (finished) {
                    worker.execute { writeOskConfFile(oskMode, oskSize, oskFloating, x, y, oskSplitGap) }
                }
            }
            override fun onKeysLockChanged(locked: Boolean) {
                keysLocked = locked
                prefs.edit().putBoolean("keys_locked", locked).apply()
                if (locked) {
                    enableKeyServiceIfPossible(openSettingsIfNeeded = true)
                }
                updateKeyCaptureState()
            }
            override fun onRequestKeyCaptureSetup() {
                enableKeyServiceIfPossible(openSettingsIfNeeded = true)
            }
        })
        overlay.setOskConfig(oskMode, oskSize, oskFloating)
        overlay.setDisplayState(displayResW, displayResH, displayScalePct)
        overlay.setStatusText(getString(R.string.wp0_placeholder))
        buildExtraKeys()
        setContentView(root)
    }

    /* ------------------------------------------------------------------ */
    /* Physical keyboard capture                                           */
    /* ------------------------------------------------------------------ */

    private fun keyServiceComponent(): String = "$packageName/${BrazoKeyService::class.java.name}"

    private fun enabledAccessibilityServices(): String =
        Settings.Secure.getString(contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES) ?: ""

    private fun isKeyServiceEnabled(): Boolean {
        val enabled = enabledAccessibilityServices()
        val full = keyServiceComponent()
        val short = "$packageName/.${BrazoKeyService::class.java.simpleName}"
        val listed = enabled.split(':').any { it == full || it == short }
        val accessibilityOn = Settings.Secure.getInt(
            contentResolver, Settings.Secure.ACCESSIBILITY_ENABLED, 0,
        ) == 1
        return listed && accessibilityOn
    }

    private fun autoEnableKeyServiceIfAllowed() {
        keyServiceEnabled = isKeyServiceEnabled()
        if (!keysLocked || KeyCapture.nativeSupported || keyServiceEnabled) return
        if (writeKeyServiceEnabled()) {
            keyServiceEnabled = isKeyServiceEnabled()
            Log.i(ImageManager.TAG, "key capture accessibility service auto-enabled")
        }
    }

    private fun enableKeyServiceIfPossible(openSettingsIfNeeded: Boolean): Boolean {
        keyServiceEnabled = isKeyServiceEnabled()
        if (KeyCapture.nativeSupported || keyServiceEnabled) {
            updateKeyCaptureState()
            return true
        }
        if (writeKeyServiceEnabled()) {
            keyServiceEnabled = isKeyServiceEnabled()
            Log.i(ImageManager.TAG, "key capture accessibility service enabled via WRITE_SECURE_SETTINGS")
            updateKeyCaptureState()
            return true
        }
        updateKeyCaptureState()
        if (openSettingsIfNeeded) {
            Toast.makeText(
                this,
                "Enable Brazo key capture under Accessibility settings",
                Toast.LENGTH_LONG,
            ).show()
            try {
                startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
            } catch (e: Exception) {
                Log.w(ImageManager.TAG, "cannot open Accessibility settings: ${e.message}")
            }
        }
        return false
    }

    private fun writeKeyServiceEnabled(): Boolean {
        return try {
            val full = keyServiceComponent()
            val short = "$packageName/.${BrazoKeyService::class.java.simpleName}"
            val current = enabledAccessibilityServices()
            val entries = current.split(':').filter { it.isNotBlank() }.toMutableList()
            if (entries.none { it == full || it == short }) entries.add(full)
            val updated = entries.joinToString(":")
            if (updated != current) {
                Settings.Secure.putString(
                    contentResolver,
                    Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
                    updated,
                )
            }
            Settings.Secure.putString(contentResolver, Settings.Secure.ACCESSIBILITY_ENABLED, "1")
            true
        } catch (e: SecurityException) {
            Log.i(ImageManager.TAG, "WRITE_SECURE_SETTINGS not granted; use Accessibility settings")
            false
        } catch (e: Exception) {
            Log.w(ImageManager.TAG, "enabling key capture service failed: ${e.message}")
            false
        }
    }

    private fun updateKeyCaptureState() {
        keyServiceEnabled = isKeyServiceEnabled()
        val focused = hasWindowFocus() && !isFinishing
        KeyCapture.updateState(keysLocked, sessionRunning, focused, keyServiceEnabled)
        if (::overlay.isInitialized) {
            overlay.setKeyCaptureState(
                locked = keysLocked,
                nativeCapture = KeyCapture.nativeSupported,
                serviceEnabled = keyServiceEnabled,
                captureActive = KeyCapture.captureActive,
            )
        }
    }

    private fun buildExtraKeys() {
        overlay.addKeysRow(listOf(
            addStickyKey("Ctrl", KeyMap.KEY_LEFTCTRL),
            addStickyKey("Alt", KeyMap.KEY_LEFTALT),
            addStickyKey("Shift", KeyMap.KEY_LEFTSHIFT),
            addStickyKey("Super", KeyMap.KEY_LEFTMETA),
        ))
        overlay.addKeysRow(listOf(
            addTapKey("Esc", KeyMap.KEY_ESC),
            addTapKey("Tab", KeyMap.KEY_TAB),
            addTapKey("Bksp", KeyMap.KEY_BACKSPACE),
            addTapKey("Enter", KeyMap.KEY_ENTER),
        ))
        overlay.addKeysRow(listOf(
            addTapKey("←", KeyMap.KEY_LEFT),
            addTapKey("↑", KeyMap.KEY_UP),
            addTapKey("↓", KeyMap.KEY_DOWN),
            addTapKey("→", KeyMap.KEY_RIGHT),
        ))
        overlay.addKeysRow(listOf(
            addTapKey("Home", KeyMap.KEY_HOME),
            addTapKey("End", KeyMap.KEY_END),
            addTapKey("PgUp", KeyMap.KEY_PAGEUP),
            addTapKey("PgDn", KeyMap.KEY_PAGEDOWN),
        ))
        val oskButton = makeKeyButton("OSK")
        oskButton.setOnClickListener { toggleOsk() }
        overlay.addKeysRow(listOf(
            addTapKey("Del", KeyMap.KEY_DELETE),
            addTapKey("F11", KeyMap.KEY_F11),
            oskButton,
        ), listOf(2f, 1f, 1f))
    }

    private fun setOskConfig(mode: String, size: String, floating: Boolean) {
        oskMode = mode
        oskSize = size
        oskFloating = floating
        prefs.edit()
            .putString("osk_mode", mode)
            .putString("osk_size", size)
            .putBoolean("osk_float", floating)
            .apply()
        overlay.setOskConfig(mode, size, floating)
        val (lw, lh) = logicalOutputSizeInt()
        val pos = currentFloatPos(lw, lh)
        val placement = if (floating) "float" else "docked"
        val fx = pos[0]
        val fy = pos[1]
        worker.execute {
            writeOskConfFile(mode, size, floating, fx, fy, oskSplitGap)
            val r = GuestRunner.run(
                manager,
                "exec /usr/local/bin/brazo-osk-config $mode $size $placement $fx $fy $oskSplitGap",
                5_000L,
            )
            val ok = r.exitCode == 0 && !r.timedOut
            if (ok) writeOskConfFile(mode, size, floating, fx, fy, oskSplitGap)
            var geom: IntArray? = null
            if (ok && oskVisible) geom = waitOskGeometry()
            val message = if (ok) {
                "Keyboard: $mode / $size / " + if (floating) "floating" else "docked"
            } else {
                "Keyboard options failed: ${r.stderr.trim().ifEmpty { "exit ${r.exitCode}" }}"
            }
            if (!ok) Log.w(ImageManager.TAG, message)
            if (ok) Log.i(ImageManager.TAG, message)
            mainHandler.post {
                if (isFinishing) return@post
                if (geom != null && sessionRunning) {
                    overlay.updateKeyboardGeometry(geom[0], geom[1], geom[2], geom[3])
                }
                if (ok && sessionRunning && oskVisible) syncOskMods()
                Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
            }
        }
    }

    private fun currentFloatPos(width: Int, height: Int): IntArray {
        val xf = prefs.getFloat("osk_float_x_frac", 0.14f)
        val yf = prefs.getFloat("osk_float_y_frac", 0.68f)
        return intArrayOf(
            (width * xf).toInt().coerceAtLeast(0),
            (height * yf).toInt().coerceAtLeast(0),
        )
    }

    private fun isLandscapeDisplay(): Boolean {
        val dm = resources.displayMetrics
        return dm.widthPixels >= dm.heightPixels
    }

    private fun effectiveOutputSize(): Pair<Int, Int> =
        if (isLandscapeDisplay()) displayResW to displayResH else displayResH to displayResW

    private fun displayScale(): Float = displayScalePct / 100f

    private fun logicalOutputSize(): Pair<Float, Float> {
        val s = displayScale()
        return (outputW / s) to (outputH / s)
    }

    private fun logicalOutputSizeInt(): Pair<Int, Int> {
        val (w, h) = logicalOutputSize()
        return maxOf(1, w.roundToInt()) to maxOf(1, h.roundToInt())
    }

    private fun displayScaleString(): String = when (displayScalePct) {
        100 -> "1.0"
        125 -> "1.25"
        133 -> "1.3333333333"
        160 -> "1.6"
        200 -> "2.0"
        else -> String.format(java.util.Locale.US, "%.4f", displayScalePct / 100f)
    }

    private fun writeDisplayConf() {
        try {
            File(runDir(), "display.conf").writeText(
                "WIDTH=$displayResW\nHEIGHT=$displayResH\nSCALE=${displayScaleString()}\n",
            )
        } catch (e: Exception) {
            Log.w(ImageManager.TAG, "write display.conf failed: ${e.message}")
        }
    }

    private fun syncOutputSizeForOrientation(): Boolean {
        val (w, h) = effectiveOutputSize()
        if (w == outputW && h == outputH) return false
        outputW = w
        outputH = h
        if (displayStarted) DisplayServer.setOutputSize(w, h)
        return true
    }

    private fun updateOverlayDisplayMapping() {
        if (!::overlay.isInitialized) return
        val (lw, lh) = logicalOutputSize()
        if (lw <= 0f || lh <= 0f) return
        val sw = if (surfaceView.width > 0) surfaceView.width else resources.displayMetrics.widthPixels
        val sh = if (surfaceView.height > 0) surfaceView.height else resources.displayMetrics.heightPixels
        overlay.setGuestToScreenScale(sw / lw, sh / lh)
    }

    private fun writeOskConfFile(mode: String, size: String, floating: Boolean, x: Int, y: Int, gap: Int) {
        try {
            val f = File(runDir(), "osk.conf")
            f.writeText(
                "MODE=$mode\nSIZE=$size\nFLOAT=${if (floating) 1 else 0}\n" +
                    "FLOAT_X=$x\nFLOAT_Y=$y\nSPLIT_GAP=$gap\n",
            )
        } catch (e: Exception) {
            Log.w(ImageManager.TAG, "write osk.conf failed: ${e.message}")
        }
    }

    private fun readOskGeometryFile(): IntArray? {
        val f = File(runDir(), "osk.geom")
        if (!f.isFile) return null
        return try {
            val m = f.readLines().mapNotNull { line ->
                val i = line.indexOf('=')
                if (i <= 0) null else line.substring(0, i).trim() to line.substring(i + 1).trim()
            }.toMap()
            val x = m["x"]?.toIntOrNull() ?: return null
            val y = m["y"]?.toIntOrNull() ?: return null
            val w = m["w"]?.toIntOrNull() ?: return null
            val h = m["h"]?.toIntOrNull() ?: return null
            if (w <= 0 || h <= 0) return null
            intArrayOf(x, y, w, h)
        } catch (_: Exception) {
            null
        }
    }

    private fun waitOskGeometry(timeoutMs: Long = 2_000L): IntArray? {
        val deadline = SystemClock.uptimeMillis() + timeoutMs
        while (true) {
            readOskGeometryFile()?.let { return it }
            if (SystemClock.uptimeMillis() >= deadline) return null
            try {
                Thread.sleep(80)
            } catch (_: InterruptedException) {
                return null
            }
        }
    }

    private fun waitOskGeometryChanged(previous: IntArray?, timeoutMs: Long): IntArray? {
        val deadline = SystemClock.uptimeMillis() + timeoutMs
        var last: IntArray? = null
        while (true) {
            val g = readOskGeometryFile()
            if (g != null) {
                last = g
                if (previous == null || !g.contentEquals(previous)) return g
            }
            if (SystemClock.uptimeMillis() >= deadline) return last
            try {
                Thread.sleep(80)
            } catch (_: InterruptedException) {
                return last
            }
        }
    }

    private fun refreshOskGeometryAfter(previous: IntArray?, delayMs: Long = 0L) {
        worker.execute {
            if (delayMs > 0L) {
                try {
                    Thread.sleep(delayMs)
                } catch (_: InterruptedException) {
                    return@execute
                }
            }
            val geom = waitOskGeometryChanged(previous, 3_000L) ?: return@execute
            mainHandler.post {
                if (!isFinishing && sessionRunning) {
                    overlay.updateKeyboardGeometry(geom[0], geom[1], geom[2], geom[3])
                }
            }
        }
    }

    private fun refreshOskGeometry(delayMs: Long = 0L) {
        worker.execute {
            if (delayMs > 0L) {
                try {
                    Thread.sleep(delayMs)
                } catch (_: InterruptedException) {
                    return@execute
                }
            }
            val geom = waitOskGeometry(1_200L) ?: return@execute
            mainHandler.post {
                if (!isFinishing && sessionRunning) {
                    overlay.updateKeyboardGeometry(geom[0], geom[1], geom[2], geom[3])
                }
            }
        }
    }

    private fun sendOskControl(command: String) {
        worker.execute {
            try {
                val fifo = File(runDir(), "osk.ctl")
                if (!fifo.exists()) {
                    try {
                        Os.mkfifo(fifo.absolutePath, 384)
                    } catch (e: android.system.ErrnoException) {
                        if (e.errno != 17) throw e // EEXIST
                    }
                }
                val ch = oskCtlChannel?.takeIf { it.isOpen } ?: FileChannel.open(
                    fifo.toPath(),
                    StandardOpenOption.READ,
                    StandardOpenOption.WRITE,
                ).also { oskCtlChannel = it }
                ch.write(ByteBuffer.wrap("$command\n".toByteArray()))
            } catch (e: Exception) {
                Log.w(ImageManager.TAG, "osk control failed ($command): ${e.message}")
            }
        }
    }

    private fun modifierMask(evdev: Int): Int = when (evdev) {
        KeyMap.KEY_LEFTCTRL, KeyMap.KEY_RIGHTCTRL -> 4
        KeyMap.KEY_LEFTALT, KeyMap.KEY_RIGHTALT -> 8
        KeyMap.KEY_LEFTSHIFT, KeyMap.KEY_RIGHTSHIFT -> 1
        KeyMap.KEY_LEFTMETA, KeyMap.KEY_RIGHTMETA -> 64
        else -> 0
    }

    private fun syncOskMods() {
        if (!sessionRunning) return
        var mask = 0
        for ((code, active) in stickyModifiers) {
            if (active) mask = mask or modifierMask(code)
        }
        sendOskControl("mods $mask")
    }

    private fun showResultPanel(text: String) {
        overlay.showOutput(text)
    }

    private fun setStatusText(text: String) {
        mainHandler.post {
            if (!isFinishing) overlay.setStatusText(text)
        }
    }

    private fun runMenuImport() {
        overlay.closeMenu()
        if (sessionRunning) {
            Toast.makeText(this, "Stop the session before importing", Toast.LENGTH_SHORT).show()
            return
        }
        worker.execute {
            setUi("Importing image ...", "")
            val r = manager.importFromExternal(force = true) { msg ->
                runOnUiThread { overlay.setStatusText(msg) }
            }
            refreshStatus()
            val out = if (r.ok) "IMPORT_OK image=${r.imageId} ${r.message}"
            else "IMPORT_FAILED image=${r.imageId ?: ""} error=${r.error}"
            Log.i(ImageManager.TAG, out)
            mainHandler.post { showResultPanel(out) }
        }
    }

    private fun promptDownloadUrl() {
        overlay.closeMenu()
        if (sessionRunning) {
            Toast.makeText(this, "Stop the session before updating the image", Toast.LENGTH_SHORT).show()
            return
        }
        val input = EditText(this).apply {
            hint = "https://host/path-to-image/ (manifest.json, manifest.json.sig, rootfs.tar.gz)"
            setSingleLine(true)
            setText(prefs.getString("download_url", "") ?: "")
        }
        AlertDialog.Builder(this)
            .setTitle("Install or update from URL")
            .setMessage("Base URL containing manifest.json, manifest.json.sig and rootfs.tar.gz. Downloads resume from .part files.")
            .setView(input)
            .setNegativeButton("Cancel", null)
            .setPositiveButton("Download") { _, _ ->
                val url = input.text.toString().trim()
                if (url.isNotEmpty()) {
                    prefs.edit().putString("download_url", url).apply()
                    runDownload(url, null)
                }
            }
            .show()
    }

    private fun runDownload(url: String, resultName: String?) {
        if (sessionRunning) return
        worker.execute {
            setUi("Downloading image ...", "")
            val r = manager.downloadAndImport(url) { msg ->
                runOnUiThread { overlay.setStatusText(msg) }
            }
            refreshStatus()
            val out = if (r.ok) "DOWNLOAD_OK image=${r.imageId} ${r.message}"
            else "DOWNLOAD_FAILED image=${r.imageId ?: ""} error=${r.error}"
            Log.i(ImageManager.TAG, out)
            if (!resultName.isNullOrBlank()) writeResultFile(resultName, out + "\n")
            mainHandler.post { showResultPanel(out) }
        }
    }

    private fun runMenuRollback() {
        overlay.closeMenu()
        if (sessionRunning) {
            Toast.makeText(this, "Stop the session before rolling back", Toast.LENGTH_SHORT).show()
            return
        }
        worker.execute {
            val r = manager.rollbackToPrevious()
            refreshStatus()
            val out = if (r.ok) "ROLLBACK_OK image=${r.imageId} ${r.message}"
            else "ROLLBACK_FAILED image=${r.imageId ?: ""} error=${r.error}"
            Log.i(ImageManager.TAG, out)
            mainHandler.post { showResultPanel(out) }
        }
    }

    private fun runMenuExportLogs() {
        overlay.closeMenu()
        worker.execute {
            val stamp = java.text.SimpleDateFormat("yyyyMMdd-HHmmss", java.util.Locale.US)
                .format(java.util.Date())
            val outFile = File(manager.externalDir(), "brazo-logs-$stamp.txt")
            val sb = StringBuilder()
            sb.appendLine("Brazo Native logs $stamp")
            sb.appendLine("app=${ImageManager.APP_VERSION} active=${manager.activeImageId() ?: "none"} previous=${manager.previousImageId() ?: "none"}")
            val candidates = ArrayList<File>()
            candidates.add(File(runDir(), "session.log"))
            candidates.add(File(manager.homeDir, "brazo-session.log"))
            manager.logsDir.listFiles()?.forEach { candidates.add(it) }
            for (f in candidates) {
                if (!f.isFile) continue
                sb.appendLine("===== ${f.absolutePath} =====")
                try { sb.append(f.readText()) } catch (_: Exception) {}
                sb.appendLine()
            }
            try { outFile.writeText(sb.toString()) } catch (_: Exception) {}
            mainHandler.post {
                Toast.makeText(this, "Logs exported: ${outFile.absolutePath}", Toast.LENGTH_LONG).show()
            }
        }
    }

    private fun runMenuStorage() {
        overlay.closeMenu()
        worker.execute {
            val freeMb = manager.imagesDir.usableSpace / (1024 * 1024)
            val lines = StringBuilder()
            lines.appendLine("free (filesDir): $freeMb MiB")
            lines.appendLine("active: ${manager.activeImageId() ?: "none"}")
            lines.appendLine("previous: ${manager.previousImageId() ?: "none"}")
            manager.imagesDir.listFiles()?.sortedBy { it.name }?.forEach { dir ->
                val size = dir.walkTopDown().filter { it.isFile }.sumOf { it.length() }
                lines.appendLine("${dir.name}: ${size / (1024 * 1024)} MiB")
            }
            mainHandler.post { showResultPanel(lines.toString()) }
        }
    }

    private fun confirmEraseHome() {
        overlay.closeMenu()
        AlertDialog.Builder(this)
            .setTitle("Erase persistent home?")
            .setMessage("This deletes files in ${manager.homeDir.absolutePath} and keeps the installed image.")
            .setNegativeButton("Cancel", null)
            .setPositiveButton("Erase") { _, _ ->
                if (sessionRunning) {
                    Toast.makeText(this, "Stop the session first", Toast.LENGTH_SHORT).show()
                    return@setPositiveButton
                }
                worker.execute {
                    manager.homeDir.listFiles()?.forEach { it.deleteRecursively() }
                    mainHandler.post { Toast.makeText(this, "Home erased", Toast.LENGTH_SHORT).show() }
                }
            }
            .show()
    }

    private fun toggleOsk() {
        if (!sessionRunning) {
            Toast.makeText(this, "Start the Linux session first", Toast.LENGTH_SHORT).show()
            return
        }
        worker.execute {
            val r = GuestRunner.run(manager, "exec /usr/local/bin/brazo-osk-toggle", 5_000L)
            val state = r.stdout.lineSequence()
                .map { it.trim() }
                .firstOrNull { it.startsWith("OSK=") }
                ?.removePrefix("OSK=")
            val ok = r.exitCode == 0 && !r.timedOut
            val shown = state == "shown" || state == "launched"
            var geom: IntArray? = null
            if (ok && shown) geom = waitOskGeometry()
            val message = when {
                !ok -> {
                    val reason = r.stderr.trim().takeIf { it.isNotEmpty() }
                        ?: if (r.timedOut) "timed out" else "exit ${r.exitCode}"
                    Log.w(ImageManager.TAG, "osk toggle failed ($reason): ${r.stdout.trim()}")
                    "On-screen keyboard failed: $reason"
                }
                shown -> "On-screen keyboard shown"
                state == "hidden" -> "On-screen keyboard hidden"
                else -> "On-screen keyboard toggled"
            }
            if (ok) Log.i(ImageManager.TAG, message)
            mainHandler.post {
                if (isFinishing) return@post
                if (ok) {
                    oskVisible = shown
                    overlay.setKeyboardVisible(shown)
                    if (shown && geom != null) {
                        overlay.updateKeyboardGeometry(geom[0], geom[1], geom[2], geom[3])
                    }
                    if (shown) syncOskMods()
                }
                Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
            }
        }
    }

    private fun dp(v: Int): Int = (v * resources.displayMetrics.density).toInt()

    private fun makeKeyButton(label: String): TextView = overlay.createKeyButton(label)

    private fun addTapKey(label: String, evdev: Int): TextView {
        val b = makeKeyButton(label)
        b.setOnClickListener {
            val t = SystemClock.uptimeMillis()
            DisplayServer.nativeKey(evdev, true, t)
            mainHandler.postDelayed({
                DisplayServer.nativeKey(evdev, false, SystemClock.uptimeMillis())
            }, 35)
        }
        return b
    }

    private fun addStickyKey(label: String, evdev: Int): TextView {
        val b = makeKeyButton(label)
        stickyModifiers[evdev] = false
        stickyButtons[evdev] = b
        b.setOnClickListener {
            val now = !(stickyModifiers[evdev] ?: false)
            stickyModifiers[evdev] = now
            DisplayServer.nativeKey(evdev, now, SystemClock.uptimeMillis())
            updateStickyButton(evdev)
            syncOskMods()
        }
        updateStickyButton(evdev)
        return b
    }

    private fun updateStickyButton(evdev: Int) {
        val b = stickyButtons[evdev] ?: return
        overlay.styleKeyButton(b, stickyModifiers[evdev] ?: false)
    }

    private fun releaseAllStickyModifiers() {
        val t = SystemClock.uptimeMillis()
        var changed = false
        for ((code, active) in stickyModifiers) {
            if (active) {
                stickyModifiers[code] = false
                DisplayServer.nativeKey(code, false, t)
                updateStickyButton(code)
                changed = true
            }
        }
        if (changed) syncOskMods()
    }

    private fun showSystemBarsImmersive() {
        if (android.os.Build.VERSION.SDK_INT >= 30) {
            window.insetsController?.let { c ->
                c.systemBarsBehavior =
                    WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                c.hide(WindowInsets.Type.systemBars())
            }
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) showSystemBarsImmersive()
        if (::overlay.isInitialized) updateKeyCaptureState()
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        showSystemBarsImmersive()
        if (::overlay.isInitialized) {
            val oldGeom = readOskGeometryFile()
            syncOutputSizeForOrientation()
            overlay.onDisplayChanged()
            updateOverlayDisplayMapping()
            if (oskVisible && sessionRunning) refreshOskGeometryAfter(oldGeom, 800L)
        }
    }

    /* ------------------------------------------------------------------ */
    /* Display surface + input                                             */
    /* ------------------------------------------------------------------ */

    private fun runDir(): File = File(filesDir, "run").apply { mkdirs() }

    private fun startAudioBridge() {
        if (audioStarted) return
        val fifo = File(runDir(), "brazo-audio.fifo")
        audioStarted = AudioBridge.nativeStart(fifo.absolutePath, 48000, 2)
        Log.i(ImageManager.TAG, "audio bridge start=$audioStarted fifo=${fifo.absolutePath}")
    }

    private fun stopAudioBridge() {
        if (!audioStarted) return
        AudioBridge.nativeStop()
        audioStarted = false
        Log.i(ImageManager.TAG, "audio bridge stopped")
    }

    private fun startDisplayServer() {
        if (displayStarted) return
        val dm = resources.displayMetrics
        val refresh = try {
            (display?.refreshRate ?: 60f).toInt().coerceIn(30, 120)
        } catch (_: Exception) {
            60
        }
        val socketPath = File(runDir(), "wayland-0").absolutePath
        val (w, h) = effectiveOutputSize()
        outputW = w
        outputH = h
        val ok = DisplayServer.nativeStart(socketPath, w, h, refresh)
        displayStarted = ok
        Log.i(ImageManager.TAG, "DisplayServer start=$ok socket=$socketPath output=${w}x${h} refresh=${refresh}Hz")
        if (!ok) setOutput("[display] failed to start Wayland server at $socketPath")
    }

    override fun surfaceCreated(holder: SurfaceHolder) {
        surfaceReady = true
        surfaceAttached = false
        if (surfaceView.width > 0 && surfaceView.height > 0) {
            surfaceAttached = DisplayServer.nativeAttachSurface(holder.surface, outputW, outputH)
            updateOverlayDisplayMapping()
        }
    }

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
        if (!surfaceReady) return
        val oldGeom = readOskGeometryFile()
        val resizedOutput = syncOutputSizeForOrientation()
        if (!surfaceAttached) {
            surfaceAttached = DisplayServer.nativeAttachSurface(holder.surface, outputW, outputH)
        }
        updateOverlayDisplayMapping()
        if (resizedOutput) {
            overlay.onDisplayMetricsChanged()
            if (oskVisible && sessionRunning) refreshOskGeometryAfter(oldGeom, 700L)
        }
    }

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        surfaceAttached = false
        surfaceReady = false
        DisplayServer.nativeDetachSurface()
    }

    private fun handleTouch(ev: MotionEvent) {
        val t = ev.eventTime
        val vw = surfaceView.width
        val vh = surfaceView.height
        val sx = if (vw > 0) outputW.toFloat() / vw else 1f
        val sy = if (vh > 0) outputH.toFloat() / vh else 1f
        fun px(i: Int) = ev.getX(i) * sx
        fun py(i: Int) = ev.getY(i) * sy
        when (ev.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                DisplayServer.nativeTouchDown(ev.getPointerId(0), px(0), py(0), t)
            }
            MotionEvent.ACTION_POINTER_DOWN -> {
                val i = ev.actionIndex
                DisplayServer.nativeTouchDown(ev.getPointerId(i), px(i), py(i), t)
            }
            MotionEvent.ACTION_MOVE -> {
                for (i in 0 until ev.pointerCount) {
                    DisplayServer.nativeTouchMove(ev.getPointerId(i), px(i), py(i), t)
                }
            }
            MotionEvent.ACTION_POINTER_UP -> {
                val i = ev.actionIndex
                DisplayServer.nativeTouchUp(ev.getPointerId(i), px(i), py(i), t)
            }
            MotionEvent.ACTION_UP -> {
                DisplayServer.nativeTouchUp(ev.getPointerId(0), px(0), py(0), t)
            }
            MotionEvent.ACTION_CANCEL -> {
                DisplayServer.nativeTouchCancel(t)
            }
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (!sessionRunning) return super.dispatchKeyEvent(event)
        val keyCode = event.keyCode
        if (keyCode == KeyEvent.KEYCODE_VOLUME_UP ||
            keyCode == KeyEvent.KEYCODE_VOLUME_DOWN ||
            keyCode == KeyEvent.KEYCODE_POWER) {
            return super.dispatchKeyEvent(event)
        }
        val evdev = KeyMap.evdevFromKeyEvent(event, leftAltAsMeta = true)
            ?: return super.dispatchKeyEvent(event)
        when (event.action) {
            KeyEvent.ACTION_DOWN -> {
                if (event.repeatCount == 0) {
                    DisplayServer.nativeKey(evdev, true, event.eventTime)
                }
                return true
            }
            KeyEvent.ACTION_UP -> {
                DisplayServer.nativeKey(evdev, false, event.eventTime)
                return true
            }
        }
        return super.dispatchKeyEvent(event)
    }

    /* ------------------------------------------------------------------ */
    /* Guest session lifecycle                                             */
    /* ------------------------------------------------------------------ */

    private fun startSession(cmd: String?, logName: String?, resultFile: String?) {
        if (sessionRunning) return
        overlay.hideOutput()
        val imageId = manager.activeImageId()
        if (imageId == null) {
            setUi("No image installed.", "[session] no image installed")
            return
        }
        val v = manager.verifyImage(imageId)
        if (!v.ok) {
            setUi("Image $imageId failed verification.", "[session] verify failed: ${v.error}")
            return
        }
        SessionService.start(this)
        // Start each session with a clean clipboard bridge state and seed the
        // guest clipboard with Android's current text.
        try {
            File(runDir(), "session-ready").delete()
            File(runDir(), "session-launched").delete()
            File(runDir(), "osk.geom").delete()
            val (lw, lh) = logicalOutputSizeInt()
            val fp = currentFloatPos(lw, lh)
            writeOskConfFile(oskMode, oskSize, oskFloating, fp[0], fp[1], oskSplitGap)
            writeDisplayConf()
            oskVisible = false
            overlay.setKeyboardVisible(false)
            val cdir = clipboardDir()
            cdir.listFiles()?.forEach { it.delete() }
            lastObservedGuestFile = ""
            currentAndroidClipboardText()?.let { text ->
                lastAndroidClip = text
                writeToGuestClipboard(text)
            }
        } catch (_: Exception) {}
        val logFile = File(manager.externalDir(), logName ?: "session.log")
        try {
            logFile.parentFile?.mkdirs()
            if (logFile.exists()) logFile.writeText("")
        } catch (_: Exception) {}
        val command = cmd ?: "/usr/local/bin/brazo-session"
        val myGeneration = ++sessionGeneration
        val handle = GuestSession.launch(manager, runDir(), command, logFile) { code ->
            mainHandler.post {
                if (myGeneration != sessionGeneration) return@post
                sessionRunning = false
                sessionHandle = null
                SessionService.stop(this)
                stopAudioBridge()
                updateKeyCaptureState()
                releaseAllStickyModifiers()
                oskVisible = false
                overlay.setRunning(false)
                overlay.setKeyboardVisible(false)
                overlay.setStatusText("Image $imageId. Session exited ($code).")
                if (!resultFile.isNullOrBlank()) {
                    writeResultFile(
                        resultFile,
                        "SESSION_EXIT=$code\nLOG=${logFile.absolutePath}\n",
                    )
                }
            }
        }
        if (handle == null) {
            SessionService.stop(this)
            setOutput("[session] failed to launch: $command")
            return
        }
        sessionHandle = handle
        sessionRunning = true
        updateKeyCaptureState()
        startAudioBridge()
        oskVisible = false
        overlay.setRunning(true)
        overlay.setKeyboardVisible(false)
        overlay.setStatusText("Image $imageId. Session running.")
        setOutput(
            "Session started: $command\n" +
                "Log: ${logFile.absolutePath}\n" +
                "Wayland socket: ${File(runDir(), "wayland-0").absolutePath}\n",
        )
        if (!resultFile.isNullOrBlank()) {
            writeResultFile(
                resultFile,
                "SESSION_STARTED command=$command log=${logFile.absolutePath}\n",
            )
        }
    }

    private fun stopSession() {
        if (sessionStopping) return
        val handle = sessionHandle
        sessionHandle = null
        sessionStopping = true
        sessionGeneration++
        releaseAllStickyModifiers()
        mainHandler.post {
            overlay.setRunning(true, stopping = true)
            overlay.setStatusText("Stopping session ...")
        }
        worker.execute {
            val imageId = manager.activeImageId()
            if (imageId != null) {
                val stopScript = File(manager.rootfsDir(imageId), "usr/local/bin/brazo-session-stop")
                val cmd = if (stopScript.isFile) {
                    "exec /usr/local/bin/brazo-session-stop"
                } else {
                    "pkill -TERM -f /usr/bin/Hyprland 2>/dev/null; pkill -TERM -f /usr/bin/Xwayland 2>/dev/null; " +
                        "pkill -TERM -f /usr/bin/kitty 2>/dev/null; pkill -TERM -f /usr/bin/fuzzel 2>/dev/null; " +
                        "pkill -TERM -f /usr/bin/wvkbd-mobintl 2>/dev/null; " +
                        "pkill -TERM -f brazo-clipboard-bridge 2>/dev/null; true"
                }
                GuestRunner.run(manager, cmd, 25_000L)
            }
            stopAudioBridge()
            handle?.stop()
            SessionService.stop(this)
            mainHandler.post {
                // Keep sessionRunning true while stopping so a Start intent cannot race the
                // stop script and have its new session killed by the old cleanup.
                sessionRunning = false
                sessionStopping = false
                updateKeyCaptureState()
                oskVisible = false
                overlay.setRunning(false)
                overlay.setKeyboardVisible(false)
                val id = manager.activeImageId()
                overlay.setStatusText(
                    if (id != null) "Image $id. Session stopped." else "No image installed.")
            }
        }
    }

    override fun onDestroy() {
        clipboardPolling = false
        clipboardManager?.removePrimaryClipChangedListener(clipboardListener)
        KeyCapture.serviceStateListener = null
        KeyCapture.detachWindow()
        val handle = sessionHandle
        sessionHandle = null
        sessionRunning = false
        sessionStopping = false
        if (handle != null) {
            try {
                manager.activeImageId()?.let { id ->
                    GuestRunner.run(
                        manager,
                        "pkill -TERM -f /usr/bin/Hyprland 2>/dev/null; pkill -TERM -f /usr/bin/Xwayland 2>/dev/null; " +
                            "pkill -TERM -f /usr/bin/kitty 2>/dev/null; pkill -TERM -f /usr/bin/fuzzel 2>/dev/null; " +
                            "pkill -TERM -f /usr/bin/wvkbd-mobintl 2>/dev/null; " +
                            "pkill -TERM -f brazo-clipboard-bridge 2>/dev/null; true",
                        5_000L,
                    )
                }
            } catch (_: Exception) {}
            handle.stop()
        }
        stopAudioBridge()
        SessionService.stop(this)
        if (displayStarted) {
            DisplayServer.nativeStop()
            displayStarted = false
        }
        worker.shutdownNow()
        super.onDestroy()
    }

    /* ------------------------------------------------------------------ */
    /* Clipboard bridge (Android ClipboardManager <-> guest files)         */
    /* ------------------------------------------------------------------ */

    private fun clipboardDir(): File = File(runDir(), "clipboard").apply { mkdirs() }

    private fun writeToGuestClipboard(text: String) {
        if (text.isEmpty() || text.length > maxClipboardChars) return
        try {
            val dir = clipboardDir()
            val tmp = File(dir, "to-guest.tmp")
            val dst = File(dir, "to-guest.txt")
            tmp.writeText(text)
            if (!tmp.renameTo(dst)) {
                dst.writeText(text)
                tmp.delete()
            }
            Log.i(ImageManager.TAG, "clipboard -> guest (${text.length} chars)")
        } catch (e: Exception) {
            Log.e(ImageManager.TAG, "clipboard -> guest failed: ${e.message}")
        }
    }

    private fun currentAndroidClipboardText(): String? {
        val cm = clipboardManager ?: return null
        val clip = cm.primaryClip ?: return null
        val desc = clip.description ?: return null
        if (!desc.hasMimeType("text/plain") && !desc.hasMimeType("text/html") &&
            !desc.hasMimeType("text/uri-list")) {
            return null
        }
        if (clip.itemCount <= 0) return null
        val txt = clip.getItemAt(0).coerceToText(this)?.toString() ?: return null
        if (txt.isEmpty() || txt.length > maxClipboardChars) return null
        return txt
    }

    private fun readFromGuestFile(): String? {
        val f = File(clipboardDir(), "from-guest.txt")
        return if (f.isFile) try { f.readText() } catch (_: Exception) { null } else null
    }

    private fun onAndroidClipboardChanged() {
        val text = currentAndroidClipboardText() ?: return
        if (text == lastAndroidClip) return
        lastAndroidClip = text
        lastObservedGuestFile = readFromGuestFile()
        writeToGuestClipboard(text)
    }

    private fun setAndroidClipboardFromGuest(text: String) {
        val cm = clipboardManager ?: return
        try {
            lastObservedGuestFile = text
            lastAndroidClip = text
            cm.setPrimaryClip(ClipData.newPlainText("Brazo Native", text))
            Log.i(ImageManager.TAG, "clipboard <- guest (${text.length} chars)")
        } catch (e: Exception) {
            Log.e(ImageManager.TAG, "clipboard <- guest failed: ${e.message}")
        }
    }

    private fun handleClipboardSet(text: String, resultFile: String?) {
        val ok = text.isNotEmpty() && text.length <= maxClipboardChars
        if (ok) {
            val cm = clipboardManager
            // Ignore whatever stale guest clipboard file existed before this push.
            lastObservedGuestFile = readFromGuestFile()
            lastAndroidClip = text
            try {
                cm?.setPrimaryClip(ClipData.newPlainText("Brazo Native", text))
            } catch (e: Exception) {
                Log.e(ImageManager.TAG, "setPrimaryClip failed: ${e.message}")
            }
            writeToGuestClipboard(text)
        }
        val out = if (ok) "CLIPBOARD_SET_OK len=${text.length}\n"
        else "CLIPBOARD_SET_FAILED reason=empty_or_too_large len=${text.length}\n"
        if (!resultFile.isNullOrBlank()) writeResultFile(resultFile, out)
    }

    private fun handleClipboardOut(resultFile: String?) {
        val text = currentAndroidClipboardText() ?: ""
        val out = buildString {
            appendLine("CLIPBOARD_TEXT_BEGIN")
            append(text)
            if (text.isNotEmpty() && !text.endsWith("\n")) appendLine()
            appendLine("CLIPBOARD_TEXT_END")
        }
        if (!resultFile.isNullOrBlank()) writeResultFile(resultFile, out)
    }

    private fun startClipboardWatcher() {
        val t = Thread({
            val fromGuest = File(runDir(), "clipboard/from-guest.txt")
            while (clipboardPolling) {
                try {
                    if (sessionRunning && fromGuest.isFile) {
                        val text = fromGuest.readText()
                        if (text.isNotEmpty() && text.length <= maxClipboardChars &&
                            text != lastObservedGuestFile) {
                            lastObservedGuestFile = text
                            if (text != lastAndroidClip) {
                                setAndroidClipboardFromGuest(text)
                            }
                        }
                    }
                } catch (_: Exception) {
                }
                try {
                    Thread.sleep(250)
                } catch (_: InterruptedException) {
                    break
                }
            }
        }, "BrazoClipboard")
        t.isDaemon = true
        t.start()
    }

    /* ------------------------------------------------------------------ */
    /* Intents (Gate 1 harness + Gate 2 automation)                        */
    /* ------------------------------------------------------------------ */

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIntent(intent)
    }

    private fun handleIntent(intent: Intent?) {
        if (intent == null) return
        if (intent.getBooleanExtra("stop_session", false)) {
            stopSession()
            return
        }
        val downloadUrl = intent.getStringExtra("download_url")
        if (!downloadUrl.isNullOrBlank()) {
            runDownload(downloadUrl, intent.getStringExtra("result"))
            return
        }
        if (intent.getBooleanExtra("rollback", false)) {
            if (!sessionRunning) {
                worker.execute {
                    val r = manager.rollbackToPrevious()
                    val out = if (r.ok) {
                        "ROLLBACK_OK image=${r.imageId} ${r.message}"
                    } else {
                        "ROLLBACK_FAILED image=${r.imageId ?: ""} error=${r.error}"
                    }
                    setOutput(out)
                    val resultName = intent.getStringExtra("result")
                    if (!resultName.isNullOrBlank()) writeResultFile(resultName, out + "\n")
                    refreshStatus()
                }
            }
            return
        }
        if (intent.getBooleanExtra("osk_toggle", false)) {
            toggleOsk()
            return
        }
        if (intent.hasExtra("clipboard_set_file")) {
            val name = intent.getStringExtra("clipboard_set_file") ?: ""
            val f = File(manager.externalDir(), name)
            val text = if (f.isFile) f.readText() else ""
            handleClipboardSet(text, intent.getStringExtra("result"))
            return
        }
        if (intent.hasExtra("clipboard_set")) {
            val text = intent.getStringExtra("clipboard_set") ?: ""
            handleClipboardSet(text, intent.getStringExtra("result"))
            return
        }
        if (intent.hasExtra("clipboard_out")) {
            handleClipboardOut(intent.getStringExtra("clipboard_out"))
            return
        }
        if (intent.getBooleanExtra("start_session", false)) {
            var cmd = intent.getStringExtra("session_cmd")
            if (cmd == null) {
                val scriptName = intent.getStringExtra("session_script")
                if (!scriptName.isNullOrBlank()) {
                    val f = File(manager.externalDir(), scriptName)
                    if (f.isFile) cmd = f.readText()
                }
            }
            val logName = intent.getStringExtra("session_log")
            val resultName = intent.getStringExtra("result")
            startSession(cmd, logName, resultName)
            return
        }
        if (intent.getBooleanExtra("import", false)) {
            if (!sessionRunning) overlay.showOutput("")
            worker.execute {
                setUi("Importing image ...", "")
                val r = manager.importFromExternal(force = true) { msg ->
                    runOnUiThread { overlay.setStatusText(msg) }
                }
                refreshStatus()
                val out = if (r.ok) {
                    "IMPORT_OK image=${r.imageId} ${r.message}"
                } else {
                    "IMPORT_FAILED image=${r.imageId ?: ""} error=${r.error}"
                }
                setOutput(out)
                val resultName = intent.getStringExtra("result")
                if (!resultName.isNullOrBlank()) {
                    writeResultFile(resultName, out + "\n")
                }
            }
            return
        }
        val command = intent.getStringExtra("command") ?: intent.getStringExtra("script")
        val scriptFile = intent.getStringExtra("script_file")
        if (command != null || scriptFile != null) {
            if (!sessionRunning) overlay.showOutput("")
            val resultName = intent.getStringExtra("result")
            val timeout = intent.getLongExtra("timeout_ms", 300_000L)
            worker.execute {
                val cmd = command ?: run {
                    val f = File(manager.externalDir(), scriptFile ?: "")
                    if (f.isFile) f.readText() else null
                }
                if (cmd == null) {
                    val msg = "ERROR=script_file not found: $scriptFile\nEXIT=-1\nTIMED_OUT=false\n" +
                        "STDOUT_BEGIN\nSTDOUT_END\nSTDERR_BEGIN\nSTDERR_END"
                    if (!resultName.isNullOrBlank()) writeResultFile(resultName, msg)
                    setOutput("[error] script_file not found: $scriptFile")
                } else {
                    runAndShow(cmd, timeout, resultName)
                }
            }
        }
    }

    private fun runAndShow(command: String, timeoutMs: Long, resultFile: String?) {
        if (sessionRunning) {
            setOutput("Running:\n$command\n")
        } else {
            setUi("Running guest command ...", "Running:\n$command\n")
        }
        val result = GuestRunner.run(manager, command, timeoutMs) { msg ->
            mainHandler.post { Log.i(ImageManager.TAG, msg) }
        }
        val formatted = GuestRunner.formatResult(result)
        val pretty = buildString {
            appendLine("Command: $command")
            appendLine("Exit: ${result.exitCode}${if (result.timedOut) " (timed out)" else ""}")
            if (result.error != null) appendLine("Error: ${result.error}")
            appendLine("--- stdout ---")
            append(result.stdout)
            if (result.stdout.isNotEmpty() && !result.stdout.endsWith("\n")) appendLine()
            appendLine("--- stderr ---")
            append(result.stderr)
            if (result.stderr.isNotEmpty() && !result.stderr.endsWith("\n")) appendLine()
        }
        if (resultFile != null) {
            writeResultFile(resultFile, formatted)
        }
        setOutput(pretty)
        refreshStatus()
    }

    private fun writeResultFile(name: String, content: String) {
        try {
            val f = File(manager.externalDir(), name)
            f.parentFile?.mkdirs()
            f.writeText(content)
            Log.i(ImageManager.TAG, "wrote result file ${f.absolutePath}")
        } catch (e: Exception) {
            Log.e(ImageManager.TAG, "failed to write result file $name", e)
        }
    }

    private fun refreshStatus() {
        worker.execute {
            val id = manager.activeImageId()
            val text = if (id == null) {
                "No image installed. Push gate2-rootfs.tar.gz, gate2-manifest.json and " +
                    "gate2-manifest.json.sig to:\n${manager.externalDir().absolutePath}"
            } else {
                val v = manager.verifyImage(id)
                if (v.ok) {
                    "Image $id verified. ${if (sessionRunning) "Session running." else "Session stopped."}"
                } else {
                    "Image $id FAILED verification: ${v.error}"
                }
            }
            mainHandler.post {
                if (isFinishing) return@post
                if (sessionRunning) {
                    val id2 = manager.activeImageId()
                    overlay.setStatusText(
                        if (id2 != null) "Image $id2. Session running." else "Session running.")
                } else if (sessionHandle == null && !sessionStopping) {
                    overlay.setStatusText(text)
                }
            }
        }
    }

    private fun setUi(status: String?, output: String?) {
        mainHandler.post {
            if (isFinishing) return@post
            if (status != null) overlay.setStatusText(status)
            if (output != null) overlay.setOutputText(output)
        }
    }

    private fun setOutput(text: String) {
        mainHandler.post { if (!isFinishing) overlay.setOutputText(text) }
    }
}
