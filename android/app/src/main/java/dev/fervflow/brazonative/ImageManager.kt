// SPDX-License-Identifier: GPL-3.0-only
package dev.fervflow.brazonative

import android.content.Context
import android.system.Os
import android.util.Base64
import android.util.Log
import org.json.JSONObject
import java.io.File
import java.io.FileInputStream
import java.nio.file.FileVisitResult
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.SimpleFileVisitor
import java.nio.file.attribute.BasicFileAttributes
import java.security.KeyFactory
import java.security.MessageDigest
import java.security.PublicKey
import java.security.Signature
import java.security.spec.X509EncodedKeySpec

/**
 * Manages the pinned Gate 1 test image: local import from the app-specific
 * external files directory, manifest signature verification, loader/libc hash
 * guard (fail-closed) and the guest environment.
 */
class ImageManager(private val context: Context) {

    companion object {
        const val TAG = "BrazoImage"
        const val APP_VERSION = "0.3.0-gate2"
        const val RUNTIME_ABI = 1
        const val HOOK_ABI = 1
        const val DEFAULT_IMAGE_ID = "gate1-20261217"

        const val MANIFEST_NAME = "manifest.json"
        const val SIGNATURE_NAME = "manifest.json.sig"
        const val ROOTFS_NAME = "rootfs"

        const val PUBKEY_ASSET = "brazo-manifest-pub.pem"
        // Accepted import file names in the app-specific external files dir,
        // newest naming first, with Gate 1 names kept for compatibility.
        val IMPORT_MANIFESTS = listOf("brazo-manifest.json", "gate2-manifest.json", "gate1-manifest.json")
        val IMPORT_SIGNATURES = listOf("brazo-manifest.json.sig", "gate2-manifest.json.sig", "gate1-manifest.json.sig")
        val IMPORT_ARCHIVES = listOf("brazo-rootfs.tar.gz", "gate2-rootfs.tar.gz", "gate1-rootfs.tar.gz")
    }

    data class LoaderTarget(
        val path: String,
        val buildId: String,
        val patchedSha256: String,
        val patchedSize: Long,
    )

    data class ImageManifest(
        val imageId: String,
        val architecture: String,
        val runtimeAbi: Int,
        val hookAbi: Int,
        val minAppVersion: String,
        val hookPath: String,
        val hookSha256: String,
        val archiveSha256: String,
        val archiveSize: Long,
        val loaderTargets: List<LoaderTarget>,
        val rawBytes: ByteArray,
    )

    data class Verification(
        val ok: Boolean,
        val imageId: String?,
        val manifest: ImageManifest?,
        val error: String?,
    )

    data class ImportResult(
        val ok: Boolean,
        val imageId: String?,
        val error: String?,
        val message: String,
    )

    val imagesDir: File = File(context.filesDir, "images").apply { mkdirs() }
    val homeDir: File = File(context.filesDir, "home").apply { mkdirs() }
    val stateDir: File = File(context.filesDir, "state").apply { mkdirs() }
    val logsDir: File = File(context.filesDir, "logs").apply { mkdirs() }

    fun externalDir(): File =
        context.getExternalFilesDir(null) ?: File(context.filesDir, "external").apply { mkdirs() }

    fun nativeLibraryDir(): String = context.applicationInfo.nativeLibraryDir

    fun imageDir(imageId: String): File = File(imagesDir, imageId)
    fun rootfsDir(imageId: String): File = File(imageDir(imageId), ROOTFS_NAME)
    fun manifestFile(imageId: String): File = File(imageDir(imageId), MANIFEST_NAME)
    fun signatureFile(imageId: String): File = File(imageDir(imageId), SIGNATURE_NAME)
    private fun activeImageFile(): File = File(stateDir, "active_image.txt")

    fun activeImageId(): String? {
        val f = activeImageFile()
        if (f.isFile) {
            val id = f.readText().trim()
            if (id.isNotEmpty() && manifestFile(id).isFile) return id
        }
        val dirs = imagesDir.listFiles()?.filter {
            it.isDirectory && File(it, MANIFEST_NAME).isFile
        } ?: emptyList()
        return if (dirs.size == 1) dirs[0].name else null
    }

