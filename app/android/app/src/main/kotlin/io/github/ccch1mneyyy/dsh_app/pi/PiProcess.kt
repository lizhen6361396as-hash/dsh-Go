package io.github.ccch1mneyyy.dsh_app.pi

import android.content.Context
import android.os.Process as AndroidProcess
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.EngineMode
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostIdentity
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.PiModeAvailability
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.Trigger
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.TurnBusy
import io.github.ccch1mneyyy.dsh_app.runtime.RuntimeManifest
import io.github.ccch1mneyyy.dsh_app.runtime.RuntimeProcessOwnership
import io.github.ccch1mneyyy.dsh_app.runtime.RuntimeProcessReader
import io.github.ccch1mneyyy.dsh_app.runtime.TawcrootLinks
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.nio.file.Files
import java.nio.file.NoSuchFileException
import kotlin.concurrent.thread

/** A refusal the Flutter seam turns into a MethodChannel error code. */
class PiFailure(val code: String, val detail: String) : Exception(detail)

/**
 * One Pi rpc subprocess (`pi --mode rpc --no-session`) inside this app's own proot rootfs,
 * on a dedicated stdin/stdout pipe.
 *
 * The DSH engine is left exactly as it is: this class never reads `dsh-web.pid`, never touches
 * `DshService` or `RuntimeController`, and never edits the engine's launch command. The known
 * consequence is documented in the patch notes instead of being worked around: the engine's
 * stray cleanup treats any process carrying `--rootfs=<rootfs>` as its own, so starting or
 * stopping the engine also ends this child.
 *
 * The app's own PRoot invocation is reused read-only ([RuntimeManifest.launchArgv] up to
 * `/usr/bin/env`), so the binds, loader and flags stay the runtime's own; only the guest command
 * is replaced, by a fixed argv list with no shell and no caller-supplied arguments.
 */
