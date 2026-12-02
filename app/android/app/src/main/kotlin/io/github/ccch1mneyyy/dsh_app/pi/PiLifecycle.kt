package io.github.ccch1mneyyy.dsh_app.pi

import android.content.Context
import android.os.Process as AndroidProcess
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.CooperativeOwnership
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.EngineMode
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostIdentity
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostRecord
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostRecordCodec
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.IndependentArbitration
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.IndependentCode
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.Observation
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.PiModeAvailability
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.RuntimeFingerprint
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.Step
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.Trigger
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.Verdict
import io.github.ccch1mneyyy.dsh_app.runtime.RuntimeController
import io.github.ccch1mneyyy.dsh_app.runtime.RuntimeManifest
import io.github.ccch1mneyyy.dsh_app.runtime.RuntimeProcessOwnership
import io.github.ccch1mneyyy.dsh_app.runtime.RuntimeProcessReader
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.NoSuchFileException
import java.nio.file.StandardCopyOption
import kotlin.concurrent.thread

/**
 * The independent Pi host's lifecycle owner: one record, one decision, three start paths.
 *
 * Pi 模式 runs Pi as its own process (`pi --mode rpc --no-session`) inside the app's rootfs. That
 * makes it *independent* of the engine's lifecycle, and it also makes it look engine-owned to the
 * engine's cleanup — the collision `RuntimeProcessOwnership` documents. This object is the app's
 * side of the answer:
 *
 *  - it writes the one record that says "this identity is an independent host of this build"
 *    ([HostRecord]) and clears it when the host ends;
 *  - it decides every start through [IndependentArbitration], whether the person pressed 启动
 *    ([Trigger.MANUAL]), the app came up on its own ([Trigger.AUTOMATIC]) or the previous attempt
 *    or process ended badly ([Trigger.RECOVERY]);
 *  - on a boot or an APK upgrade ([Trigger.PROCESS_REPLACED]) it reclaims the old child by
 *    identity and starts nothing.
 *
 * What it never does: signal a process it cannot match by pid *and* start time, adopt a child it
 * did not start, start a second child, or decide anything from a guess. Every failure path returns
 * the arbitration's own code, which is what the Flutter side shows.
 */
object PiLifecycle {
    /** The engine's state home inside the guest: the host must never write here. */
    const val ENGINE_HOME = "/root/.dsh"

    /** Pi's own identity home inside the guest (`HOME=/root`, so Pi's default `~/.pi/agent`). */
    const val AGENT_DIR = "/root/.pi/agent"

    /** App-private record path, shared read-only with the engine's cleanup. */
    private const val RECORD_DIR = "pi"
    private const val RECORD_NAME = "independent.host"

    /**
     * One delegated-child record **per direction** (`delegated.child.dsh` / `delegated.child.pi`), so
     * a DSH→Pi and a Pi→DSH delegation running at the same time cannot overwrite each other's
     * exemption: with one file only the last writer would be exempt, and the engine's cleanup would
     * reap the other child.
     */
    private const val DELEGATED_PREFIX = "delegated.child"

    /** v29's single file: still read, so an upgrade does not lose a live child's exemption. */
    private const val DELEGATED_LEGACY = "delegated.child"

    /**
     * What this host is, in one word: an **independent** Pi host.
     *
     * It is not a "child" of the engine and it is not a "master" of one either: the two engines are
     * independent switches and either may delegate to the other (see `DelegationMount`). The role is
     * therefore a property of *this host*, not of a global mode.
     */
    const val ROLE_INDEPENDENT = "independent"

    /** One hop: the child is never given a delegation of its own (see DelegationContract). */
    const val DEPTH = 1

    /** Consecutive early exits, the same bar `LaunchStart` uses for the engine. */
    private const val PREFS = "pi-independent"
    private const val K_STRIKES = "strikes"

    /** Flutter's store, where the Pi auto-start preference lives (`flutter.pi_auto_start`). */
    private const val FLUTTER_PREFS = "FlutterSharedPreferences"
    private const val K_AUTO_START = "flutter.pi_auto_start"