    fun verifyImage(imageId: String): Verification {
        val dir = imageDir(imageId)
        val root = rootfsDir(imageId)
        val mf = manifestFile(imageId)
        val sig = signatureFile(imageId)

        if (!root.isDirectory) {
            return Verification(false, imageId, null, "image rootfs missing: ${root.absolutePath}")
        }
        if (!mf.isFile || !sig.isFile) {
            return Verification(false, imageId, null,
                "image manifest or signature missing in ${dir.absolutePath}")
        }
        val mbytes = mf.readBytes()
        val sbytes = sig.readBytes()
        verifySignature(mbytes, sbytes)?.let {
            return Verification(false, imageId, null, it)
        }
        val m = try {
            parseManifest(mbytes)
        } catch (e: Exception) {
            return Verification(false, imageId, null, "manifest parse error: ${e.message}")
        }
        if (m.imageId != imageId) {
            return Verification(false, imageId, null,
                "manifest image_id '${m.imageId}' does not match directory '$imageId'")
        }
        if (m.architecture != "arm64-v8a") {
            return Verification(false, imageId, null,
                "unsupported image architecture '${m.architecture}' (expected arm64-v8a)")
        }
        if (m.runtimeAbi != RUNTIME_ABI) {
            return Verification(false, imageId, null,
                "runtime ABI mismatch: image=${m.runtimeAbi}, app=$RUNTIME_ABI; refusing to launch")
        }
        if (m.hookAbi != HOOK_ABI) {
            return Verification(false, imageId, null,
                "hook ABI mismatch: image=${m.hookAbi}, app=$HOOK_ABI; refusing to launch")
        }
        if (compareVersions(APP_VERSION, m.minAppVersion) < 0) {
            return Verification(false, imageId, null,
                "image requires app version >= ${m.minAppVersion} (app is $APP_VERSION); refusing to launch")
        }

        val hookFile = File(root, m.hookPath.removePrefix("/"))
        if (!hookFile.isFile) {
            return Verification(false, imageId, null,
                "hook library missing in image: ${m.hookPath}; refusing to launch")
        }
        val hookSha = sha256File(hookFile)
        if (hookSha != m.hookSha256) {
            return Verification(false, imageId, null,
                "hook hash mismatch for ${m.hookPath}: got=$hookSha expected=${m.hookSha256}; refusing to launch")
        }

        for (t in m.loaderTargets) {
            val f = File(root, t.path)
            if (!f.isFile) {
                return Verification(false, imageId, null,
                    "loader/libc missing: ${t.path}; refusing to launch")
            }
            if (f.length() != t.patchedSize) {
                return Verification(false, imageId, null,
                    "loader/libc size mismatch for ${t.path}: got=${f.length()} expected=${t.patchedSize} " +
                        "(build_id=${t.buildId}); refusing to launch")
            }
            val sha = sha256File(f)
            if (sha != t.patchedSha256) {
                return Verification(false, imageId, null,
                    "loader/libc identity mismatch for ${t.path}: sha256=$sha " +
                        "expected patched=${t.patchedSha256} (build_id=${t.buildId}); " +
                        "unknown or tampered glibc/loader build; refusing to launch")
            }
        }
        Log.i(TAG, "image $imageId verified (hook $hookSha, ${m.loaderTargets.size} loader/libc targets ok)")
        return Verification(true, imageId, m, null)
    }

