package io.github.ccch1mneyyy.dsh_app.pi

import android.content.Context
import android.os.Process as AndroidProcess
import android.system.Os
import android.system.OsConstants
import android.util.Log
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostIdentity
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostRecordCodec
import java.io.File
import java.nio.file.Files

/**
 * The last thing this build owes the Pi feature: the processes older builds **started and recorded**.
 *
 * Pi is gone from this build — no start path, no rpc, no delegation — but a phone that ran a Pi-on
 * build can still be holding a Pi host (or a delegated child of one) that outlives the upgrade. The
 * app recorded exactly what it started, so this object can end exactly that, and nothing else:
 *
 *  - **identity, not a guess.** A record carries the pid, the kernel's start time for that pid and
 *    the uid that owned it ([HostIdentity]). A signal is sent only when all three still describe the
 *    same live process, which a reused pid never does. There is no `/proc` scan, no argv matching and
 *    no "kill everything under the rootfs" cleanup here: the engine's own ownership rules stay the
 *    only thing that ever reaps broadly.
 *  - **confirmed as this app's child.** Before the signal, the record file is re-read and the live
 *    `/proc/<pid>/cmdline` must still be one of this app's PRoot children (`--rootfs=`). A process
 *    that merely inherited the pid is never touched.
 *  - **only Pi-era records.** `pi/independent.host` and the Pi/DSH delegation records are read. The
 *    live agy ACP session's record (`pi/delegated.child.agy`) is **not** in that list: it belongs to
 *    the current feature and this object must not be able to end it.
 *  - **data is never touched.** Only a record file whose process is verifiably gone is deleted. Pi's
 *    config/history/install directories, the preferences and the packaged assets are left exactly as
 *    they are, so a future Pi build finds its state instead of an empty phone.
 *
 * "One-time or ongoing as needed": [sweepOnce] runs from the launch path (once per process), the boot
 * and APK-upgrade receiver, and [stopRecorded] runs before a rootfs rewrite — the three moments a
 * leftover would otherwise keep running on tree this app is about to change.
 */
object LegacyPi {
    private const val TAG = "dsh-app"

    /** Where the app-private records live; same paths the removed Pi code wrote. */
    private const val DIR = "pi"
    private const val HOST_RECORD = "independent.host"

    /**
     * The delegation records of the Pi era, both directions plus v29's single file.
     *
     * `delegated.child.agy` is deliberately absent: it is the **current** agy ACP session's exemption
     * record (`agy.AgyAcpRecord`), written by the feature that still exists.
     */
    private val LEGACY_RECORDS = listOf("delegated.child.dsh", "delegated.child.pi", "delegated.child")

    /** The per-child pid record `PiProcess` kept in the cache dir (`v1 <pid> <start>`). */
    private const val PID_RECORD = "pi/pi.pid"

    /** What the runtime rewrite reports when a recorded Pi process would not stop. */
    const val HOST_STILL_RUNNING = "runtime_reset_pi_host_running"

    private const val TERM_WAIT_MS = 2_000L
    private const val KILL_WAIT_MS = 2_000L
    private const val POLL_MS = 50L

    /** What a sweep found and did. Diagnostics only: no paths, no cmdlines, no record contents. */
    data class Report(
        val considered: Int = 0,
        val stopped: List<Int> = emptyList(),
        val cleared: List<String> = emptyList(),
        val surviving: List<Int> = emptyList(),
        val skipped: List<String> = emptyList(),
    ) {
        val clean: Boolean get() = surviving.isEmpty()
        val touchedAnything: Boolean
            get() = stopped.isNotEmpty() || cleared.isNotEmpty() || surviving.isNotEmpty()
    }

    @Volatile private var sweptOnce = false

    /**
     * Once per app process: the launch path and a recreated activity must not repeat the work, and a
     * switch must not pay for it a third time. A record that survives is retried on the next launch
     * (or by [stopRecorded], which ignores this flag on purpose).
     */
    fun sweepOnce(context: Context, reason: String): Report {
        if (sweptOnce) return Report()
        sweptOnce = true
        return sweep(context, reason)
    }