    /** A death this soon after a start counts as a failure to start, not as a run. */
    private const val EARLY_EXIT_MS = 8_000L

    /** What the last decision was, for `status` and the app's own diagnostics. */
    data class Last(val verdict: Verdict, val fingerprint: String, val atMs: Long)

    @Volatile private var last: Last? = null

    /** A start the automatic path already authorised, waiting for the Flutter side to attach. */
    @Volatile private var pendingAuto: Verdict? = null

    @Volatile private var launchHandled = false

    // ── entry points ────────────────────────────────────────────────────────────────────

    /**
     * The automatic path: called once per process from `LaunchStart` (activity create). It
     * reconciles the record and, when the preference allows it, authorises one automatic start for
     * the Flutter side to claim. It never starts a child on its own: a Pi host with no event sink
     * would be a process nobody can talk to.
     */
    fun onActivityCreate(context: Context) {
        if (launchHandled) return
        launchHandled = true
        val app = context.applicationContext
        thread(name = "pi-independent", isDaemon = true) {
            val verdict = runCatching { authorize(app, Trigger.AUTOMATIC) }.getOrNull() ?: return@thread
            if (verdict.allowed) pendingAuto = verdict
        }
    }

    /**
     * A boot or an APK upgrade: the old child belongs to a build that is gone. Reclaim it by
     * identity and start nothing. This runs beside the existing keep-alive rescheduling, never
     * instead of it.
     */
    fun onProcessReplaced(context: Context) {
        val app = context.applicationContext
        thread(name = "pi-independent", isDaemon = true) {
            runCatching { authorize(app, Trigger.PROCESS_REPLACED) }
        }
    }

    /** The automatic start the launch path authorised, if any. Claimed once by the plugin. */
    fun takePendingAutoStart(): Verdict? {
        val value = pendingAuto
        pendingAuto = null
        return value
    }

    /**
     * The one decision a start goes through. Steps that are not "start" (reclaim by identity,
     * clear a dead record) are applied here; starting the child is the caller's job, so the
     * decision stays testable and a refusal can never half-start anything.
     */
    @Synchronized
    fun authorize(context: Context, trigger: Trigger): Verdict {
        val app = context.applicationContext
        val record = readRecord(app)
        val observation = observe(app, record)
        val verdict = IndependentArbitration.decide(trigger, observation)
        apply(app, verdict, record, observation.observed)
        last = Last(verdict, observation.fingerprint, System.currentTimeMillis())
        return verdict
    }

    /**
     * Records the delegated child this app spawned for one task (not an independent host), in
     * [direction]'s own file.
     *
     * Same identity, same codec, one file per direction: the engine's cleanup leaves it alone while
     * the record matches the installed build, and [stopHost] never touches it — a delegated child
     * belongs to the delegation that started it, and is stopped by it.
     */
    fun onDelegatedChild(context: Context, identity: HostIdentity, agentDir: String, direction: EngineMode) {
        if (!identity.valid) return
        val app = context.applicationContext
        val record = HostRecord(
            identity = identity,
            agentDir = agentDir,
            engineHome = ENGINE_HOME,
            fingerprint = fingerprint(app),
            startedAtMs = System.currentTimeMillis(),
            trigger = Trigger.MANUAL.wire,
        )
        runCatching { writeRecord(delegatedFile(app, direction), record) }
    }

    fun onDelegatedChildExit(context: Context, direction: EngineMode) {
        runCatching { Files.deleteIfExists(delegatedFile(context.applicationContext, direction).toPath()) }
    }

    /** The delegated child recorded for [direction], if any. */
    fun readDelegatedChild(context: Context, direction: EngineMode): HostRecord? = try {
        val file = delegatedFile(context.applicationContext, direction)
        if (!file.isFile) null else HostRecordCodec.decode(file.readText())
    } catch (_: Exception) {
        null
    }

