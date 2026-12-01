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
        // The prefix above is the runtime's own `libproot.so` argv, and PRoot cannot exec its guest
        // without the variables that argv expects: the loader it hands to the kernel
        // (`PROOT_LOADER`), the link2symlink directory (`PROOT_L2S_DIR`) and the directory those
        // libraries live in (`LD_LIBRARY_PATH`). The runtime declares all of them in its manifest,
        // so exactly those names are copied here and nothing else — the allowlist stays closed.
        for (name in AgyAcpPolicy.PROOT_ENV_NAMES) {
            val value = manifest.launchEnv[name] ?: continue
            env[name] = io.github.ccch1mneyyy.dsh_app.pi.GuestLaunch.expand(appContext, rootfs, tmp, value)
        }
        val started = builder.start()
        // `Process.pid()` is a Java 9 addition the Android SDK does not carry (the same reason
        // PiProcess and DshAcpChild resolve it from /proc), so the identity of the child just
        // spawned comes from the runtime's own ownership scan.
        val pid = resolveChildPid() ?: run {
            runCatching { started.destroyForcibly() }
            throw AgyAcpFailure(AgyAcpCodes.IDENTITY_UNKNOWN)
        }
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

    /**
     * The PID of the child just spawned: the direct child of this process, same uid, whose argv
     * still carries the fixed guest program. Bounded to ~2 s and run once per start.
     *
     * This reuses [io.github.ccch1mneyyy.dsh_app.runtime.RuntimeProcessOwnership.scan] — the scan
     * the engine and both ACP launchers already trust — instead of adding a fourth way to read
     * /proc. Only the marker is agy's own.
     */
    private fun resolveChildPid(): Int? {
        val mine = android.os.Process.myPid()
        val uid = android.os.Process.myUid()
        val deadline = System.nanoTime() + 2_000_000_000L
        while (System.nanoTime() < deadline) {
            val snapshot = runCatching {
                io.github.ccch1mneyyy.dsh_app.runtime.RuntimeProcessOwnership.scan(processReader, uid, mine)
            }.getOrNull()
            val hit = snapshot?.records?.firstOrNull { record ->
                record.parent == mine &&
                    record.argv.any { it.contains(AgyAcpPolicy.AGENT_GUEST_PATH) } &&
                    record.argv.any { it == "acp" }
            }
            if (hit != null) return hit.pid
            Thread.sleep(25)
        }
        return null
    }

    /** Reads only this app's uid, through the interface the runtime's scan already defines. */
    private val processReader = object : io.github.ccch1mneyyy.dsh_app.runtime.RuntimeProcessReader {
        override fun pids(): List<Int> = (java.io.File("/proc").listFiles()
            ?: throw java.io.IOException("cannot enumerate /proc"))
            .mapNotNull { it.name.toIntOrNull() }

        override fun uid(pid: Int): Int? = try {
            android.system.Os.stat("/proc/$pid").st_uid
        } catch (error: android.system.ErrnoException) {
            if (error.errno == android.system.OsConstants.ENOENT ||
                error.errno == android.system.OsConstants.ESRCH
            ) {
                null
            } else {
                throw error
            }
        }

        private fun text(pid: Int, name: String): String =
            java.nio.file.Files.readAllBytes(java.io.File("/proc/$pid/$name").toPath())
                .toString(Charsets.UTF_8)

        override fun stat(pid: Int): String = text(pid, "stat")
        override fun command(pid: Int): String = text(pid, "cmdline")
        override fun environment(pid: Int): String = text(pid, "environ")
        override fun cwd(pid: Int): String = android.system.Os.readlink("/proc/$pid/cwd")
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