    fun importFromExternal(force: Boolean = true, log: (String) -> Unit = {}): ImportResult {
        val ext = externalDir().apply { mkdirs() }
        val srcManifest = IMPORT_MANIFESTS.map { File(ext, it) }.firstOrNull { it.isFile }
        val srcSig = IMPORT_SIGNATURES.map { File(ext, it) }.firstOrNull { it.isFile }
        val srcArchive = IMPORT_ARCHIVES.map { File(ext, it) }.firstOrNull { it.isFile }
        if (srcManifest == null || srcSig == null || srcArchive == null) {
            val missing = ArrayList<String>()
            if (srcManifest == null) missing.add(IMPORT_MANIFESTS.joinToString(" | "))
            if (srcSig == null) missing.add(IMPORT_SIGNATURES.joinToString(" | "))
            if (srcArchive == null) missing.add(IMPORT_ARCHIVES.joinToString(" | "))
            return ImportResult(false, null,
                "missing import file(s) in ${ext.absolutePath}: ${missing.joinToString(", ")}", "")
        }

        val mbytes = srcManifest.readBytes()
        val sbytes = srcSig.readBytes()
        verifySignature(mbytes, sbytes)?.let {
            return ImportResult(false, null, it, "")
        }
        val m = try {
            parseManifest(mbytes)
        } catch (e: Exception) {
            return ImportResult(false, null, "manifest parse error: ${e.message}", "")
        }
        if (m.architecture != "arm64-v8a") {
            return ImportResult(false, m.imageId, "unsupported image architecture '${m.architecture}'", "")
        }
        if (!Regex("^[A-Za-z0-9._-]+$").matches(m.imageId)) {
            return ImportResult(false, null, "invalid image_id '${m.imageId}'", "")
        }
        if (compareVersions(APP_VERSION, m.minAppVersion) < 0) {
            return ImportResult(false, m.imageId,
                "image requires app version >= ${m.minAppVersion} (app is $APP_VERSION)", "")
        }
        if (!force && verifyImage(m.imageId).ok) {
            activeImageFile().writeText(m.imageId)
            return ImportResult(true, m.imageId, null, "image ${m.imageId} already installed and verified")
        }

        log("verifying archive checksum ...")
        val (archiveSha, archiveSize) = sha256AndSize(srcArchive)
        if (archiveSha != m.archiveSha256 || archiveSize != m.archiveSize) {
            return ImportResult(false, m.imageId,
                "archive checksum/size mismatch: got sha256=$archiveSha size=$archiveSize, " +
                    "expected sha256=${m.archiveSha256} size=${m.archiveSize}", "")
        }

        val dir = imageDir(m.imageId).apply { mkdirs() }
        val staging = File(dir, "rootfs.staging")
        if (staging.exists()) staging.deleteRecursively()
        staging.mkdirs()

        log("extracting rootfs archive ...")
        val tarOut = StringBuilder()
        val tarCode: Int
        try {
            val p = ProcessBuilder(
                "/system/bin/tar", "-x", "-o", "-z", "-f",
                srcArchive.absolutePath, "-C", staging.absolutePath
            ).redirectErrorStream(true).start()
            p.inputStream.bufferedReader().use { reader ->
                val buf = CharArray(4096)
                while (true) {
                    val n = reader.read(buf)
                    if (n <= 0) break
                    if (tarOut.length < 8192) tarOut.append(buf, 0, n)
                }
            }
            tarCode = p.waitFor()
        } catch (e: Exception) {
            staging.deleteRecursively()
            return ImportResult(false, m.imageId, "tar extraction failed to start: ${e.message}", "")
        }
        if (tarCode != 0) {
            staging.deleteRecursively()
            return ImportResult(false, m.imageId,
                "tar extraction failed (exit $tarCode): ${tarOut.toString().takeLast(500)}", "")
        }
        // Toybox tar run as the app UID applies the app's umask (077) to every
        // extracted file. Restore standard permissions so binaries/libraries are
        // readable/executable by the guest tooling (e.g. Hyprland requires
        // others-exec on Xwayland) while keeping the exec/non-exec distinction.
        try {
            normalizeExtractedPermissions(staging)
        } catch (e: Exception) {
            staging.deleteRecursively()
            return ImportResult(false, m.imageId, "permission normalisation failed: ${e.message}", "")
        }

        val tmpMf = File(dir, "$MANIFEST_NAME.tmp")
        val tmpSig = File(dir, "$SIGNATURE_NAME.tmp")
        tmpMf.writeBytes(mbytes)
        tmpSig.writeBytes(sbytes)
        if (manifestFile(m.imageId).exists()) manifestFile(m.imageId).delete()
        if (signatureFile(m.imageId).exists()) signatureFile(m.imageId).delete()
        if (!tmpMf.renameTo(manifestFile(m.imageId))) {
            staging.deleteRecursively()
            return ImportResult(false, m.imageId, "could not install manifest", "")
        }
        if (!tmpSig.renameTo(signatureFile(m.imageId))) {
            staging.deleteRecursively()
            return ImportResult(false, m.imageId, "could not install manifest signature", "")
        }

        val root = rootfsDir(m.imageId)
        val old = File(dir, "rootfs.old")
        if (old.exists()) old.deleteRecursively()
        if (root.exists()) {
            if (!root.renameTo(old)) {
                staging.deleteRecursively()
                return ImportResult(false, m.imageId, "could not move old rootfs aside", "")
            }
        }
        if (!staging.renameTo(root)) {
            if (old.exists()) old.renameTo(root)
            return ImportResult(false, m.imageId, "could not activate extracted rootfs", "")
        }

        val verify = verifyImage(m.imageId)
        if (!verify.ok) {
            root.deleteRecursively()
            if (old.exists()) old.renameTo(root)
            return ImportResult(false, m.imageId, verify.error ?: "image verification failed", "")
        }
        if (old.exists()) old.deleteRecursively()
        activeImageFile().writeText(m.imageId)
        Log.i(TAG, "imported and verified image ${m.imageId}")
        return ImportResult(true, m.imageId, null, "imported and verified image ${m.imageId} (${archiveSize} bytes)")
    }

