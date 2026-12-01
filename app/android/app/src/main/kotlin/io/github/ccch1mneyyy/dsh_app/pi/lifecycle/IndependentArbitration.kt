package io.github.ccch1mneyyy.dsh_app.pi.lifecycle

/**
 * Why the app is asking about the independent Pi host.
 *
 * All three start paths end in the same [IndependentArbitration.decide], because they differ in
 * *who* asked, not in what is allowed to run:
 *
 *  - [MANUAL] — the person pressed 启动 in the Pi engine section;
 *  - [AUTOMATIC] — the app came up on its own (activity create, service recreation) and the saved
 *    preference says Pi may start without being asked;
 *  - [RECOVERY] — the previous attempt or the previous process ended without a clean stop;
 *  - [PROCESS_REPLACED] — a boot or an APK upgrade: never a start, only "what happened to the old
 *    child".
 *
 * Since v30 the two engines are independent switches, so **no path refuses Pi because DSH is on**:
 * the only engine-side condition left is a rootfs that is being rewritten underneath both of them.
 */
enum class Trigger(val wire: String) {
    MANUAL("manual"),
    AUTOMATIC("automatic"),
    RECOVERY("recovery"),
    PROCESS_REPLACED("process_replaced");

    companion object {
        fun parse(value: String?): Trigger? = entries.firstOrNull { it.wire == value }
    }
}

/**
 * The verdict vocabulary. Every code is part of the app-visible contract: it is either a
 * MethodChannel error code (refusals) or a `status.independent.verdict` value (the rest).
 */
object IndependentCode {
    /** A fresh child may be started; [IndependentArbitration] also emits `start` + `confirm-start`. */
    const val START = "independent_start"

    /** A child this app started is alive and unchanged: reuse it, never start a second one. */
    const val REUSE = "independent_reuse"

    /** The recorded child is gone (or belongs to an older build/runtime) and was reclaimed. */
    const val RECLAIM = "independent_reclaim"

    /** A boot / APK upgrade: the old child was reclaimed and nothing is started. */
    const val PROCESS_REPLACED = "independent_process_replaced"

    const val RUNTIME_INSTALLING = "independent_runtime_installing"
    const val RUNTIME_RESETTING = "independent_runtime_resetting"

    /**
     * No longer emitted: the two engines are independent, so "the engine is starting/stopping" is not
     * a reason to refuse Pi. Only a rootfs rewrite refuses ([RUNTIME_RESETTING] / [RUNTIME_INSTALLING]).
     * Kept in the vocabulary because it is a published code the Flutter side may still map.
     */
    const val RUNTIME_BUSY = "independent_runtime_busy"
    const val ALREADY_RUNNING = "independent_already_running"
    const val UNOWNED_CHILD = "independent_unowned_child"
    const val SHARED_HOME = "independent_shared_home"
    const val AUTOSTART_OFF = "independent_autostart_off"
    const val CRASH_LOOP = "independent_crash_loop"
    const val RECOVERY_REFUSED = "independent_recovery_refused"
    const val OBSERVATION_UNAVAILABLE = "independent_observation_unavailable"

    /** The Pi switch is off, so no Pi host may exist (see [EngineSwitches]). */
    const val PI_OFF = "independent_pi_off"

    val REFUSALS = setOf(
        RUNTIME_INSTALLING, RUNTIME_RESETTING, RUNTIME_BUSY, ALREADY_RUNNING, UNOWNED_CHILD,
        SHARED_HOME, AUTOSTART_OFF, CRASH_LOOP, RECOVERY_REFUSED, OBSERVATION_UNAVAILABLE,
        PI_OFF,
    )
}

/** One ordered action. [IndependentArbitration] never emits an action it cannot justify. */
data class Step(val type: String, val detail: String? = null) {
    companion object {
        const val CLEAR_RECORD = "clear-record"
        const val RECLAIM_IDENTITY = "reclaim-identity"
        const val START = "start"
        const val CONFIRM_START = "confirm-start"
        const val REUSE = "reuse"
    }
}

