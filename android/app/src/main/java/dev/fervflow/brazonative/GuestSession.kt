// SPDX-License-Identifier: GPL-3.0-only
package dev.fervflow.brazonative

import android.util.Log
import java.io.File
import java.util.concurrent.TimeUnit

/**
 * Runs a long-lived guest session command (normally /usr/local/bin/brazo-session)
 * against the host Wayland socket in the app's filesDir/run directory.
 */
object GuestSession {
    private const val TAG = ImageManager.TAG

    class Handle(
        val process: Process,
        val logFile: File,
        val command: String,
    ) {
        fun stop() {
            try {
                process.destroy()
                if (!process.waitFor(3, TimeUnit.SECONDS)) {
                    process.destroyForcibly()
                }
            } catch (_: Exception) {
                try { process.destroyForcibly() } catch (_: Exception) {}
            }
        }
    }

    fun launch(
        manager: ImageManager,
        runDir: File,
        command: String,
        logFile: File,
        onExit: (Int) -> Unit,
    ): Handle? {
        val imageId = manager.activeImageId() ?: return null
        val verification = manager.verifyImage(imageId)
        if (!verification.ok) {
            Log.e(TAG, "session launch refused: ${verification.error}")
            return null
        }
        val root = manager.rootfsDir(imageId)
        val bash = File(root, "usr/bin/bash")
        val ldSo = File(root, "lib/ld-linux-aarch64.so.1")
        val libdexec = File(manager.nativeLibraryDir(), "libdexec.so")
        if (!bash.isFile || !ldSo.exists() || !libdexec.isFile) {
            Log.e(TAG, "session launch refused: guest binaries missing")
            return null
        }
        runDir.mkdirs()
        logFile.parentFile?.mkdirs()

        val env = manager.buildGuestEnv(imageId).toMutableMap()
        // The hook leaves /data paths untouched, so the guest connects to the
        // host Wayland socket at its real app-private path (short enough for
        // sockaddr_un.sun_path without the hook's hashed fallback).
        env["XDG_RUNTIME_DIR"] = runDir.absolutePath
        env["WAYLAND_DISPLAY"] = "wayland-0"
        env["XDG_SESSION_TYPE"] = "wayland"
        env["XDG_CURRENT_DESKTOP"] = "Hyprland"
        env["XDG_SESSION_DESKTOP"] = "Hyprland"
        env["XDG_SESSION_CLASS"] = "user"
        env["BRAZO_SESSION"] = "1"

        val args = listOf(
            libdexec.absolutePath,
            "--argv0", "bash",
            bash.absolutePath,
            "-c", command,
        )
        return try {
            val pb = ProcessBuilder(args)
            pb.directory(manager.homeDir)
            pb.redirectErrorStream(true)
            pb.redirectOutput(ProcessBuilder.Redirect.appendTo(logFile))
            val genv = pb.environment()
            genv.clear()
            genv.putAll(env)
            val p = pb.start()
            Thread({
                var code = -1
                try {
                    code = p.waitFor()
                } catch (_: InterruptedException) {
                    try { p.destroyForcibly() } catch (_: Exception) {}
                }
                Log.i(TAG, "guest session exited with $code")
                onExit(code)
            }, "BrazoGuestSessionWait").apply { isDaemon = true; start() }
            Log.i(TAG, "guest session started: $command (log ${logFile.absolutePath})")
            Handle(p, logFile, command)
        } catch (e: Exception) {
            Log.e(TAG, "failed to start guest session: ${e.message}")
            null
        }
    }
}
