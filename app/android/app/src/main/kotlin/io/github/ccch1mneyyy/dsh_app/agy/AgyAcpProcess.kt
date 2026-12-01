package io.github.ccch1mneyyy.dsh_app.agy

/**
 * One PRoot child running the stock `agy acp`, and nothing else about it.
 *
 * This class is the "process" half of the ACP integration and deliberately knows nothing about
 * ACP: it builds the fixed argv, starts the child inside the app's own rootfs with the same PRoot
 * prefix the runtime itself uses, records the child's identity (pid **and** kernel start time
 * **and** uid), and stops exactly that process. The pipes belong to
 * `AgyAcpClient` — there is one reader, and it is the protocol client's.
 *
 * Isolation, all of it visible in [argv]:
 *
 *  - the program is `/root/.local/bin/agy acp`, the stock binary, no extra flag;
 *  - `env -i` with a six-variable allowlist: no `DSH_*`, no `PI_*`, no key, no token, no path into
 *    another engine's state;
 *  - `HOME=/root` is the agent's **own** home: its login state stays its own business — this app
 *    never reads, copies or writes it;
 *  - stdio only: nothing here opens a socket, so no network listener exists to reach the child.
 */
internal class AgyAcpProcess(
    private val appContext: android.content.Context,
    private val manifest: io.github.ccch1mneyyy.dsh_app.runtime.RuntimeManifest,
    private val rootfs: java.io.File,
) {
    data class Spawned(
        val process: Process,
        val identity: io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostIdentity,
        val argv: List<String>,
    )

    private val tmp = java.io.File(appContext.cacheDir, "agy-acp-tmp")

    /** The exact argv, including the runtime's own proot prefix. Checked before anything spawns. */
    fun argv(): List<String> =
        io.github.ccch1mneyyy.dsh_app.pi.GuestLaunch.prefix(appContext, manifest, rootfs, tmp) + AgyAcpPolicy.GUEST_COMMAND

    /** The stock agent inside the rootfs; a missing binary is a clear refusal, not a failed start. */
    fun agentInstalled(): Boolean = java.io.File(rootfs, AgyAcpPolicy.AGENT_GUEST_PATH.trimStart('/')).isFile

    fun start(): Spawned {
        if (!rootfs.isDirectory) throw AgyAcpFailure(AgyAcpCodes.ROOTFS_UNAVAILABLE)
        if (!agentInstalled()) throw AgyAcpFailure(AgyAcpCodes.AGENT_NOT_INSTALLED)
        tmp.mkdirs()
        val argv = argv()
        if (!AgyAcpPolicy.commandMatches(argv)) throw AgyAcpFailure(AgyAcpCodes.PROGRAM_MISMATCH)
        val builder = ProcessBuilder(argv).directory(appContext.filesDir)
        val env = builder.environment()
        // Cleared first: the child gets the proot variables it needs and nothing of this app's own.
        env.clear()
        env["PATH"] = "/system/bin:/system/xbin"
        env["TMPDIR"] = tmp.absolutePath
        env["ANDROID_ROOT"] = System.getenv("ANDROID_ROOT") ?: "/system"
        env["ANDROID_DATA"] = System.getenv("ANDROID_DATA") ?: "/data"
        env["PROOT_TMP_DIR"] = tmp.absolutePath
        val started = builder.start()
        val pid = started.pid()
        val startTime = startTimeOf(pid) ?: run {
            runCatching { started.destroyForcibly() }
            throw AgyAcpFailure(AgyAcpCodes.IDENTITY_UNKNOWN)
        }
        return Spawned(
            process = started,
            identity = io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostIdentity(pid, startTime, android.os.Process.myUid()),
            argv = argv,
        )
    }

    /**
     * Stops exactly [spawned].
     *
     * The proot child is asked to exit first (`--kill-on-exit` takes its tracees with it); only a
     * child that does not exit is signalled, and only after its identity still matches — a reused
     * PID is never signalled.
     */
    fun stop(spawned: Spawned?) {
        spawned ?: return
        val process = spawned.process
        if (!process.isAlive) return
        runCatching { process.destroy() }
        if (waitFor(process, 1_000)) return
        if (startTimeOf(spawned.identity.pid) == spawned.identity.startTime) {
            runCatching { android.system.Os.kill(spawned.identity.pid, android.system.OsConstants.SIGQUIT) }
        }
        if (waitFor(process, 1_000)) return
        runCatching { process.destroyForcibly() }
        waitFor(process, 500)
    }

    fun exitCode(spawned: Spawned?): Int? = try {
        spawned?.process?.takeIf { !it.isAlive }?.exitValue()
    } catch (_: IllegalThreadStateException) {
        null
    }

    private fun waitFor(process: Process, ms: Long): Boolean =
        runCatching { process.waitFor(ms, java.util.concurrent.TimeUnit.MILLISECONDS) }.getOrDefault(false)

    companion object {
        /** Field 22 of `/proc/<pid>/stat`: the kernel's start time for that PID. */
        fun startTimeOf(pid: Int): String? = try {
            java.io.File("/proc/$pid/stat").readText().substringAfterLast(") ").trim().split(Regex(" +")).getOrNull(19)
        } catch (_: Exception) {
            null
        }

        /** True only while [identity] is still the very same live process. */
        fun alive(identity: io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostIdentity): Boolean =
            identity.valid && startTimeOf(identity.pid) == identity.startTime

        /** The guest program a live identity is running, read once: used only to refuse a kill. */
        fun describes(identity: io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostIdentity): Boolean = try {
            val cmdline = java.io.File("/proc/${identity.pid}/cmdline").readBytes().toString(Charsets.UTF_8)
            cmdline.split('\u0000').any { it.endsWith("/agy") } && cmdline.contains("acp")
        } catch (_: Exception) {
            false
        }
    }
}

/** A refusal with one of [AgyAcpCodes]: never a half-started process. */
internal class AgyAcpFailure(val code: String) : Exception(code)