/** Everything the decision is allowed to look at. No clock, no filesystem, no process. */
data class Observation(
    /** The Pi switch: only an app with Pi on lets this host exist. */
    val piOn: Boolean,
    /** `RuntimeController.Phase.wire`. */
    val phase: String,
    /** The engine is deleting or rewriting the rootfs. */
    val resetting: Boolean,
    /** The persisted record, if this app ever started a host. */
    val record: HostRecord?,
    /** Live identity at `record.identity.pid`, or null when that PID is gone. */
    val observed: HostIdentity?,
    /** False when /proc could not be read at all: "gone" and "unreadable" are not the same. */
    val observationComplete: Boolean,
    /** [RuntimeFingerprint] of the build and runtime that are installed now. */
    val fingerprint: String,
    /** The agent dir the new host would use (guest-absolute). */
    val agentDir: String,
    /** The engine's state home (guest-absolute): the host must not live inside it. */
    val engineHome: String,
    /** Live Pi rpc hosts owned by this uid that this app did not start. */
    val liveForeignHosts: Int,
    /** The saved preference for starting Pi without being asked. */
    val autoStart: Boolean,
    /** Consecutive early exits of the independent host; two is the app's existing auto-start bar. */
    val strikes: Int,
    /** Recovery admission: the engine is not rewriting the rootfs right now. */
    val recoveryAllowed: Boolean,
)

data class Verdict(
    val code: String,
    val steps: List<Step>,
    val notes: List<String>,
    /** The child's identity may be signalled (only ever the recorded, matching one). */
    val maySignalRecorded: Boolean = false,
) {
    val allowed: Boolean get() = code == IndependentCode.START || code == IndependentCode.REUSE
    val refusal: String? get() = if (code in IndependentCode.REFUSALS) code else null
    val startsChild: Boolean get() = steps.any { it.type == Step.START }
    val reclaimed: Boolean get() = steps.any { it.type == Step.RECLAIM_IDENTITY || it.type == Step.CLEAR_RECORD }
}

/**
 * The one decision function for the independent host's lifecycle.
 *
 * It is a pure function of [Observation], so the whole matrix — manual, automatic, recovery, APK
 * upgrade, dead record, reused PID, shared home, crash loop, both engines on — is testable without
 * Android, and the same function is what the phone runs. Rules, in order:
 *
 * | # | condition | verdict |
 * |---|---|---|
 * | 1 | record present, identity malformed | `clear-record`, continue as "no record" |
 * | 2 | record's PID is alive with a different start time/uid | `clear-record`, refuse [IndependentCode.UNOWNED_CHILD] — never signal a reused PID |
 * | 3 | /proc unreadable and the record's PID not observed | refuse [IndependentCode.OBSERVATION_UNAVAILABLE], **keep** the record |
 * | 4 | record's PID gone (observation complete) | `clear-record` (stale), continue |
 * | 5 | record alive and ours, fingerprint differs (APK/runtime upgrade) | `reclaim-identity`, `clear-record`, continue |
 * | 6 | the Pi switch is off | refuse [IndependentCode.PI_OFF]; a live host of ours is reclaimed first |
 * | 7 | resetting | refuse [IndependentCode.RUNTIME_RESETTING]; our live child is reclaimed first |
 * | 7 | installing | refuse [IndependentCode.RUNTIME_INSTALLING]; our live child is reclaimed first |
 * | 8a | [Trigger.PROCESS_REPLACED] and the record is alive | reclaim it, then [IndependentCode.PROCESS_REPLACED]: a boot owns no session to adopt |
 * | 8 | record alive, ours, same fingerprint | [IndependentCode.REUSE] — never a second child |
 * | 9 | another live host this app did not start | refuse [IndependentCode.UNOWNED_CHILD] |
 * | 10 | planned agent dir overlaps the engine home | refuse [IndependentCode.SHARED_HOME] |
 * | 11 | [Trigger.PROCESS_REPLACED] | [IndependentCode.PROCESS_REPLACED]: reclaim only, never start |
 * | 12 | [Trigger.AUTOMATIC] and the preference is off | refuse [IndependentCode.AUTOSTART_OFF] |
 * | 13 | [Trigger.AUTOMATIC] and strikes ≥ 2 | refuse [IndependentCode.CRASH_LOOP] |
 * | 14 | [Trigger.RECOVERY] and recovery is not admitted | refuse [IndependentCode.RECOVERY_REFUSED] |
 * | 15 | otherwise | [IndependentCode.START] with `start` + `confirm-start` |
 *
 * Two rules that v29 had are **gone on purpose**, and the fail-closed guarantees they shared are not:
 *
 *  - rule 6 used to refuse Pi whenever DSH was *selected*. Both switches may now be on, so the only
 *    question left is whether **Pi** is on — that is what the new rule 6 asks, and a Pi host that
 *    exists while the Pi switch is off is still reclaimed by identity.
 *  - rule 15 used to refuse a non-manual start while the engine was `starting`/`stopping`, because the
 *    two engines were thought to share the rootfs. They do run side by side now, and a phase
 *    transition does not rewrite the rootfs, so only `resetting` / `installing` refuse (rule 7).
 *
 * A refused verdict never contains a `start` step, and a stop step is only ever emitted for the
 * recorded identity that matched at step 1-5.
 */
