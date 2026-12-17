// SPDX-License-Identifier: GPL-3.0-only
package dev.fervflow.brazonative

/**
 * Library directories of the Ubuntu rootfs in the order glibc ld.so searches them.
 * Must stay in sync with k_rootfs_lib_dirs in native/hook/hook/paths.c.
 */
object LibraryPath {
    val DIRS = listOf(
        "/lib/aarch64-linux-gnu",
        "/usr/lib/aarch64-linux-gnu",
        "/lib/arm-linux-gnueabihf",
        "/usr/lib/arm-linux-gnueabihf",
        "/lib",
        "/usr/lib",
        "/usr/local/lib",
        "/usr/lib/systemd",
        "/lib/systemd",
        "/usr/lib/aarch64-linux-gnu/systemd",
        "/lib/aarch64-linux-gnu/systemd",
        "/usr/lib/arm-linux-gnueabihf/systemd",
        "/lib/arm-linux-gnueabihf/systemd",
    )

    fun forRoot(root: String): String = DIRS.joinToString(":") { root + it }
}
