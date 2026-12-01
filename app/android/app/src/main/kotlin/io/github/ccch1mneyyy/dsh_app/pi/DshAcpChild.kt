package io.github.ccch1mneyyy.dsh_app.pi

import android.content.Context
import android.os.Process as AndroidProcess
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.AcpWire
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostIdentity
import io.github.ccch1mneyyy.dsh_app.runtime.RuntimeManifest
import io.github.ccch1mneyyy.dsh_app.runtime.RuntimeProcessOwnership
import io.github.ccch1mneyyy.dsh_app.runtime.RuntimeProcessReader
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.NoSuchFileException

/**
 * The DSH engine as a **child** of Pi: `dsh --profile acp` inside the app's rootfs.
 *
 * This is the other half of the cooperation: when Pi is the selected engine, Pi owns the main chat
 * and may delegate one task to the engine. The child is a different identity by construction:
 *
 *  - its own `HOME` and its own `DSH_HOME` (`/root/.dsh-pi-child`), so it can never read or write
 *    the master's `/root/.pi/agent`, and the engine's own `/root/.dsh` is not touched either;
 *  - a cleared environment with an allowlist — **no cross-engine credentials**: the child inherits
 *    no API key, token or auth file from the master or from the engine;
 *  - the fixed program (`--profile acp`), no MCP server, no session dir;
 *  - its own identity record (pid + /proc start time + uid), so stopping it is a signal to exactly
 *    that process and never to "whatever looks like dsh".
 *
 * If the child has no model configured it answers with an ACP error; that error is returned as the
 * delegation's result instead of being hidden.
 */