    private fun delegatedFile(context: Context, direction: EngineMode): File =
        File(File(context.filesDir, RECORD_DIR), "$DELEGATED_PREFIX.${direction.wire}")

    /** The v29 single record. Read-only: nothing writes it any more. */
    fun legacyDelegatedFile(context: Context): File =
        File(File(context.filesDir, RECORD_DIR), DELEGATED_LEGACY)

    /** Records the child this app just spawned. Written before anything else can reap it. */
    fun onStarted(context: Context, identity: HostIdentity, trigger: Trigger) {
        if (!identity.valid) return
        val app = context.applicationContext
        val record = HostRecord(
            identity = identity,
            agentDir = AGENT_DIR,
            engineHome = ENGINE_HOME,
            fingerprint = fingerprint(app),
            startedAtMs = System.currentTimeMillis(),
            trigger = if (trigger == Trigger.AUTOMATIC) Trigger.AUTOMATIC.wire else Trigger.MANUAL.wire,
        )
        runCatching { writeRecord(app, record) }
    }

    /** The child ended. The record goes with it; an early, unexpected death counts a strike. */
    fun onExit(context: Context, code: Int, expected: Boolean, startedAtMs: Long) {
        val app = context.applicationContext
        runCatching { clearRecord(app) }
        val early = !expected && startedAtMs > 0L && System.currentTimeMillis() - startedAtMs < EARLY_EXIT_MS
        runCatching {
            val prefs = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val strikes = if (early) prefs.getInt(K_STRIKES, 0) + 1 else 0
            prefs.edit().putInt(K_STRIKES, strikes).apply()
        }
    }

    /**
     * The App's read-only view of this host: everything the UI may display about it, and nothing it
     * could use to invent state.
     *
     * Ownership boundary, in one place: this host is **independent** (`role = independent`,
     * `depth = 1`), one process of its own, and it is neither the master nor the child of the other
     * engine — a delegation is a property of one call, not of this host. The UI reads this map; it
     * never writes role state, never starts the child on its own and never shows a delegation it did
     * not observe. `started` is only ever a recorded identity, `verdict` only ever a decision this
     * class made.
     */
    fun status(context: Context): Map<String, Any?> {
        val app = context.applicationContext
        val record = readRecord(app)
        val verdict = last
        val state = ModeStore.read(app)
        return mapOf(
            "role" to ROLE_INDEPENDENT,
            "piOn" to state.piOn,
            "dshOn" to state.dshOn,
            "depth" to DEPTH,
            "started" to (record != null),
            "verdict" to verdict?.verdict?.code,
            "trigger" to record?.trigger,
            "record" to record?.let {
                mapOf(
                    "pid" to it.identity.pid,
                    "startedAtMs" to it.startedAtMs,
                    "agentDir" to it.agentDir,
                    "fingerprintMatches" to RuntimeFingerprint.matches(it.fingerprint, fingerprint(app)),
                )
            },
            "steps" to verdict?.verdict?.steps?.map { it.type },
            "notes" to verdict?.verdict?.notes,
            "strikes" to strikes(app),
            "autoStart" to autoStart(app),
            "exempt" to (record?.let { CooperativeOwnership.exemptions(it, fingerprint(app)).isNotEmpty() } ?: false),
            "atMs" to verdict?.atMs,
        )
    }

    /** Whether the engine's cleanup is currently leaving the recorded host alone. Diagnostics. */
    fun exemptionInForce(context: Context, rootfs: File): Boolean {
        val app = context.applicationContext
        val record = readRecord(app) ?: return false
        val manifest = runCatching { RuntimeManifest.load(app) }.getOrNull() ?: return false
        return CooperativeOwnership.exemptions(record, fingerprint(app, manifest, rootfs)).isNotEmpty()
    }