    private fun normalizeExtractedPermissions(root: File) {
        val dirMode = "755".toInt(8)
        val execMode = "755".toInt(8)
        val fileMode = "644".toInt(8)
        Files.walkFileTree(root.toPath(), object : SimpleFileVisitor<Path>() {
            override fun preVisitDirectory(dir: Path, attrs: BasicFileAttributes): FileVisitResult {
                Os.chmod(dir.toString(), dirMode)
                return FileVisitResult.CONTINUE
            }

            override fun visitFile(file: Path, attrs: BasicFileAttributes): FileVisitResult {
                if (attrs.isSymbolicLink || !attrs.isRegularFile) return FileVisitResult.CONTINUE
                val mode = if (Files.isExecutable(file)) execMode else fileMode
                Os.chmod(file.toString(), mode)
                return FileVisitResult.CONTINUE
            }
        })
    }

    fun buildGuestEnv(imageId: String): Map<String, String> {
        val root = rootfsDir(imageId)
        val rootPath = root.absolutePath
        val hookPath = File(root, "usr/lib/libbrazo-hook.so").absolutePath
        val execRunner = File(context.applicationInfo.nativeLibraryDir, "libdexec.so").absolutePath
        val cert = File(root, "etc/ssl/certs/ca-certificates.crt").absolutePath
        val certDir = File(root, "etc/ssl/certs").absolutePath + ":/system/etc/security/cacerts"
        val tmpDir = File(root, "tmp").apply { mkdirs() }

        return linkedMapOf(
            "HOME" to homeDir.absolutePath,
            "BRAZO_ROOT" to rootPath,
            "BRAZO_EXEC_RUNNER" to execRunner,
            "BRAZO_EXEC_BIN" to File(root, "lib/ld-linux-aarch64.so.1").absolutePath,
            "BRAZO_IDS" to "1000,1000,1000:1000,1000,1000:1000",
            "TMPDIR" to tmpDir.absolutePath,
            "PATH" to "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "LD_PRELOAD" to hookPath,
            "LD_LIBRARY_PATH" to LibraryPath.forRoot(rootPath),
            "GLIBC_TUNABLES" to "glibc.pthread.rseq=0",
            "LANG" to "C.UTF-8",
            "LC_ALL" to "C.UTF-8",
            "LOCPATH" to "$rootPath/usr/lib/locale",
            "USER" to "brazo",
            "LOGNAME" to "brazo",
            "SHELL" to "/bin/bash",
            "HOSTNAME" to "localhost",
            "TERM" to "xterm-256color",
            "COLORTERM" to "truecolor",
            "TZDIR" to "$rootPath/usr/share/zoneinfo",
            "TZ" to "UTC",
            "SSL_CERT_FILE" to cert,
            "SSL_CERT_DIR" to certDir,
            "CURL_CA_BUNDLE" to cert,
            "NODE_EXTRA_CA_CERTS" to cert,
            "REQUESTS_CA_BUNDLE" to cert,
            "GCONV_PATH" to "$rootPath/usr/lib/aarch64-linux-gnu/gconv",
            "GODEBUG" to "netdns=cgo",
        )
    }