class PiProcess(
    private val context: Context,
    private val manifest: RuntimeManifest,
    private val rootfs: File,
    private val listener: Listener,
    /** Set for a delegated child: its own agent dir, and no host record. */
    val agentDir: String? = null,
    /** False for a delegated child: it is not an independent host and must not be adopted as one. */
    private val recordAsHost: Boolean = true,
    /**
     * Which master a **delegated child** answers (its record is kept per direction, so both
     * directions can run at once). Ignored for a host.
     */
    private val delegatedDirection: EngineMode = EngineMode.DSH,
) {
    interface Listener {
        /** One bounded protocol record. Called from a reader thread. */
        fun onRecord(record: Map<String, Any?>)

        /** A fatal condition: the caller must stop the session and treat it as restartable. */
        fun onFatal(code: String, detail: String)
    }

    enum class State { STOPPED, STARTING, RUNNING, STOPPING, FAILED }

    @Volatile var state: State = State.STOPPED
        private set

    @Volatile var executable: String? = null
        private set

    @Volatile var startedAtMs: Long = 0L
        private set

    @Volatile var sent: Long = 0L
        private set

    @Volatile var received: Long = 0L
        private set

    @Volatile var stderrLines: Long = 0L
        private set

    @Volatile var exitCode: Int? = null
        private set

    @Volatile private var process: Process? = null
    @Volatile private var writer: OutputStream? = null
    @Volatile private var stopReason: String = "unknown"
    @Volatile private var finished: Boolean = false
    private var pidStarted: String? = null
    /** Why this child was started (`manual` / `automatic`); recorded, never used to decide. */
    @Volatile private var launchTrigger: String = "manual"

    /**
     * The exact argv this child was started with. Read by the delegation contract, which refuses
     * a delegation whose child is not the fixed program for the direction (no caller-supplied
     * argv, no MCP).
     */
    @Volatile var launchArgv: List<String> = emptyList()
        private set

    /**
     * An extra consumer of stdout records, used by the delegation adapter to correlate one
     * prompt's answer. Called on the reader thread before [Listener.onRecord]; it must not block.
     * There is exactly one (a delegation is single-hop by contract).
     */
    @Volatile var recordSink: ((String) -> Unit)? = null

    /** The identity of the live child, or null when it is not known yet / already gone. */
    @Volatile var identity: HostIdentity? = null
        private set

    /** Which launcher this child ended up under: `proot` (also for the fallback). */
    @Volatile var launchKind: String = "proot"
        private set

    /** One redacted line about the launch, carried in `status` for the details sheet. */
    @Volatile var launchNote: String? = null
        private set

    /** The proot child's PID, resolved once at start (see [resolveChildPid]). */
    @Volatile private var childPid: Int? = null

    /** What the one provisioning attempt at this start did; carried in `status` for the details sheet. */
    @Volatile private var provisionNote: String? = null

    /** The APK's own payload, opened only when a start finds no Pi in the guest. */
    private val payloadSource: PiPayloadSource by lazy { AssetPiPayloadSource(context.assets) }

    private val tmp = File(context.cacheDir, "pi-proot-tmp")
    private val pidRecord = File(context.cacheDir, "pi/pi.pid")
    private val stderrTail = ArrayDeque<String>()

    @Volatile private var outThread: Thread? = null
    @Volatile private var errThread: Thread? = null
    @Volatile private var waiter: Thread? = null

    /**
     * Starts the one Pi process. Refuses a second concurrent start instead of queueing or
     * replacing, so a rapid start/start never leaves two children behind.
     *
     * [trigger] is the arbitration reason the caller already obtained (`manual` / `automatic`);
     * it is written into the independent host's record, so a recovery can tell a person's choice
     * from an automatic one. Nothing here decides whether the start is allowed.
     */
    @Synchronized
    fun start(trigger: String = "manual"): Map<String, Any?> {
        if (!PiModeAvailability.ENABLED) {
            throw PiFailure("engine_unavailable", "Pi mode is temporarily disabled")
        }
        launchTrigger = trigger
        if (state == State.STARTING || state == State.RUNNING || state == State.STOPPING) {
            throw PiFailure("already_running", "Pi is ${state.name.lowercase()}")
        }
        if (!rootfs.isDirectory) throw PiFailure("rootfs_unavailable", "the runtime rootfs is not installed")
        // A fresh install or a reset leaves `opt/dsh-go/pi` absent: this is where the payload the
        // APK carries is published, once. A guest that already has Pi is left exactly as it is.
        val provision = PiProvisioner.ensure(rootfs, payloadSource)
        provisionNote = provision.note()
        val bin = resolveExecutable()
            ?: throw PiFailure("pi_not_installed", TRIED.joinToString(", ") + " · ${provision.note()}")
        state = State.STARTING
        try {
            // A child left by an earlier app run is ended by its recorded identity only.
            reapLeftover()
            tmp.mkdirs()
            val prootArgv = argv(bin)
            launchArgv = prootArgv
            val builder = ProcessBuilder(prootArgv).directory(context.filesDir)
            val env = builder.environment()
            env.clear()
            env["PATH"] = "/system/bin:/system/xbin"
            env["HOME"] = context.filesDir.absolutePath
            env["TMPDIR"] = tmp.absolutePath
            env["ANDROID_ROOT"] = System.getenv("ANDROID_ROOT") ?: "/system"
            env["ANDROID_DATA"] = System.getenv("ANDROID_DATA") ?: "/data"
            // A Pi-specific proot temp directory: the engine only prunes and inspects its own.
            env["PROOT_TMP_DIR"] = tmp.absolutePath
            manifest.launchEnv.forEach { (key, value) -> env[key] = expand(value) }
            prepareLaunch()
            childPid = null
            val started = builder.start()
            process = started
            // The marker is what the child's own argv carries: the guest-absolute path.
            childPid = resolveChildPid(PiWire.guestPath(bin))
            writer = started.outputStream
            executable = PiWire.guestPath(bin)
            startedAtMs = System.currentTimeMillis()
            sent = 0L
            received = 0L
            stderrLines = 0L
            exitCode = null
            stopReason = "unknown"
            finished = false
            synchronized(stderrTail) { stderrTail.clear() }
            state = State.RUNNING
            recordIdentity()
            outThread = thread(name = "pi-stdout", isDaemon = true) {
                readRecords(started.inputStream, onRecord = { text ->
                    received++
                    runCatching { recordSink?.invoke(text) }
                    listener.onRecord(mapOf("type" to "message", "line" to text))
                    true
                }, onOverflow = { overflow() })
            }
            errThread = thread(name = "pi-stderr", isDaemon = true) { readDiagnostics(started.errorStream) }
            waiter = thread(name = "pi-wait", isDaemon = true) {
                val code = runCatching { started.waitFor() }.getOrDefault(-1)
                finish(code)
            }
            return status()
        } catch (failure: PiFailure) {
            // `failed` stays visible through status() and a later start() may retry.
            state = State.FAILED
            throw failure
        } catch (error: Exception) {
            state = State.FAILED
            throw PiFailure("spawn_failed", "${error.message ?: error.javaClass.simpleName} · 启动方式 $launchKind")
        }
    }

    /** Writes one command record. Never blocks the platform thread: the seam calls it on its worker. */
    @Synchronized
    fun send(command: String) {
        val current = process
        val out = writer
        if (state != State.RUNNING || current == null || out == null || !current.isAlive) {
            throw PiFailure("not_running", "Pi is not running")
        }
        val reason = PiWire.commandReason(command)
        if (reason != null) throw PiFailure("invalid_message", reason)
        try {
            out.write(PiWire.record(command))
            out.flush()
            sent++
        } catch (error: Exception) {
            throw PiFailure("write_failed", error.message ?: error.javaClass.simpleName)
        }
    }

    /**
     * Ends this process deliberately: stdin EOF first (Pi finishes and exits on its own), then
     * SIGTERM, then SIGKILL, and SIGQUIT for a proot child that ignored all three. Idempotent.
     */
    @Synchronized
    fun stop(killedBy: String): Map<String, Any?> {
        val current = process
        if (current == null) {
            state = State.STOPPED
            return status()
        }
        if (state == State.STOPPING) return status()
        state = State.STOPPING
        stopReason = killedBy
        runCatching { writer?.close() }
        writer = null
        if (!awaitExit(current, 2_000)) {
            // proot ignores SIGTERM/SIGINT/SIGHUP, so destroy() alone is a no-op; SIGQUIT is the
            // one signal that takes proot *and every tracee* with it (runtime manifest `stop`).
            // SIGKILL comes last: killing proot alone cannot run --kill-on-exit and orphans node.
            val quit = signalIdentical(OsConstants.SIGQUIT)
            if (!quit) runCatching { current.destroy() }
            if (!awaitExit(current, 2_000)) {
                runCatching { current.destroyForcibly() }
                awaitExit(current, 1_000)
            }
        }
        finish(runCatching { current.exitValue() }.getOrDefault(-1))
        return status()
    }

    /** Safe from the platform thread: volatile reads only, never blocks on a stopping process. */
    fun status(): Map<String, Any?> = mapOf(
        "state" to state.name.lowercase(),
        // Named stage, so Dart can say *where* a start stopped instead of only
        // that it did not finish. `launch` says which launcher ran.
        "stage" to stageName(),
        "launch" to launchKind,
        "launchNote" to launchNote,
        "session" to "ephemeral",
        "executable" to executable,
        "pid" to childPid,
        "startedAtMs" to startedAtMs.takeIf { it > 0L },
        "sent" to sent,
        "received" to received,
        "stderrLines" to stderrLines,
        "exitCode" to exitCode,
        // Additive: Dart ignores keys it does not know, and the details sheet can show this.
        "provision" to provisionNote,
    )

    /**
     * A short, redacted stderr tail for the app's own diagnostics screen. Never pushed to the UI
     * automatically: raw stderr can carry paths, model names and tokens a regex does not catch.
     */
    fun diagnostics(): Map<String, Any?> {
        val tail = synchronized(stderrTail) { stderrTail.toList() }
        return mapOf("stderrTail" to tail, "sent" to sent, "received" to received, "exitCode" to exitCode)
    }

    /**
     * Ends a proot child this app spawned in an earlier run, and only that one: the record keeps
     * the PID together with the kernel start time, so a reused PID is never signalled. No /proc
     * scan and no argv matching — the engine's own cleanup matches by rootfs, which is far too
     * broad to copy here. Returns whether a leftover was ended.
     */
    fun reapLeftover(): Boolean {
        val record = PiPidRecord.read(pidRecord) ?: return false
        val (pid, startedAt) = record
        if (pid == AndroidProcess.myPid() || readStartTime(pid) != startedAt) {
            PiPidRecord.clear(pidRecord)
            return false
        }
        val uid = runCatching { Os.stat("/proc/$pid").st_uid }.getOrNull()
        if (uid != null && uid != AndroidProcess.myUid()) {
            PiPidRecord.clear(pidRecord)
            return false
        }
        runCatching { Os.kill(pid, OsConstants.SIGQUIT) }
        val deadline = System.nanoTime() + 2_000_000_000L
        while (readStartTime(pid) == startedAt && System.nanoTime() < deadline) Thread.sleep(50)
        if (readStartTime(pid) == startedAt) runCatching { Os.kill(pid, OsConstants.SIGKILL) }
        PiPidRecord.clear(pidRecord)
        return true
    }

    // ── internals ───────────────────────────────────────────────────────────────────────

    /** The fixed entry point inside the rootfs, or null when neither candidate exists. */
    fun resolveExecutable(): String? = TRIED.firstOrNull { File(rootfs, it).exists() }

    private fun expand(value: String): String = GuestLaunch.expand(context, rootfs, tmp, value)

    /** Fixed argv: the runtime's own PRoot prefix, then one literal guest command. No shell. */
    private fun argv(bin: String): List<String> {
        // `bin` is rootfs-relative (that is how the host checks it exists); the guest is told the
        // absolute path, because PRoot runs it with cwd=/root. See PiWire.guestPath.
        return GuestLaunch.prefix(context, manifest, rootfs, tmp) +
            PiWire.guestCommand(bin, GUEST_PATH, agentDir, childHome())
    }

    /** The child's own HOME: its isolated root when it is a delegated child, else the host's /root. */
    private fun childHome(): String {
        val dir = agentDir ?: return "/root"
        // `<home>/.pi/agent` → `<home>`
        return dir.substringBefore("/.pi/agent", dir).ifEmpty { "/root" }
    }

    private fun recordIdentity() {
        val pid = childPid ?: return
        val started = readStartTime(pid) ?: return
        pidStarted = started
        runCatching { PiPidRecord.write(pidRecord, pid, started) }
        // The independent host's record is written here, before anything can reap the child: it is
        // what makes the engine's cleanup leave this identity alone (see CooperativeOwnership).
        identity = HostIdentity(pid, started, AndroidProcess.myUid())
        runCatching {
            val identity = HostIdentity(pid, started, AndroidProcess.myUid())
            if (recordAsHost) {
                PiLifecycle.onStarted(context, identity, Trigger.parse(launchTrigger) ?: Trigger.MANUAL)
            } else {
                // A delegated child: recorded so the engine's cleanup leaves it alone and so it can be
                // reclaimed by identity, but never as an independent host. The record is per
                // direction: a DSH→Pi and a Pi→DSH child never overwrite each other.
                PiLifecycle.onDelegatedChild(context, identity, agentDir ?: PiLifecycle.AGENT_DIR, delegatedDirection)
            }
        }
    }

    private fun overflow() {
        stopReason = "overflow"
        listener.onFatal(PiWire.OVERFLOW, "a stdout record exceeded ${PiWire.MAX_RECORD_CHARS} characters")
    }

    private fun finish(code: Int) {
        var reason = "unknown"
        synchronized(this) {
            if (finished) return
            finished = true
            exitCode = code
            process = null
            childPid = null
            writer = null
            state = State.STOPPED
            reason = stopReason
            PiPidRecord.clear(pidRecord)
        }
        val expectedExit = reason == "user" || reason == "detach"
        if (recordAsHost) {
            runCatching { PiLifecycle.onExit(context, code, expectedExit, startedAtMs) }
        } else {
            runCatching { PiLifecycle.onDelegatedChildExit(context, delegatedDirection) }
        }
        // A turn cannot outlive the child that was answering it — but a *delegated* child must not
        // reset the host's turn counter, which belongs to another conversation. And this clears the
        // **Pi** count only: with both engines on, a Pi host exiting is not the end of a DSH turn
        // (a global reset here used to make a switch offer to cut a running DSH turn in half).
        if (recordAsHost) TurnBusy.resetEngine(EngineMode.PI)
        identity = null
        recordSink = null
        val record = mutableMapOf<String, Any?>(
            "type" to "exit",
            "code" to code,
            "expected" to expectedExit,
            "killedBy" to reason,
            "stage" to "exited",
            "launch" to launchKind,
        )
        // A child that dies within seconds of a start said why on stderr: one
        // redacted line is worth more than "exit code 1" on a phone nobody is
        // debugging.
        earlyExitHint(code)?.let { record["reason"] = it }
        listener.onRecord(record)
    }

    private fun stageName(): String = when (state) {
        State.STOPPED -> "stopped"
        State.STARTING -> "spawn"
        State.RUNNING -> "running"
        State.STOPPING -> "stopping"
        State.FAILED -> "failed"
    }

    /** The last redacted stderr line, only for a death right after the start. */
    private fun earlyExitHint(code: Int): String? {
        if (code == 0 || startedAtMs <= 0L) return null
        if (System.currentTimeMillis() - startedAtMs > EARLY_EXIT_MS) return null
        val line = synchronized(stderrTail) { stderrTail.lastOrNull() } ?: return null
        return line.take(200)
    }

    /**
     * Checks that PRoot can execute Pi's command without touching the guest tree.
     *
     * tawcroot stores a file that gets a second name as `<runtime>/tawcroot/link/<token>`
     * and leaves a symlink whose target is the literal `tawcroot:link:<token>`; only
     * tawcroot can read such a name. PRoot cannot, so a start whose exec path holds one
     * of those names dies with ENOENT before Pi prints anything.
     *
     * The DSH engine turns those names back into files, but only at *its* start, when
     * nothing else uses the tree. Pi starts while the engine may be running tawcroot on
     * this same rootfs, and the conversion is not a private operation: it rewrites
     * shared names (`usr/bin`, `opt/node`) and first replays the store's crash-recovery
     * journal. Doing that behind a live engine — and permanently duplicating user data —
     * is not Pi's to do. So this is a **read-only** preflight: the names Pi's command
     * needs are inspected, and a blocked one is reported as a stage instead.
     */
    private fun prepareLaunch() {
        launchKind = "proot"
        launchNote = null
        val blocked = blockedByTawcroot()
        if (blocked.isEmpty()) return
        launchNote = "tawcroot 链接未转换：${blocked.joinToString(", ")}"
        throw PiFailure(
            "links_blocked",
            "启动路径上仍是 tawcroot 链接（${blocked.joinToString(", ")}），PRoot 读不了；" +
                "Pi 不改写共享的 usr/bin、opt/node。请把 DSH 引擎的启动方式切到 PRoot 后重启引擎（它会在启动时转换这些名字），再启动 Pi",
        )
    }

    /**
     * The rootfs-relative names on Pi's exec path that are still tawcroot links.
     *
     * Read-only: `readSymbolicLink` on the exact names the launch touches — the resolved
     * executable, the shebang's `env`, and the Node the shebang resolves through
     * `GUEST_PATH`. Empty means PRoot can start this child as the tree is.
     */
    private fun blockedByTawcroot(): List<String> {
        val names = ArrayList<String>()
        fun check(relative: String) {
            val file = File(rootfs, relative)
            val target = try {
                Files.readSymbolicLink(file.toPath()).toString()
            } catch (_: java.nio.file.NotLinkException) {
                return
            } catch (_: java.nio.file.NoSuchFileException) {
                return
            } catch (_: IOException) {
                return
            }
            if (target.startsWith(TawcrootLinks.PREFIX)) names += relative
        }
        resolveExecutable()?.let(::check)
        check("usr/bin/env")
        check("opt/node/bin/node")
        check("usr/local/bin/node")
        return names
    }

    /**
     * Reads Pi's stdout as LF-separated records. Only LF ends a record (Pi's framing), one
     * trailing CR is dropped, and a record beyond [PiWire.MAX_RECORD_CHARS] is reported as an
     * overflow instead of being cut short.
     */
    private fun readRecords(input: InputStream, onRecord: (String) -> Boolean, onOverflow: () -> Unit) {
        val reader = input.reader(Charsets.UTF_8)
        val chunk = CharArray(8192)
        val line = StringBuilder()
        var overflowing = false
        try {
            while (true) {
                val read = reader.read(chunk)
                if (read < 0) break
                var start = 0
                var index = 0
                while (index < read) {
                    if (chunk[index] != '\n') {
                        index++
                        continue
                    }
                    if (overflowing) {
                        overflowing = false
                        line.setLength(0)
                        onOverflow()
                        return
                    }
                    line.append(chunk, start, index - start)
                    // A record can pass the tail check by ending inside the next chunk: bound it here too.
                    if (line.length > PiWire.MAX_RECORD_CHARS) {
                        line.setLength(0)
                        onOverflow()
                        return
                    }
                    var text = line.toString()
                    line.setLength(0)
                    if (text.endsWith("\r")) text = text.substring(0, text.length - 1)
                    if (!onRecord(text)) return
                    start = index + 1
                    index++
                }
                if (start < read && !overflowing) {
                    line.append(chunk, start, read - start)
                    if (line.length > PiWire.MAX_RECORD_CHARS) {
                        overflowing = true
                        line.setLength(0)
                    }
                }
            }
        } catch (_: Exception) {
            // A closed pipe is the normal end of this stream.
        }
    }

    /** stderr is diagnostics only: counted, and the last few redacted lines kept for `diagnostics`. */
    private fun readDiagnostics(input: InputStream) {
        readRecords(input, onRecord = { line ->
            stderrLines++
            synchronized(stderrTail) {
                stderrTail.addLast(PiWire.redact(line.take(200)))
                while (stderrTail.size > STDERR_TAIL) stderrTail.removeFirst()
            }
            true
        }, onOverflow = {
            // A very long stderr line is still only diagnostics: it never stops the session.
        })
    }

    private fun awaitExit(current: Process, millis: Long): Boolean {
        val deadline = System.nanoTime() + millis * 1_000_000L
        while (current.isAlive && System.nanoTime() < deadline) Thread.sleep(50)
        return !current.isAlive
    }

    /** Signals the child only while its PID still belongs to the process this instance spawned. */
    private fun signalIdentical(signal: Int): Boolean {
        val recorded = pidStarted ?: return false
        val pid = childPid ?: return false
        if (readStartTime(pid) != recorded) return false
        return runCatching {
            Os.kill(pid, signal)
            true
        }.getOrDefault(false)
    }

    /**
     * The PID of the proot child just spawned.
     *
     * `Process.pid()` does not exist in the Android SDK (it is a Java 9 addition; the Kotlin
     * build fails with `Unresolved reference 'pid'`), so the identity comes from /proc instead:
     * the direct child of this process, same uid, PRoot argv, and a cmdline that still carries
     * the fixed guest entry point. Bounded to ~2 s and only ever run once per start.
     */
    private fun resolveChildPid(marker: String): Int? {
        val mine = AndroidProcess.myPid()
        val uid = AndroidProcess.myUid()
        val deadline = System.nanoTime() + 2_000_000_000L
        while (System.nanoTime() < deadline) {
            val snapshot = runCatching { RuntimeProcessOwnership.scan(processReader, uid, mine) }.getOrNull()
            val hit = snapshot?.records?.firstOrNull { record ->
                record.parent == mine && record.proot && record.argv.any { it.contains(marker) }
            }
            if (hit != null) return hit.pid
            Thread.sleep(25)
        }
        return null
    }

    /** Reads only this app's uid; the same reader the engine uses for its own children. */
    private val processReader = object : RuntimeProcessReader {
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

    /** `/proc/<pid>/stat` field 22: the kernel's start time, the only cheap PID identity. */
    private fun readStartTime(pid: Int): String? = try {
        File("/proc/$pid/stat").readText().substringAfterLast(") ").trim().split(Regex(" +")).getOrNull(19)
    } catch (_: Exception) {
        null
    }

    companion object {
        /** Fixed candidates inside the rootfs. Nothing here is caller-controlled. */
        /** Where a Pi tree may live inside the rootfs; owned by [PiProvisioner], used here to resolve. */
        val TRIED: List<String> = PiProvisioner.TRIED

        /** The bundled Node resolves Pi's `#!/usr/bin/env node` shebang. */
        private const val GUEST_PATH = "/opt/node/bin:/usr/local/bin:/usr/bin:/bin"

        private const val STDERR_TAIL = 8

        /** A death this soon after a start is reported with its stderr hint. */
        private const val EARLY_EXIT_MS = 8_000L
    }
}