object IndependentArbitration {
    /** The app's existing auto-start bar (LaunchStart: two failures in a row). */
    const val MAX_STRIKES = 2

    private const val STARTING = "starting"
    private const val STOPPING = "stopping"
    private const val INSTALLING = "installing"

    fun decide(trigger: Trigger, observation: Observation): Verdict {
        val steps = mutableListOf<Step>()
        val notes = mutableListOf<String>()
        var signal = false

        // 1-5: what does the record actually describe?
        var record = observation.record
        if (record != null && !record.identity.valid) {
            steps += Step(Step.CLEAR_RECORD, "invalid-identity")
            notes += "RECORD-INVALID"
            record = null
        }
        if (record != null) {
            val live = observation.observed
            when {
                live != null && !live.sameAs(record.identity) -> {
                    // The PID now belongs to somebody else. Drop our record, signal nothing.
                    steps += Step(Step.CLEAR_RECORD, "pid-reused")
                    notes += "PID-REUSED"
                    return refuse(IndependentCode.UNOWNED_CHILD, steps, notes,
                        "pid ${record.identity.pid} now belongs to ${live.startTime}/${live.uid}")
                }
                live == null && !observation.observationComplete -> {
                    return refuse(IndependentCode.OBSERVATION_UNAVAILABLE, steps, notes,
                        "cannot tell whether the recorded host is still alive")
                }
                live == null -> {
                    steps += Step(Step.CLEAR_RECORD, "gone")
                    notes += "RECLAIM-STALE"
                    record = null
                }
                !RuntimeFingerprint.matches(record.fingerprint, observation.fingerprint) -> {
                    steps += Step(Step.RECLAIM_IDENTITY, "runtime-changed")
                    steps += Step(Step.CLEAR_RECORD, "runtime-changed")
                    notes += "RUNTIME-CHANGED"
                    signal = true
                    record = null
                }
            }
        }

        val oursAlive = record != null && observation.observed != null &&
            observation.observed.sameAs(record.identity)

        // 6: the Pi switch decides whether this host may exist at all. Pi off means no Pi host: a
        // live one is reclaimed, and nothing starts. (DSH being on is *not* a reason to refuse any
        // more — both engines run side by side.)
        if (!observation.piOn) {
            if (oursAlive) {
                steps += Step(Step.RECLAIM_IDENTITY, "pi-off")
                steps += Step(Step.CLEAR_RECORD, "pi-off")
                signal = true
            }
            notes += "PI-OFF"
            return refuse(IndependentCode.PI_OFF, steps, notes, "the Pi switch is off")
        }

        // 7-8: the rootfs is being rewritten; our child goes first and nothing starts. This is the
        // only engine-side condition left: a phase transition (starting/stopping) does not rewrite
        // the rootfs, so it never refuses a Pi start.
        if (observation.resetting) {
            if (oursAlive) {
                steps += Step(Step.RECLAIM_IDENTITY, "runtime-resetting")
                steps += Step(Step.CLEAR_RECORD, "runtime-resetting")
                signal = true
            }
            notes += "RUNTIME-RESETTING"
            return refuse(IndependentCode.RUNTIME_RESETTING, steps, notes, "the runtime is being reset")
        }
        if (observation.phase == INSTALLING) {
            if (oursAlive) {
                steps += Step(Step.RECLAIM_IDENTITY, "runtime-installing")
                steps += Step(Step.CLEAR_RECORD, "runtime-installing")
                signal = true
            }
            notes += "RUNTIME-INSTALLING"
            return refuse(IndependentCode.RUNTIME_INSTALLING, steps, notes, "the runtime is being installed")
        }

        // 8a: a boot or an APK upgrade owns no Flutter session, so a live host of the old build
        // is reclaimed rather than adopted; nothing is started.
        if (oursAlive && trigger == Trigger.PROCESS_REPLACED) {
            steps += Step(Step.RECLAIM_IDENTITY, "process-replaced")
            steps += Step(Step.CLEAR_RECORD, "process-replaced")
            notes += "PROCESS-REPLACED-RECLAIM"
            return Verdict(IndependentCode.PROCESS_REPLACED, steps, notes, maySignalRecorded = true)
        }

        // 8: our own child, same build and runtime: reuse, never a second one.
        if (oursAlive) {
            steps += Step(Step.REUSE, "live")
            notes += "REUSE"
            if (trigger == Trigger.AUTOMATIC) notes += "AUTOMATIC-ADOPTS-RUNNING"
            return Verdict(IndependentCode.REUSE, steps, notes)
        }

        // 9: somebody else's Pi rpc child. Never a second child, never a signal.
        if (observation.liveForeignHosts > 0) {
            notes += "FOREIGN-HOST"
            return refuse(IndependentCode.UNOWNED_CHILD, steps, notes,
                "${observation.liveForeignHosts} live Pi host(s) this app did not start")
        }

        // 10: the host must not live inside the engine's state home.
        if (GuestPaths.overlaps(observation.agentDir, observation.engineHome)) {
            notes += "SHARED-HOME"
            return refuse(IndependentCode.SHARED_HOME, steps, notes,
                "agent dir ${observation.agentDir} overlaps the engine home ${observation.engineHome}")
        }

        // 11: a boot or an APK upgrade never starts a child.
        if (trigger == Trigger.PROCESS_REPLACED) {
            notes += "PROCESS-REPLACED"
            return Verdict(IndependentCode.PROCESS_REPLACED, steps, notes, signal)
        }

        // 12-13: the automatic path has the preference and the failure bar in front of it.
        if (trigger == Trigger.AUTOMATIC) {
            if (!observation.autoStart) {
                notes += "AUTOSTART-OFF"
                return refuse(IndependentCode.AUTOSTART_OFF, steps, notes, "automatic start is off")
            }
            if (observation.strikes >= MAX_STRIKES) {
                notes += "CRASH-LOOP"
                return refuse(IndependentCode.CRASH_LOOP, steps, notes,
                    "${observation.strikes} consecutive early exits")
            }
        }

        // 14: recovery only where the engine is not rewriting anything.
        if (trigger == Trigger.RECOVERY && !observation.recoveryAllowed) {
            notes += "RECOVERY-REFUSED"
            return refuse(IndependentCode.RECOVERY_REFUSED, steps, notes, "recovery is not admitted right now")
        }

        // 15: allowed. A manual start while the engine is mid-transition is allowed (the engines are
        // independent) but noted, so diagnostics can tell it apart from a quiet start.
        if (trigger == Trigger.MANUAL && observation.phase in setOf(STARTING, STOPPING)) {
            notes += "MANUAL-WHILE-ENGINE-${observation.phase.uppercase()}"
        }
        steps += Step(Step.START, trigger.wire)
        steps += Step(Step.CONFIRM_START, "identity+readiness")
        notes += "START-${trigger.wire.uppercase()}"
        val code = if (steps.any { it.type == Step.CLEAR_RECORD || it.type == Step.RECLAIM_IDENTITY }) {
            IndependentCode.RECLAIM
        } else {
            IndependentCode.START
        }
        return Verdict(code, steps, notes, signal)
    }

    private fun refuse(code: String, steps: List<Step>, notes: List<String>, detail: String): Verdict =
        Verdict(code, steps.toList(), notes.toList() + "REFUSED:$detail",
            steps.any { it.type == Step.RECLAIM_IDENTITY })
}