    /**
     * Stops the recorded host. Called from **one** place: turning the Pi switch off
     * (`AppModeController.setEngine(pi, on = false)`), plus the app's own shutdown paths.
     *
     * Reclaim by identity only, then clear the record: no arbitration, because turning a switch off
     * is not a start attempt — the host must simply not exist while the Pi switch is off. It never
     * touches the DSH engine (that is the other switch) and never touches a delegated child (that
     * belongs to the delegation that started it). Returns true when the record is gone (nothing
     * recorded, or the child is confirmed gone).
     */
    fun stopHost(context: Context): Boolean {
        val app = context.applicationContext
        val record = readRecord(app) ?: return true
        val observed = liveIdentity(record.identity.pid)
        if (observed != null && observed.sameAs(record.identity) && record.identity.uid == AndroidProcess.myUid()) {
            reclaim(record.identity)
        }
        runCatching { clearRecord(app) }
        val after = liveIdentity(record.identity.pid)
        return after == null || !after.sameAs(record.identity)
    }

    /**
     * Coarse, record-derived phase of this host, for the `mode` map: null when this app never
     * recorded one, `"running"` when the recorded identity is still alive and unchanged,
     * `"stale"` when it is not (a record a later decision will reclaim).
     */
    fun phase(context: Context): String? {
        val app = context.applicationContext
        val record = readRecord(app) ?: return null
        val observed = liveIdentity(record.identity.pid)
        return if (observed != null && observed.sameAs(record.identity)) "running" else "stale"
    }

    // ── observation ────────────────────────────────────────────────────────────────────

    private fun observe(app: Context, record: HostRecord?): Observation {
        val controller = runCatching { RuntimeController.get(app) }.getOrNull()
        val phase = controller?.phase?.wire ?: "unknown"
        val resetting = controller?.isResetting ?: false
        val observed = record?.let { liveIdentity(it.identity.pid) }
        return Observation(
            piOn = ModeStore.read(app).piOn,
            phase = phase,
            resetting = resetting,
            record = record,
            observed = observed,
            observationComplete = procReadable(),
            fingerprint = fingerprint(app),
            agentDir = AGENT_DIR,
            engineHome = ENGINE_HOME,
            liveForeignHosts = foreignHosts(record?.identity?.pid),
            autoStart = autoStart(app),
            strikes = strikes(app),
            recoveryAllowed = !resetting && phase != RuntimeController.Phase.INSTALLING.wire,
        )
    }

    /**
     * Cached for the life of the process: the app build and the bundled runtime cannot change
     * while this process runs, and `status` is read on the platform thread.
     */
    @Volatile private var cachedFingerprint: String? = null

    private fun fingerprint(app: Context): String {
        cachedFingerprint?.let { return it }
        val value = runCatching {
            val manifest = RuntimeManifest.load(app)
            fingerprint(app, manifest, rootfs(app))
        }.getOrElse {
            RuntimeFingerprint.of(app.packageName, versionCode(app), "unknown", "unknown", rootfs(app).canonicalPath)
        }
        cachedFingerprint = value
        return value
    }

    private fun fingerprint(app: Context, manifest: RuntimeManifest, rootfs: File): String =
        RuntimeFingerprint.of(app.packageName, versionCode(app), manifest.runtimeVersion, manifest.abi, rootfs.canonicalPath)

    private fun rootfs(app: Context): File = File(app.filesDir, "runtime/rootfs")

    private fun versionCode(app: Context): Long = try {
        @Suppress("DEPRECATION")
        app.packageManager.getPackageInfo(app.packageName, 0).versionCode.toLong()
    } catch (_: Exception) {
        0L
    }

    private fun autoStart(app: Context): Boolean =
        PiModeAvailability.ENABLED && app.getSharedPreferences(FLUTTER_PREFS, Context.MODE_PRIVATE).getBoolean(K_AUTO_START, false)

    private fun strikes(app: Context): Int =
        app.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getInt(K_STRIKES, 0)

