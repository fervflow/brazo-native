// SPDX-License-Identifier: GPL-3.0-only
package dev.fervflow.brazonative

import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.util.concurrent.TimeUnit

/**
 * Runs a guest command through libdexec.so + Ubuntu's ld.so + bash and
 * captures stdout, stderr and the exit status separately.
 */
object GuestRunner {

    data class RunResult(
        val exitCode: Int,
        val stdout: String,
        val stderr: String,
        val timedOut: Boolean,
        val error: String?,
    )

    fun run(
        manager: ImageManager,
        command: String,
        timeoutMs: Long = 120_000L,
        log: (String) -> Unit = {},
    ): RunResult = runWithImage(manager, manager.activeImageId(), command, timeoutMs, log)

    fun runWithImage(
        manager: ImageManager,
        imageId: String?,
        command: String,
        timeoutMs: Long = 120_000L,
        log: (String) -> Unit = {},
    ): RunResult {
        if (imageId == null) {
            return RunResult(-1, "", "", false,
                "no image installed; push $IMAGE_HINT to ${manager.externalDir().absolutePath} and import")
        }
        val verification = manager.verifyImage(imageId)
        if (!verification.ok) {
            return RunResult(-1, "", "", false,
                "VERIFY_FAILED: ${verification.error ?: "image verification failed"}")
        }
        val root = manager.rootfsDir(imageId)
        val bash = File(root, "usr/bin/bash")
        if (!bash.isFile) {
            return RunResult(-1, "", "", false, "guest bash missing: ${bash.absolutePath}")
        }
        val ldSo = File(root, "lib/ld-linux-aarch64.so.1")
        if (!ldSo.exists()) {
            return RunResult(-1, "", "", false, "guest dynamic linker missing: ${ldSo.absolutePath}")
        }
        val nativeLibDir = manager.nativeLibraryDir()
        val libdexec = File(nativeLibDir, "libdexec.so")
        if (!libdexec.isFile) {
            return RunResult(-1, "", "", false,
                "libdexec.so missing in nativeLibraryDir ($nativeLibDir); " +
                    "was the APK built with useLegacyPackaging=true and jniLibs?")
        }

        val env = manager.buildGuestEnv(imageId)
        val args = listOf(
            libdexec.absolutePath,
            "--argv0", "bash",
            bash.absolutePath,
            "-c", command
        )
        log("exec ${libdexec.absolutePath} (guest ${imageId})")
        val process = try {
            val pb = ProcessBuilder(args)
            pb.directory(manager.homeDir)
            val genv = pb.environment()
            genv.clear()
            genv.putAll(env)
            pb.start()
        } catch (e: Exception) {
            return RunResult(-1, "", "", false,
                "failed to start guest runner: ${e.javaClass.simpleName}: ${e.message}")
        }

        val out = ByteArrayOutputStream()
        val err = ByteArrayOutputStream()
        val tOut = Thread({ copyStream(process.inputStream, out) }, "BrazoGuestStdout").apply { start() }
        val tErr = Thread({ copyStream(process.errorStream, err) }, "BrazoGuestStderr").apply { start() }

        var timedOut = false
        try {
            if (!process.waitFor(timeoutMs, TimeUnit.MILLISECONDS)) {
                timedOut = true
                process.destroyForcibly()
                process.waitFor(5, TimeUnit.SECONDS)
            }
        } catch (e: InterruptedException) {
            process.destroyForcibly()
            timedOut = true
            Thread.currentThread().interrupt()
        }
        try { tOut.join(5000) } catch (_: InterruptedException) {}
        try { tErr.join(5000) } catch (_: InterruptedException) {}
        val exitCode = try {
            process.exitValue()
        } catch (_: IllegalThreadStateException) {
            -1
        }
        return RunResult(
            exitCode = exitCode,
            stdout = out.toString("UTF-8"),
            stderr = err.toString("UTF-8"),
            timedOut = timedOut,
            error = null,
        )
    }

    private fun copyStream(input: InputStream, out: ByteArrayOutputStream) {
        try {
            val buf = ByteArray(8192)
            while (true) {
                val n = input.read(buf)
                if (n <= 0) break
                synchronized(out) { out.write(buf, 0, n) }
            }
        } catch (_: Exception) {
        } finally {
            try { input.close() } catch (_: Exception) {}
        }
    }

    fun formatResult(result: RunResult): String = buildString {
        appendLine("ERROR=${result.error ?: ""}")
        appendLine("EXIT=${result.exitCode}")
        appendLine("TIMED_OUT=${result.timedOut}")
        appendLine("STDOUT_BEGIN")
        append(result.stdout)
        if (result.stdout.isNotEmpty() && !result.stdout.endsWith("\n")) appendLine()
        appendLine("STDOUT_END")
        appendLine("STDERR_BEGIN")
        append(result.stderr)
        if (result.stderr.isNotEmpty() && !result.stderr.endsWith("\n")) appendLine()
        appendLine("STDERR_END")
    }

    private const val IMAGE_HINT = "rootfs tar.gz, manifest.json and manifest.json.sig (Gate 3/2/1 names)"
}
