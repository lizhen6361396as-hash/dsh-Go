package io.github.ccch1mneyyy.dsh_app.pi

import android.content.Context
import io.github.ccch1mneyyy.dsh_app.runtime.RuntimeManifest
import java.io.File

/**
 * The PRoot prefix every in-rootfs guest child is started with.
 *
 * It is the runtime's **own** launch argv up to its `/usr/bin/env`, with the placeholders expanded
 * exactly as the engine expands them, so the binds, loader and flags stay the runtime's own and a
 * later launcher switch needs no second argv builder. Only the guest command differs per child.
 *
 * It was extracted from the Pi engine's process, which is gone; the agy ACP session
 * (`agy.AgyAcpProcess`) is the caller now, and it must not drift into a second, subtly different
 * proot invocation.
 */
internal object GuestLaunch {
    fun expand(context: Context, rootfs: File, tmp: File, value: String): String = value
        .replace("{NATIVE_LIB_DIR}", context.applicationInfo.nativeLibraryDir)
        .replace("{ROOTFS}", rootfs.canonicalPath)
        .replace("{TMP}", tmp.absolutePath)
        .replace("{FILES_DIR}", context.filesDir.absolutePath)
        .replace("{PORT}", "0")

    /** The proot prefix (everything before `/usr/bin/env`), with `--cwd=/root` pinned. */
    fun prefix(context: Context, manifest: RuntimeManifest, rootfs: File, tmp: File): List<String> {
        val envAt = manifest.launchArgv.indexOf("/usr/bin/env")
        val prefix = if (envAt > 1) {
            manifest.launchArgv.take(envAt).map { expand(context, rootfs, tmp, it) }
        } else {
            // An unexpected manifest: fall back to the runtime's own proot invocation (the same
            // prefix TawcrootLaunch pins) plus the binds a guest command needs.
            listOf(
                File(context.applicationInfo.nativeLibraryDir, "libproot.so").path,
                "--kill-on-exit", "--link2symlink", "--sysvipc", "-L", "-0",
                "--rootfs=${rootfs.canonicalPath}",
                "-b", "/dev", "-b", "/proc", "-b", "/sys",
                "-b", "${rootfs.canonicalPath}:${rootfs.canonicalPath}",
            )
        }
        return if (prefix.any { it.startsWith("--cwd=") }) prefix else prefix + "--cwd=/root"
    }
}