    /**
     * Ends every recorded Pi-era process whose identity still verifies, and clears its record.
     *
     * Safe to call at any time and as often as needed: with no records it reads a handful of missing
     * files and returns. Never blocks longer than the two waits below per recorded process.
     */
    fun sweep(context: Context, reason: String): Report {
        val app = context.applicationContext
        val appUid = AndroidProcess.myUid()
        val appPid = AndroidProcess.myPid()
        val rootfs = File(app.filesDir, "runtime/rootfs").path

        var considered = 0
        val stopped = mutableListOf<Int>()
        val cleared = mutableListOf<String>()
        val surviving = mutableListOf<Int>()
        val skipped = mutableListOf<String>()

        for (candidate in records(app.filesDir, app.cacheDir, appUid)) {
            considered++
            val identity = candidate.identity
            val live = readStat(identity.pid)
            when (LegacyIdentity.judge(
                pid = identity.pid,
                recordedStart = identity.startTime,
                recordedUid = identity.uid,
                appUid = appUid,
                appPid = appPid,
                liveStart = live?.startTime,
                liveUid = live?.uid,
            )) {
                // Nothing to stop and nothing to keep: the record describes no process of ours.
                LegacyIdentity.Verdict.GONE,
                LegacyIdentity.Verdict.RECYCLED,
                LegacyIdentity.Verdict.NOT_OURS,
                -> if (clear(candidate.file)) cleared += candidate.name

                LegacyIdentity.Verdict.STOP -> {
                    // The confirmation and the signal are adjacent on purpose: the record is re-read
                    // and the live child re-identified, so nothing is signalled on a stale reading.
                    if (!confirmed(candidate, rootfs)) {
                        skipped += candidate.name
                        continue
                    }
                    if (stop(identity.pid, identity.startTime)) {
                        stopped += identity.pid
                        if (clear(candidate.file)) cleared += candidate.name
                    } else {
                        surviving += identity.pid
                    }
                }
            }
        }

        val report = Report(considered, stopped, cleared, surviving, skipped)
        if (report.touchedAnything || report.skipped.isNotEmpty()) {
            Log.i(TAG, "legacy pi sweep ($reason): $report")
        }
        return report
    }

    /**
     * The runtime-rewrite half: a rootfs is about to be deleted, and a recorded Pi process still
     * running on it must not survive the tree it lives in.
     *
     * Returns the refusal code when a verified process would not stop, `null` when there is nothing
     * left. Deliberately not gated by [sweepOnce]: a rewrite is exactly the moment to look again.
     */
    fun stopRecorded(context: Context): String? {
        val report = sweep(context, "runtime-rewrite")
        if (report.clean) return null
        Log.w(TAG, "legacy pi: $HOST_STILL_RUNNING, ${report.surviving.size} process(es) would not stop")
        return HOST_STILL_RUNNING
    }

    // ── records ────────────────────────────────────────────────────────────────────────

    /** One record on disk and the identity it names. [file] is the only thing a sweep may delete. */
    internal data class Record(val name: String, val file: File, val identity: HostIdentity)

    /**
     * The records this build is willing to act on — read from the two directories the removed Pi
     * code wrote, and **only** the names in [LEGACY_RECORDS] plus the host record and the pid record.
     *
     * Pure file work, no `Context` and no `/proc`: the regression tests drive it on a plain JVM to pin
     * the two rules that must not drift — the current agy session's record is never in the list, and no
     * path outside `pi/` is ever a cleanup target (so preferences, Pi's own config/history and the
     * packaged assets cannot be reached).
     */
    internal fun records(filesDir: File, cacheDir: File, appUid: Int): List<Record> {
        val dir = File(filesDir, DIR)
        val out = mutableListOf<Record>()
        for (name in listOf(HOST_RECORD) + LEGACY_RECORDS) {
            val file = File(dir, name)
            val identity = readHostRecord(file) ?: continue
            out += Record(name, file, identity)
        }
        val pidFile = File(cacheDir, PID_RECORD)
        readPidRecord(pidFile, appUid)?.let { out += Record(PID_RECORD, pidFile, it) }
        return out
    }

    /** A host record: the strict codec first, then the identity fields of a record it cannot finish. */
    private fun readHostRecord(file: File): HostIdentity? {
        val text = runCatching { if (file.isFile) file.readText() else null }.getOrNull() ?: return null
        HostRecordCodec.decode(text)?.let { return it.identity }
        return identityFields(text)
    }

    /**
     * A record this build's codec refuses to decode in full — an older trigger word, a truncated
     * trailing line — still names a process, and the identity is the only part a signal needs.
     */
    private fun identityFields(text: String): HostIdentity? {
        val values = LinkedHashMap<String, String>()
        for (line in text.trim().split('\n')) {
            val at = line.indexOf('=')
            if (at <= 0) continue
            values[line.substring(0, at).trim()] = line.substring(at + 1).trim()
        }
        val identity = HostIdentity(
            pid = values["pid"]?.toIntOrNull() ?: return null,
            startTime = values["start"] ?: return null,
            uid = values["uid"]?.toIntOrNull() ?: return null,
        )
        return identity.takeIf { it.valid }
    }

    /** `v1 <pid> <start>`: written by `PiProcess` before anything could reap the child. */
    private fun readPidRecord(file: File, appUid: Int): HostIdentity? {
        val parts = runCatching {
            if (file.isFile) file.readText().trim().split(' ') else return null
        }.getOrNull() ?: return null
        if (parts.firstOrNull() != "v1") return null
        val pid = parts.getOrNull(1)?.toIntOrNull() ?: return null
        val startTime = parts.getOrNull(2) ?: return null
        // The writer never recorded the uid, because the child was this app's own: the app's uid is
        // what has to be on the live process, and [confirmed] checks it again.
        val identity = HostIdentity(pid, startTime, appUid)
        return identity.takeIf { it.valid }
    }