    /**
     * Live hosts in this direction that this app did not start: a Pi rpc child of this uid whose
     * argv carries `--mode rpc` and a `pi` entry point. Counted, never signalled.
     */
    private fun foreignHosts(excludingPid: Int?): Int = try {
        val snapshot = RuntimeProcessOwnership.scan(reader, AndroidProcess.myUid(), AndroidProcess.myPid())
        snapshot.records.count { record ->
            record.pid != excludingPid && record.proot &&
                record.argv.any { it == "rpc" } && record.argv.any { it.endsWith("/pi") || it == "pi" } &&
                record.argv.any { it == "--mode" }
        }
    } catch (_: Exception) {
        0
    }

    private fun procReadable(): Boolean = try {
        File("/proc").list()?.isNotEmpty() == true
    } catch (_: Exception) {
        false
    }

    /** The identity at [pid], or null when that PID is gone. Never invents a start time. */
    private fun liveIdentity(pid: Int): HostIdentity? {
        if (pid <= 0) return null
        val uid = try {
            Os.stat("/proc/$pid").st_uid
        } catch (error: ErrnoException) {
            if (error.errno == OsConstants.ENOENT || error.errno == OsConstants.ESRCH) return null
            return HostIdentity(pid, "", -1)
        } catch (_: Exception) {
            return HostIdentity(pid, "", -1)
        }
        val started = startTime(pid) ?: return HostIdentity(pid, "", uid)
        return HostIdentity(pid, started, uid)
    }

    private fun startTime(pid: Int): String? = try {
        File("/proc/$pid/stat").readText().substringAfterLast(") ").trim().split(Regex(" +")).getOrNull(19)
    } catch (_: Exception) {
        null
    }

    // ── steps ──────────────────────────────────────────────────────────────────────────

    private fun apply(app: Context, verdict: Verdict, record: HostRecord?, observed: HostIdentity?) {
        for (step in verdict.steps) {
            when (step.type) {
                Step.RECLAIM_IDENTITY -> {
                    val identity = record?.identity ?: continue
                    if (observed == null || !observed.sameAs(identity)) continue
                    if (identity.uid != AndroidProcess.myUid()) continue
                    reclaim(identity)
                }
                Step.CLEAR_RECORD -> runCatching { clearRecord(app) }
                else -> Unit
            }
        }
    }

    /**
     * Ends the recorded child, and only that one: SIGQUIT first (it is the signal that takes a
     * proot *and* its tracees with it), then SIGKILL, each time re-checked against the recorded
     * start time so a reused PID is never hit.
     */
    private fun reclaim(identity: HostIdentity) {
        if (startTime(identity.pid) != identity.startTime) return
        runCatching { Os.kill(identity.pid, OsConstants.SIGQUIT) }
        val deadline = System.nanoTime() + 2_000_000_000L
        while (startTime(identity.pid) == identity.startTime && System.nanoTime() < deadline) {
            runCatching { Thread.sleep(50) }
        }
        if (startTime(identity.pid) == identity.startTime) {
            runCatching { Os.kill(identity.pid, OsConstants.SIGKILL) }
        }
    }

    // ── record file ────────────────────────────────────────────────────────────────────

    fun readRecord(context: Context): HostRecord? = try {
        val file = recordFile(context)
        if (!file.isFile) null else HostRecordCodec.decode(file.readText())
    } catch (_: Exception) {
        null
    }

    private fun writeRecord(context: Context, record: HostRecord) = writeRecord(recordFile(context), record)

    private fun writeRecord(file: File, record: HostRecord) {
        file.parentFile?.mkdirs()
        val temp = File.createTempFile(".independent-", ".tmp", file.parentFile)
        try {
            temp.writeText(HostRecordCodec.encode(record))
            Files.move(temp.toPath(), file.toPath(), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
        } finally {
            temp.delete()
        }
    }

    private fun clearRecord(context: Context) {
        runCatching { Files.deleteIfExists(recordFile(context).toPath()) }
    }

    private fun recordFile(context: Context): File = File(File(context.filesDir, RECORD_DIR), RECORD_NAME)

    /** Reads only this app's uid; the same shape the engine and PiProcess use. */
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
}
