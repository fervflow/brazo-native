// SPDX-License-Identifier: GPL-3.0-only
package dev.fervflow.brazonative

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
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
import android.widget.Button
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import java.io.File
import java.util.concurrent.Executors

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
    private lateinit var statusView: TextView
    private lateinit var outputView: TextView
    private lateinit var gate1Panel: ScrollView
    private lateinit var surfaceView: SurfaceView
    private lateinit var keysBar: HorizontalScrollView
    private lateinit var keysToggle: Button
    private lateinit var startStopButton: Button

    private val worker = Executors.newSingleThreadExecutor { r ->
        Thread(r, "BrazoNativeWorker").apply { isDaemon = true }
    }
    private val mainHandler = Handler(Looper.getMainLooper())

    private val stickyModifiers = linkedMapOf<Int, Boolean>()
    private val stickyButtons = mutableMapOf<Int, Button>()
    private var displayStarted = false
    private var surfaceAttached = false
    private var surfaceReady = false
    private var sessionRunning = false
    private var sessionHandle: GuestSession.Handle? = null
    private var sessionGeneration = 0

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

        buildUi()
        startDisplayServer()
        clipboardManager = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
        clipboardManager?.addPrimaryClipChangedListener(clipboardListener)
        startClipboardWatcher()
        refreshStatus()
        handleIntent(intent)
    }

    /* ------------------------------------------------------------------ */
    /* UI                                                                  */
    /* ------------------------------------------------------------------ */

    private fun buildUi() {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.BLACK)
        }

        val topBar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(0xCC111111.toInt())
            setPadding(12, 4, 8, 4)
        }
        statusView = TextView(this).apply {
            textSize = 12f
            setTextColor(Color.LTGRAY)
            maxLines = 1
            ellipsize = android.text.TextUtils.TruncateAt.END
            setText(R.string.wp0_placeholder)
        }
        topBar.addView(statusView, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))

        keysToggle = Button(this).apply {
            text = "Keys"
            textSize = 12f
            minWidth = 0
            minimumWidth = 0
            setPadding(16, 0, 16, 0)
            setOnClickListener {
                keysBar.visibility = if (keysBar.visibility == View.VISIBLE) View.GONE else View.VISIBLE
            }
        }
        topBar.addView(keysToggle)

        startStopButton = Button(this).apply {
            text = "Start"
            textSize = 12f
            minWidth = 0
            minimumWidth = 0
            setPadding(16, 0, 16, 0)
            setOnClickListener {
                if (sessionRunning) stopSession() else startSession(null, null, null)
            }
        }
        topBar.addView(startStopButton)
        root.addView(topBar, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        val surfaceHolder = SurfaceView(this).also { surfaceView = it }.holder
        surfaceHolder.addCallback(this)
        surfaceView.setOnTouchListener { _, ev ->
            handleTouch(ev)
            true
        }
        root.addView(surfaceView, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))

        gate1Panel = ScrollView(this).apply {
            visibility = View.GONE
            setBackgroundColor(0xF0000000.toInt())
        }
        outputView = TextView(this).apply {
            textSize = 12f
            typeface = android.graphics.Typeface.MONOSPACE
            setTextColor(Color.WHITE)
            setTextIsSelectable(true)
            setPadding(16, 8, 16, 8)
        }
        gate1Panel.addView(outputView)
        root.addView(gate1Panel, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, dp(140)))

        keysBar = HorizontalScrollView(this).apply {
            setBackgroundColor(0xFF1A1A1A.toInt())
            isHorizontalScrollBarEnabled = false
        }
        val keysRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(4, 4, 4, 4)
        }
        addStickyKey(keysRow, "Ctrl", KeyMap.KEY_LEFTCTRL)
        addStickyKey(keysRow, "Alt", KeyMap.KEY_LEFTALT)
        addStickyKey(keysRow, "Shift", KeyMap.KEY_LEFTSHIFT)
        addStickyKey(keysRow, "Super", KeyMap.KEY_LEFTMETA)
        addTapKey(keysRow, "Esc", KeyMap.KEY_ESC)
        addTapKey(keysRow, "Tab", KeyMap.KEY_TAB)
        addTapKey(keysRow, "←", KeyMap.KEY_LEFT)
        addTapKey(keysRow, "↑", KeyMap.KEY_UP)
        addTapKey(keysRow, "↓", KeyMap.KEY_DOWN)
        addTapKey(keysRow, "→", KeyMap.KEY_RIGHT)
        addTapKey(keysRow, "Home", KeyMap.KEY_HOME)
        addTapKey(keysRow, "End", KeyMap.KEY_END)
        addTapKey(keysRow, "PgUp", KeyMap.KEY_PAGEUP)
        addTapKey(keysRow, "PgDn", KeyMap.KEY_PAGEDOWN)
        addTapKey(keysRow, "Del", KeyMap.KEY_DELETE)
        addTapKey(keysRow, "Bksp", KeyMap.KEY_BACKSPACE)
        addTapKey(keysRow, "Enter", KeyMap.KEY_ENTER)
        val oskButton = makeKeyButton("OSK")
        oskButton.setOnClickListener {
            if (sessionRunning) {
                worker.execute {
                    val r = GuestRunner.run(manager, "exec /usr/local/bin/brazo-osk-toggle", 5_000L)
                    if (r.exitCode != 0) Log.w(ImageManager.TAG, "osk toggle failed: ${r.stderr.trim()}")
                }
            }
        }
        keysRow.addView(oskButton)
        addTapKey(keysRow, "F11", KeyMap.KEY_F11)
        keysBar.addView(keysRow)
        root.addView(keysBar, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        setContentView(root)
    }

    private fun dp(v: Int): Int = (v * resources.displayMetrics.density).toInt()

    private fun makeKeyButton(label: String): Button =
        Button(this).apply {
            text = label
            textSize = 13f
            minWidth = 0
            minimumWidth = 0
            setPadding(dp(10), 0, dp(10), 0)
            isAllCaps = false
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, dp(40)).apply {
                marginStart = dp(2)
                marginEnd = dp(2)
            }
        }

    private fun addTapKey(parent: LinearLayout, label: String, evdev: Int) {
        val b = makeKeyButton(label)
        b.setOnClickListener {
            val t = SystemClock.uptimeMillis()
            DisplayServer.nativeKey(evdev, true, t)
            mainHandler.postDelayed({
                DisplayServer.nativeKey(evdev, false, SystemClock.uptimeMillis())
            }, 35)
        }
        parent.addView(b)
    }

    private fun addStickyKey(parent: LinearLayout, label: String, evdev: Int) {
        val b = makeKeyButton(label)
        stickyModifiers[evdev] = false
        stickyButtons[evdev] = b
        b.setOnClickListener {
            val now = !(stickyModifiers[evdev] ?: false)
            stickyModifiers[evdev] = now
            DisplayServer.nativeKey(evdev, now, SystemClock.uptimeMillis())
            updateStickyButton(evdev)
        }
        parent.addView(b)
        updateStickyButton(evdev)
    }

    private fun updateStickyButton(evdev: Int) {
        val b = stickyButtons[evdev] ?: return
        val active = stickyModifiers[evdev] ?: false
        b.setBackgroundColor(if (active) 0xFF3F51B5.toInt() else 0xFF2A2A2A.toInt())
        b.setTextColor(if (active) Color.WHITE else Color.LTGRAY)
    }

    private fun releaseAllStickyModifiers() {
        val t = SystemClock.uptimeMillis()
        for ((code, active) in stickyModifiers) {
            if (active) {
                stickyModifiers[code] = false
                DisplayServer.nativeKey(code, false, t)
                updateStickyButton(code)
            }
        }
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
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        showSystemBarsImmersive()
    }

    /* ------------------------------------------------------------------ */
    /* Display surface + input                                             */
    /* ------------------------------------------------------------------ */

    private fun runDir(): File = File(filesDir, "run").apply { mkdirs() }

    private fun startDisplayServer() {
        if (displayStarted) return
        val dm = resources.displayMetrics
        val refresh = try {
            (display?.refreshRate ?: 60f).toInt().coerceIn(30, 120)
        } catch (_: Exception) {
            60
        }
        val socketPath = File(runDir(), "wayland-0").absolutePath
        val ok = DisplayServer.nativeStart(socketPath, dm.widthPixels, dm.heightPixels, refresh)
        displayStarted = ok
        Log.i(ImageManager.TAG, "DisplayServer start=$ok socket=$socketPath refresh=${refresh}Hz")
        if (!ok) setOutput("[display] failed to start Wayland server at $socketPath")
    }

    override fun surfaceCreated(holder: SurfaceHolder) {
        surfaceReady = true
        surfaceAttached = false
        val w = surfaceView.width
        val h = surfaceView.height
        if (w > 0 && h > 0) {
            surfaceAttached = DisplayServer.nativeAttachSurface(holder.surface, w, h)
            DisplayServer.nativeResize(w, h)
        }
    }

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
        if (!surfaceReady) return
        if (!surfaceAttached) {
            surfaceAttached = DisplayServer.nativeAttachSurface(holder.surface, width, height)
        }
        DisplayServer.nativeResize(width, height)
    }

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        surfaceAttached = false
        surfaceReady = false
        DisplayServer.nativeDetachSurface()
    }

    private fun handleTouch(ev: MotionEvent) {
        val t = ev.eventTime
        when (ev.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                DisplayServer.nativeTouchDown(ev.getPointerId(0), ev.x, ev.y, t)
            }
            MotionEvent.ACTION_POINTER_DOWN -> {
                val i = ev.actionIndex
                DisplayServer.nativeTouchDown(ev.getPointerId(i), ev.getX(i), ev.getY(i), t)
            }
            MotionEvent.ACTION_MOVE -> {
                for (i in 0 until ev.pointerCount) {
                    DisplayServer.nativeTouchMove(ev.getPointerId(i), ev.getX(i), ev.getY(i), t)
                }
            }
            MotionEvent.ACTION_POINTER_UP -> {
                val i = ev.actionIndex
                DisplayServer.nativeTouchUp(ev.getPointerId(i), ev.getX(i), ev.getY(i), t)
            }
            MotionEvent.ACTION_UP -> {
                DisplayServer.nativeTouchUp(ev.getPointerId(0), ev.x, ev.y, t)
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
        val evdev = KeyMap.evdevFromKeyEvent(event) ?: return super.dispatchKeyEvent(event)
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
        gate1Panel.visibility = View.GONE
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
                startStopButton.text = "Start"
                releaseAllStickyModifiers()
                statusView.text = "Image $imageId. Session exited ($code)."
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
        startStopButton.text = "Stop"
        statusView.text = "Image $imageId. Session running."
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
        val handle = sessionHandle
        sessionHandle = null
        sessionRunning = false
        sessionGeneration++
        releaseAllStickyModifiers()
        mainHandler.post {
            startStopButton.text = "Start"
            statusView.text = "Stopping session ..."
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
                GuestRunner.run(manager, cmd, 15_000L)
            }
            handle?.stop()
            SessionService.stop(this)
            mainHandler.post {
                startStopButton.text = "Start"
                val id = manager.activeImageId()
                statusView.text = if (id != null) "Image $id. Session stopped." else "No image installed."
            }
        }
    }

    override fun onDestroy() {
        clipboardPolling = false
        clipboardManager?.removePrimaryClipChangedListener(clipboardListener)
        val handle = sessionHandle
        sessionHandle = null
        sessionRunning = false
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
        if (intent.getBooleanExtra("osk_toggle", false)) {
            if (sessionRunning) {
                worker.execute {
                    val r = GuestRunner.run(manager, "exec /usr/local/bin/brazo-osk-toggle", 5_000L)
                    if (r.exitCode != 0) Log.w(ImageManager.TAG, "osk toggle failed: ${r.stderr.trim()}")
                }
            }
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
            if (!sessionRunning) gate1Panel.visibility = View.VISIBLE
            worker.execute {
                setUi("Importing image ...", "")
                val r = manager.importFromExternal(force = true) { msg ->
                    runOnUiThread { statusView.text = msg }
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
            if (!sessionRunning) gate1Panel.visibility = View.VISIBLE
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
                if (sessionRunning) {
                    val id2 = manager.activeImageId()
                    statusView.text = if (id2 != null) "Image $id2. Session running." else "Session running."
                } else if (sessionHandle == null) {
                    statusView.text = text
                }
            }
        }
    }

    private fun setUi(status: String?, output: String?) {
        mainHandler.post {
            if (status != null) statusView.text = status
            if (output != null) outputView.text = output
        }
    }

    private fun setOutput(text: String) {
        mainHandler.post { outputView.text = text }
    }
}