    // ── identity, confirmation, signals ────────────────────────────────────────────────

    /**
     * The record still says the same thing, the live process is still the same one, and it is still
     * one of this app's PRoot children. Anything unreadable counts as "not confirmed".
     */
    private fun confirmed(candidate: Record, rootfs: String): Boolean {
        val recorded = readHostRecord(candidate.file)
            ?: readPidRecord(candidate.file, AndroidProcess.myUid())
        if (recorded == null || !recorded.sameAs(candidate.identity)) return false
        val live = readStat(candidate.identity.pid) ?: return false
        if (live.startTime != candidate.identity.startTime) return false
        if (live.uid != AndroidProcess.myUid()) return false
        val cmdline = readCmdline(candidate.identity.pid) ?: return false
        if (!cmdline.contains("--rootfs=")) return false
        // The recorded rootfs path is the string the child was launched with; after a reset the path
        // may not exist any more, but the child's own cmdline still carries it.
        return cmdline.contains(rootfs) || cmdline.contains("/rootfs")
    }

    private data class Stat(val state: Char, val startTime: String, val uid: Int)

    /** `/proc/<pid>/stat`: the state character and field 22, plus the owner of `/proc/<pid>`. */
    private fun readStat(pid: Int): Stat? {
        if (pid <= 0) return null
        val text = runCatching { File("/proc/$pid/stat").readText() }.getOrNull() ?: return null
        val rest = text.substringAfterLast(") ", "").ifEmpty { return null }
        val fields = rest.trim().split(Regex(" +"))
        val state = fields.firstOrNull()?.firstOrNull() ?: return null
        val startTime = fields.getOrNull(19) ?: return null
        val uid = runCatching { Os.stat("/proc/$pid").st_uid }.getOrNull() ?: return null
        return Stat(state, startTime, uid)
    }

    private fun readCmdline(pid: Int): String? =
        runCatching { File("/proc/$pid/cmdline").readBytes().toString(Charsets.UTF_8) }.getOrNull()

    /**
     * Ends one verified identity: `SIGTERM` first so PRoot's own `--kill-on-exit` can take the tracees
     * with it, then `SIGKILL` for a child that ignores it. True when the identity is gone afterwards.
     */
    private fun stop(pid: Int, startTime: String): Boolean {
        signal(pid, OsConstants.SIGTERM)
        if (awaitGone(pid, startTime, TERM_WAIT_MS)) return true
        signal(pid, OsConstants.SIGKILL)
        return awaitGone(pid, startTime, KILL_WAIT_MS)
    }

    private fun signal(pid: Int, signal: Int) {
        runCatching { Os.kill(pid, signal) }
    }

    /**
     * "Gone" means the recorded identity no longer exists: a reused pid has a different start time,
     * and a zombie is already dead even while `/proc` still lists it.
     */
    private fun awaitGone(pid: Int, startTime: String, timeoutMs: Long): Boolean {
        val deadline = System.nanoTime() + timeoutMs * 1_000_000L
        while (System.nanoTime() < deadline) {
            if (isGone(pid, startTime)) return true
            try {
                Thread.sleep(POLL_MS)
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
                break
            }
        }
        return isGone(pid, startTime)
    }

    private fun isGone(pid: Int, startTime: String): Boolean {
        val live = readStat(pid) ?: return true
        if (live.startTime != startTime) return true
        return live.state == 'Z' || live.state == 'X'
    }

    private fun clear(file: File): Boolean =
        runCatching { Files.deleteIfExists(file.toPath()) }.getOrDefault(false)
}

/**
 * The decision, separated from `/proc` so it can be tested on a plain JVM.
 *
 * Every verdict but [Verdict.STOP] ends the *record* and touches no process: the record is either
 * stale (the process is gone), about a reused pid, or about a process that is not this app's.
 */
object LegacyIdentity {
    enum class Verdict {
        /** The recorded identity is live and this app's: it may be ended. */
        STOP,

        /** No such process (or `/proc` cannot describe it): the record is stale. */
        GONE,

        /** The pid now belongs to a *different* process: a reused pid is never signalled. */
        RECYCLED,

        /** Not this app's process: another uid, or the app's own main process. */
        NOT_OURS,
    }

    fun judge(
        pid: Int,
        recordedStart: String,
        recordedUid: Int,
        appUid: Int,
        appPid: Int,
        liveStart: String?,
        liveUid: Int?,
    ): Verdict {
        if (pid <= 1) return Verdict.NOT_OURS
        if (pid == appPid) return Verdict.NOT_OURS
        if (liveStart.isNullOrEmpty() || liveUid == null) return Verdict.GONE
        if (recordedUid != appUid || liveUid != appUid) return Verdict.NOT_OURS
        if (liveStart != recordedStart) return Verdict.RECYCLED
        return Verdict.STOP
    }
}
