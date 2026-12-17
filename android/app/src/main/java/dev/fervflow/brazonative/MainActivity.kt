// SPDX-License-Identifier: GPL-3.0-only
package dev.fervflow.brazonative

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.text.InputType
import android.util.Log
import android.view.Gravity
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import java.io.File
import java.util.concurrent.Executors

/**
 * Gate 1 minimal session/test UI. The empty WP0 placeholder is replaced by:
 *   - image import from the app-specific external files dir
 *   - a command input that runs a guest command and shows stdout/stderr/exit
 *   - intent extras for automated Gate 1 correctness/benchmark runs:
 *       --ez import true
 *       --es command "<shell command>"   (or --es script "<shell command>")
 *       --es result "<filename in external files dir>"
 *       --el timeout_ms <milliseconds>
 */
class MainActivity : Activity() {

    private lateinit var manager: ImageManager
    private lateinit var statusView: TextView
    private lateinit var outputView: TextView
    private lateinit var commandInput: EditText
    private val worker = Executors.newSingleThreadExecutor { r ->
        Thread(r, "BrazoNativeWorker").apply { isDaemon = true }
    }
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        manager = ImageManager(this)

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(32, 32, 32, 32)
        }
        statusView = TextView(this).apply {
            textSize = 14f
            setTextIsSelectable(true)
        }
        root.addView(statusView, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        val buttons = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        val importButton = Button(this).apply { text = "Import image" }
        val runButton = Button(this).apply { text = "Run command" }
        buttons.addView(importButton)
        buttons.addView(runButton)
        root.addView(buttons)

        commandInput = EditText(this).apply {
            hint = "Guest command, e.g. /usr/bin/id; /usr/bin/uname -a"
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE
            minLines = 2
            setText("/usr/bin/id; echo exit=$?")
        }
        root.addView(commandInput, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        val scroll = ScrollView(this)
        outputView = TextView(this).apply {
            textSize = 12f
            typeface = android.graphics.Typeface.MONOSPACE
            setTextIsSelectable(true)
            gravity = Gravity.TOP or Gravity.START
            setText(R.string.wp0_placeholder)
        }
        scroll.addView(outputView)
        root.addView(scroll, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
        setContentView(root)

        importButton.setOnClickListener {
            worker.execute {
                setUi("Importing image ...", "")
                val r = manager.importFromExternal(force = true) { msg ->
                    runOnUiThread { statusView.text = msg }
                }
                refreshStatus()
                if (r.ok) {
                    setOutput("[import] ${r.message}")
                } else {
                    setOutput("[import error] ${r.error}")
                }
            }
        }
        runButton.setOnClickListener {
            val cmd = commandInput.text.toString()
            worker.execute { runAndShow(cmd, timeoutMs = 300_000L, resultFile = null) }
        }

        refreshStatus()
        handleIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIntent(intent)
    }

    private fun handleIntent(intent: Intent?) {
        if (intent == null) return
        if (intent.getBooleanExtra("import", false)) {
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
        setUi("Running guest command ...", "Running:\n$command\n")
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
                "No image installed.\nPush gate1-rootfs.tar.gz, gate1-manifest.json and " +
                    "gate1-manifest.json.sig to:\n${manager.externalDir().absolutePath}"
            } else {
                val v = manager.verifyImage(id)
                if (v.ok) {
                    "Image $id verified (hook ABIs ok, loader/libc hashes match manifest)."
                } else {
                    "Image $id FAILED verification:\n${v.error}"
                }
            }
            setUi(text, null)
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

    override fun onDestroy() {
        worker.shutdownNow()
        super.onDestroy()
    }
}
