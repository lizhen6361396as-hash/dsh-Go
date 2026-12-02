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
 *  - **confirmed as this app's child.** Before the signal, the record file is re-read, and the live
 *    `/proc/<pid>/cmdline` must still carry this app's own `--rootfs=<rootfs>` argument — compared as
 *    an argv entry with both sides path-canonical, never as a substring and never a bind of the same
 *    directory. A process that merely inherited the pid is never touched.
 *  - **ended the way a PRoot child has to be.** `SIGQUIT`, then `SIGKILL`. Not `SIGTERM`: proot
 *    ignores `SIGTERM`/`SIGINT`/`SIGHUP`, and a `SIGKILL` on proot alone cannot run `--kill-on-exit`,
 *    which orphans the guest it was tracing (the same sequence `agy.AgyAcpRecord.reclaim` and
 *    `DshProcess` use for their own proot children).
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

    /** A budget that never expires: a rewrite must either stop a verified process or refuse. */
    private const val NO_BUDGET = Long.MAX_VALUE

    private const val POLL_MS = 50L

    /** Which signal a PRoot child is ended with. `SIGTERM` is not in the list: proot ignores it. */
    internal enum class StopSignal { QUIT, KILL }

    /**
     * The sequence, and the wait after each step, that ends a recorded PRoot child.
     *
     * `SIGQUIT` first: it is the signal that takes proot **and every tracee** with it (`DshProcess`
     * and `agy.AgyAcpRecord.reclaim` end their proot children the same way). `SIGKILL` only as a last
     * resort, because killing proot alone skips `--kill-on-exit` and orphans the guest it traced.
     */
    internal val stopSequence: List<Pair<StopSignal, Long>> = listOf(
        StopSignal.QUIT to 2_000L,
        StopSignal.KILL to 2_000L,
    )

    private fun signalNumber(step: StopSignal): Int = when (step) {
        StopSignal.QUIT -> OsConstants.SIGQUIT
        StopSignal.KILL -> OsConstants.SIGKILL
    }

    /** What one record's sweep decided. Pure, so the regression tests can pin it on a plain JVM. */
    internal enum class Decision {
        /** Nothing live is named: end the record, touch no process. */
        CLEAR,

        /** A live identity of this app, confirmed as its PRoot child: it may be ended. */
        STOP,

        /** A live identity that verifies but could not be confirmed: leave it **and its record** alone. */
        SKIP,
    }

    /**
     * The rule the sweep follows for one record, separated from `/proc` for testing.
     *
     * The two shapes the removal has to keep apart: a dead or reused pid is a stale record
     * ([Decision.CLEAR], never a refusal), while a live identity that matches the record but cannot be
     * confirmed as this app's own child is [Decision.SKIP] — no signal, and [Report.clean] must not
     * report it as "nothing left", or a rewrite deletes the tree it is still running on.
     */
    internal fun decide(
        verdict: LegacyIdentity.Verdict,
        gone: Boolean,
        confirmed: Boolean,
    ): Decision = when (verdict) {
        LegacyIdentity.Verdict.STOP -> when {
            // Already dead (a zombie still listed in /proc): the record is stale, not a refusal.
            gone -> Decision.CLEAR
            confirmed -> Decision.STOP
            else -> Decision.SKIP
        }
        else -> Decision.CLEAR
    }

    /** The wait a step may use, never more than what is left of a caller's budget. */
    internal fun waitMs(wanted: Long, remainingMs: Long): Long = wanted.coerceAtMost(remainingMs.coerceAtLeast(0L))

    /** What a sweep found and did. Diagnostics only: no paths, no cmdlines, no record contents. */
    data class Report(
        val considered: Int = 0,
        val stopped: List<Int> = emptyList(),
        val cleared: List<String> = emptyList(),
        val surviving: List<Int> = emptyList(),
        val skipped: List<String> = emptyList(),
    ) {
        /**
         * Nothing recorded is left running **and** nothing recorded was left unconfirmed.
         *
         * [skipped] counts: a record whose identity still matches the live process but which could not
         * be confirmed as this app's PRoot child is neither stopped nor stale, so the tree it may be
         * running on is not safe to retire either.
         */
        val clean: Boolean get() = surviving.isEmpty() && skipped.isEmpty()
        val touchedAnything: Boolean
            get() = stopped.isNotEmpty() || cleared.isNotEmpty() || surviving.isNotEmpty()
    }

    @Volatile private var sweptOnce = false

    /**
     * Once per app process: the launch path and a recreated activity must not repeat the work, and a
     * switch must not pay for it a third time. A record that survives is retried on the next launch
     * (or by [stopRecorded], which ignores this flag on purpose).
     *
     * Callers pass [budgetMs] when the work has to fit a platform deadline (a broadcast has ~10 s);
     * the launch path passes none, because it owns a background thread.
     */
    fun sweepOnce(context: Context, reason: String, budgetMs: Long = NO_BUDGET): Report {
        if (sweptOnce) return Report()
        sweptOnce = true
        return sweep(context, reason, budgetMs)
    }

    /**
     * Ends every recorded Pi-era process whose identity still verifies, and clears its record.
     *
     * Safe to call at any time and as often as needed: with no records it reads a handful of missing
     * files and returns. Blocking: at most [stopSequence]'s waits per recorded process, or less when
     * [budgetMs] runs out (`NO_BUDGET` = as long as the sequence needs). A process the budget cut short
     * is reported as [Report.surviving], never as stopped, and the next sweep tries again.
     */
    fun sweep(context: Context, reason: String, budgetMs: Long = NO_BUDGET): Report {
        val app = context.applicationContext
        val appUid = AndroidProcess.myUid()
        val appPid = AndroidProcess.myPid()
        val rootfs = File(app.filesDir, "runtime/rootfs")
        val deadlineNanos = if (budgetMs == NO_BUDGET) Long.MAX_VALUE else System.nanoTime() + budgetMs * 1_000_000L

        var considered = 0
        val stopped = mutableListOf<Int>()
        val cleared = mutableListOf<String>()
        val surviving = mutableListOf<Int>()
        val skipped = mutableListOf<String>()

        for (candidate in records(app.filesDir, app.cacheDir, appUid)) {
            considered++
            val identity = candidate.identity
            val live = readStat(identity.pid)
            val verdict = LegacyIdentity.judge(
                pid = identity.pid,
                recordedStart = identity.startTime,
                recordedUid = identity.uid,
                appUid = appUid,
                appPid = appPid,
                liveStart = live?.startTime,
                liveUid = live?.uid,
            )
            // Only a live identity needs the second look; anything else is a stale record.
            val stillLive = verdict != LegacyIdentity.Verdict.STOP || !isGone(identity.pid, identity.startTime)
            // The confirmation and the signal are adjacent on purpose: the record is re-read and the
            // live child re-identified, so nothing is signalled on a stale reading.
            val verified = verdict == LegacyIdentity.Verdict.STOP && stillLive && confirmed(candidate, rootfs)
            when (decide(verdict, gone = !stillLive, confirmed = verified)) {
                // Nothing to stop and nothing to keep: the record describes no process of ours.
                Decision.CLEAR -> if (clear(candidate.file)) cleared += candidate.name

                // A live identity that could not be confirmed: its record stays, and the sweep is not
                // clean — a rewrite must not retire the tree this process may be running on.
                Decision.SKIP -> skipped += candidate.name

                Decision.STOP -> if (stop(identity.pid, identity.startTime, deadlineNanos)) {
                    stopped += identity.pid
                    if (clear(candidate.file)) cleared += candidate.name
                } else {
                    surviving += identity.pid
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
     * Returns the refusal code when a verified process would not stop **or** could not be confirmed
     * (nothing recorded is left that the rewrite could safely ignore), `null` when there is nothing
     * left. Deliberately not gated by [sweepOnce], and deliberately unbudgeted: a rewrite either ends
     * what is recorded or refuses. A rewrite is exactly the moment to look again.
     */
    fun stopRecorded(context: Context): String? {
        val report = sweep(context, "runtime-rewrite")
        if (report.clean) return null
        Log.w(
            TAG,
            "legacy pi: $HOST_STILL_RUNNING, ${report.surviving.size} process(es) would not stop, " +
                "${report.skipped.size} could not be confirmed",
        )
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
     * The record still says the same thing, the live process is still the same one, and its own argv
     * still carries **this app's** `--rootfs=<rootfs>`. Anything unreadable counts as "not confirmed".
     */
    private fun confirmed(candidate: Record, rootfs: File): Boolean {
        val recorded = readHostRecord(candidate.file)
            ?: readPidRecord(candidate.file, AndroidProcess.myUid())
        if (recorded == null || !recorded.sameAs(candidate.identity)) return false
        val live = readStat(candidate.identity.pid) ?: return false
        if (live.startTime != candidate.identity.startTime) return false
        if (live.uid != AndroidProcess.myUid()) return false
        val args = readCmdlineArgs(candidate.identity.pid) ?: return false
        // The path the child was launched with, not a path that merely contains "rootfs": after a reset
        // the directory may be gone, but the child's own argv still names it.
        return LegacyProcArgs.hasExactRootfs(args, rootfs)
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

    /** The process's argv, NUL-separated in `/proc/<pid>/cmdline`. Null when it has none. */
    private fun readCmdlineArgs(pid: Int): List<String>? {
        val raw = runCatching { File("/proc/$pid/cmdline").readBytes().toString(Charsets.UTF_8) }.getOrNull()
            ?: return null
        val args = LegacyProcArgs.args(raw)
        return args.takeIf { it.isNotEmpty() }
    }

    /**
     * Ends one verified identity with [stopSequence]: `SIGQUIT` (proot and every tracee with it), then
     * `SIGKILL` as a last resort. True when the identity is gone afterwards; [deadlineNanos] caps the
     * total wait, and a step it cut short leaves the identity reported as surviving, never as stopped.
     */
    private fun stop(pid: Int, startTime: String, deadlineNanos: Long): Boolean {
        for ((step, allowedMs) in stopSequence) {
            signal(pid, signalNumber(step))
            if (awaitGone(pid, startTime, waitMs(allowedMs, remainingMs(deadlineNanos)))) return true
        }
        return false
    }

    /** What is left of a caller's budget, or an effectively unbounded wait when there is none. */
    private fun remainingMs(deadlineNanos: Long): Long =
        if (deadlineNanos == Long.MAX_VALUE) Long.MAX_VALUE
        else ((deadlineNanos - System.nanoTime()) / 1_000_000L).coerceAtLeast(0L)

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

/**
 * The argv half of the confirmation, separated from `/proc` so it can be tested on a plain JVM.
 *
 * The engine's cleanup treats *any* proot child carrying `--rootfs=<path>` — or anything whose cwd or
 * argv merely lies inside the rootfs — as its own, which is why a confirmation cannot be a substring
 * test: the old `cmdline.contains("/rootfs")` was satisfied by a bind of the same directory, by a
 * sibling rootfs, and by the flag of a completely different tree. Here the flag has to be an argv
 * entry of its own and the path it names has to be *the same directory*, with both sides canonical.
 */
object LegacyProcArgs {
    /** The `--rootfs=` argument proot is started with. */
    const val ROOTFS_FLAG = "--rootfs="

    /** `/proc/<pid>/cmdline`: NUL-separated argv, with the trailing terminator dropped. */
    fun args(cmdline: String): List<String> = cmdline.split('\u0000').filter { it.isNotEmpty() }

    /** A path with symlinks and `..` resolved, and no trailing separator (`/data/data/x` ≡ `/data/user/0/x`). */
    fun normalized(path: String): String {
        val resolved = runCatching { File(path).canonicalPath }.getOrDefault(path)
        return resolved.trimEnd('/').ifEmpty { "/" }
    }

    /** True only when one of [args] is `--rootfs=<rootfs>` itself, as the same directory. */
    fun hasExactRootfs(args: List<String>, rootfs: File): Boolean = hasExactRootfs(args, rootfs.path)

    /** True only when one of [args] is `--rootfs=<rootfs>` itself, as the same directory. */
    fun hasExactRootfs(args: List<String>, rootfs: String): Boolean {
        val wanted = normalized(rootfs)
        return args.any { arg ->
            arg.startsWith(ROOTFS_FLAG) && normalized(arg.removePrefix(ROOTFS_FLAG)) == wanted
        }
    }
}