class DshAcpChild(
    private val context: Context,
    private val manifest: RuntimeManifest,
    private val rootfs: File,
) {
    data class Spawned(
        val process: Process,
        val transport: AcpTransport,
        val identity: HostIdentity,
        val argv: List<String>,
    )

    private val tmp = File(context.cacheDir, "dsh-acp-tmp")

    /**
     * Starts the one child. Refuses a second one while this object's child is alive (the caller is
     * also gated app-wide by `DelegationGate`).
     */
    /** The exact argv this child would be started with (no process): checked before spawning. */
    fun argv(scope: String = "default"): List<String> {
        val bin = TRIED.firstOrNull { File(rootfs, it).exists() } ?: TRIED.first()
        return GuestLaunch.prefix(context, manifest, rootfs, tmp) + guestCommand(bin, scope)
    }

    @Synchronized
    fun start(scope: String = "default"): Spawned {
        if (!rootfs.isDirectory) throw PiFailure("rootfs_unavailable", "the runtime rootfs is not installed")
        val bin = TRIED.firstOrNull { File(rootfs, it).exists() }
            ?: throw PiFailure("dsh_not_installed", TRIED.joinToString(", "))
        tmp.mkdirs()
        val argv = GuestLaunch.prefix(context, manifest, rootfs, tmp) + guestCommand(bin, scope)
        val builder = ProcessBuilder(argv).directory(context.filesDir)
        val env = builder.environment()
        env.clear()
        env["PATH"] = "/system/bin:/system/xbin"
        env["HOME"] = CHILD_HOME_HOST.let { File(rootfs, it).path }
        env["TMPDIR"] = tmp.absolutePath
        env["ANDROID_ROOT"] = System.getenv("ANDROID_ROOT") ?: "/system"
        env["ANDROID_DATA"] = System.getenv("ANDROID_DATA") ?: "/data"
        env["PROOT_TMP_DIR"] = tmp.absolutePath
        // The prefix is the runtime's own `libproot.so` argv, and PRoot cannot exec the guest
        // without the variables that argv expects (`PROOT_LOADER`, `PROOT_L2S_DIR`,
        // `LD_LIBRARY_PATH`, `PROOT_TMP_DIR`). PiProcess already copies them from the manifest;
        // a child started without them dies before its first ACP message.
        manifest.launchEnv.forEach { (key, value) -> env[key] = GuestLaunch.expand(context, rootfs, tmp, value) }
        val started = builder.start()
        val pid = resolveChildPid() ?: run {
            runCatching { started.destroyForcibly() }
            throw PiFailure("dsh_identity_unknown", "the child did not identify itself")
        }
        val startTime = startTime(pid) ?: run {
            runCatching { started.destroyForcibly() }
            throw PiFailure("dsh_identity_unknown", "the child has no start time")
        }
        return Spawned(
            process = started,
            transport = AcpProcessTransport(started),
            identity = HostIdentity(pid, startTime, AndroidProcess.myUid()),
            argv = argv,
        )
    }

    fun stop(child: Spawned?) {
        child ?: return
        runCatching { child.transport.close() }
        runCatching {
            if (!child.process.waitFor(1, java.util.concurrent.TimeUnit.SECONDS)) {
                signalIdentical(child.identity, OsConstants.SIGQUIT)
                if (!child.process.waitFor(1, java.util.concurrent.TimeUnit.SECONDS)) {
                    child.process.destroyForcibly()
                }
            }
        }
    }

    /**
     * The fixed guest command. `env -i` is the whole point: the child starts with these five
     * variables and nothing else, so no credential of either engine can leak into it.
     */
    fun guestCommand(bin: String, scope: String = "default"): List<String> = listOf(
        "/usr/bin/env", "-i",
        "HOME=$CHILD_HOME",
        // One state home per scope: two chats never share a child session store.
        "DSH_HOME=$CHILD_HOME/scopes/$scope/.dsh",
        "PATH=$GUEST_PATH",
        "TMPDIR=/tmp",
        "TERM=dumb",
        "/${bin.trimStart('/')}",
        "--profile", "acp",
    )

    private fun signalIdentical(identity: HostIdentity, signal: Int) {
        if (startTime(identity.pid) != identity.startTime) return
        runCatching { Os.kill(identity.pid, signal) }
    }

    /** The PID of the proot child just spawned: direct child, same uid, carrying the fixed program. */
    private fun resolveChildPid(): Int? {
        val mine = AndroidProcess.myPid()
        val uid = AndroidProcess.myUid()
        val deadline = System.nanoTime() + 2_000_000_000L
        while (System.nanoTime() < deadline) {
            val snapshot = runCatching { RuntimeProcessOwnership.scan(reader, uid, mine) }.getOrNull()
            val hit = snapshot?.records?.firstOrNull { record ->
                record.parent == mine && record.argv.any { it == "--profile" } && record.argv.any { it == "acp" }
            }
            if (hit != null) return hit.pid
            Thread.sleep(25)
        }
        return null
    }

    private fun startTime(pid: Int): String? = try {
        File("/proc/$pid/stat").readText().substringAfterLast(") ").trim().split(Regex(" +")).getOrNull(19)
    } catch (_: Exception) {
        null
    }

    private val reader = object : RuntimeProcessReader {
        override fun pids(): List<Int> = (File("/proc").listFiles() ?: throw IOException("cannot enumerate /proc"))
            .mapNotNull { it.name.toIntOrNull() }
        override fun uid(pid: Int): Int? = try {
            Os.stat("/proc/$pid").st_uid
        } catch (error: ErrnoException) {
            if (error.errno == OsConstants.ENOENT || error.errno == OsConstants.ESRCH) null else throw error
        } catch (_: NoSuchFileException) {
            null
        }
        private fun text(pid: Int, name: String): String =
            Files.readAllBytes(File("/proc/$pid/$name").toPath()).toString(Charsets.UTF_8)
        override fun stat(pid: Int): String = text(pid, "stat")
        override fun command(pid: Int): String = text(pid, "cmdline")
        override fun environment(pid: Int): String = text(pid, "environ")
        override fun cwd(pid: Int): String = Os.readlink("/proc/$pid/cwd")
    }

    companion object {
        /** The child's own state home inside the guest: never the master's, never the engine's. */
        const val CHILD_HOME = "/root/.dsh-pi-child"

        private const val CHILD_HOME_HOST = "root/.dsh-pi-child"
        private const val GUEST_PATH = "/opt/node/bin:/usr/local/bin:/usr/bin:/bin"

        /** Fixed candidates inside the rootfs; nothing here is caller-controlled. */
        val TRIED = listOf("usr/local/bin/dsh", "opt/node/bin/dsh", "usr/bin/dsh")
    }
}