    fun verifySignature(manifestBytes: ByteArray, signatureBytes: ByteArray): String? {
        return try {
            val pem = context.assets.open(PUBKEY_ASSET).bufferedReader().use { it.readText() }
            val b64 = pem.lines()
                .filter { it.isNotBlank() && !it.startsWith("-----") }
                .joinToString("")
            val keyBytes = Base64.decode(b64, Base64.DEFAULT)
            val pub: PublicKey = KeyFactory.getInstance("Ed25519")
                .generatePublic(X509EncodedKeySpec(keyBytes))
            val verifier = Signature.getInstance("Ed25519")
            verifier.initVerify(pub)
            verifier.update(manifestBytes)
            if (!verifier.verify(signatureBytes)) {
                "manifest signature verification failed (invalid Ed25519 signature)"
            } else {
                null
            }
        } catch (e: Exception) {
            "manifest signature verification error: ${e.javaClass.simpleName}: ${e.message}"
        }
    }

    private fun parseManifest(bytes: ByteArray): ImageManifest {
        val o = JSONObject(String(bytes, Charsets.UTF_8))
        val guard = o.getJSONObject("loader_guard")
        val targetsJson = guard.getJSONArray("targets")
        val targets = ArrayList<LoaderTarget>(targetsJson.length())
        for (i in 0 until targetsJson.length()) {
            val t = targetsJson.getJSONObject(i)
            targets.add(
                LoaderTarget(
                    path = t.getString("path"),
                    buildId = t.getString("build_id"),
                    patchedSha256 = t.getString("patched_sha256"),
                    patchedSize = t.getLong("patched_size"),
                )
            )
        }
        val hook = o.getJSONObject("hook")
        val archive = o.getJSONObject("archive")
        return ImageManifest(
            imageId = o.getString("image_id"),
            architecture = o.getString("architecture"),
            runtimeAbi = o.getInt("runtime_abi"),
            hookAbi = o.getInt("hook_abi"),
            minAppVersion = o.getString("min_app_version"),
            hookPath = hook.getString("path"),
            hookSha256 = hook.getString("sha256"),
            archiveSha256 = archive.getString("sha256"),
            archiveSize = archive.getLong("size"),
            loaderTargets = targets,
            rawBytes = bytes,
        )
    }

    private fun compareVersions(a: String, b: String): Int {
        fun nums(s: String): List<Int> =
            s.substringBefore('-').split('.').mapNotNull { it.toIntOrNull() }
        val pa = nums(a)
        val pb = nums(b)
        for (i in 0 until maxOf(pa.size, pb.size)) {
            val x = pa.getOrElse(i) { 0 }
            val y = pb.getOrElse(i) { 0 }
            if (x != y) return x.compareTo(y)
        }
        return 0
    }

    fun sha256File(file: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        FileInputStream(file).use { input ->
            val buf = ByteArray(1 shl 16)
            while (true) {
                val n = input.read(buf)
                if (n <= 0) break
                md.update(buf, 0, n)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    private fun sha256AndSize(file: File): Pair<String, Long> {
        val md = MessageDigest.getInstance("SHA-256")
        var total = 0L
        FileInputStream(file).use { input ->
            val buf = ByteArray(1 shl 16)
            while (true) {
                val n = input.read(buf)
                if (n <= 0) break
                md.update(buf, 0, n)
                total += n
            }
        }
        return Pair(md.digest().joinToString("") { "%02x".format(it) }, total)
    }
}
