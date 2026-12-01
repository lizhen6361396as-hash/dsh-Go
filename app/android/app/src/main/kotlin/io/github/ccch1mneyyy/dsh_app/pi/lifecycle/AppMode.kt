package io.github.ccch1mneyyy.dsh_app.pi.lifecycle

/**
 * One of the two local engines. Since v30 this is a **direction** type, not a master/child choice:
 *
 *  - as a *direction* it names which side a delegation belongs to — [DSH] means "the DSH chat is
 *    the master and the child is Pi", [PI] means the mirror image ([other]);
 *  - as a *switch name* it is the engine whose on/off state [EngineSwitches] carries.
 *
 * There is no "the selected engine" any more: the two engines are independent switches and may run
 * at the same time. Nothing here decides that one of them must not exist.
 */
enum class EngineMode(val wire: String) {
    DSH("dsh"),
    PI("pi");

    /** The other engine: the one a delegation in this direction reaches. */
    val other: EngineMode get() = if (this == DSH) PI else DSH

    companion object {
        fun parse(value: String?): EngineMode? = entries.firstOrNull { it.wire == value }
    }
}

/**
 * The legacy delegation-policy vocabulary, **derived and never chosen** since v30.
 *
 * A person no longer picks "independent" or "cooperative": the delegate channel exists exactly while
 * both engine switches are on ([EngineSwitches.delegateAvailable]). The enum survives for two
 * honest reasons: it is the value the app still *projects* into the old preference key so an older
 * build (or a rollback) reads a coherent state, and the wire words are part of the v5 contract.
 */
enum class DelegationPolicy(val wire: String) {
    /** One engine only. The delegate channel is disabled and no child is ever spawned. */
    INDEPENDENT("independent"),

    /** Both engines run: each may hand one bounded task to the other, which runs as its child. */
    COOPERATIVE("cooperative");

    companion object {
        fun parse(value: String?): DelegationPolicy? = entries.firstOrNull { it.wire == value }
    }
}

/**
 * The two independent switches, and when the last one moved.
 *
 * They are *independent*: either may be on alone, both may be on together, both may be off. Turning
 * one off never touches the other (see `AppModeController.setEngine`). Delegation is **derived**, not
 * stored: it is available exactly while both are on, so there is no third preference to get out of
 * step with them.
 */
data class EngineSwitches(
    val dshOn: Boolean = true,
    val piOn: Boolean = false,
    val sinceMs: Long = 0L,
) {
    /** Delegation is derived: both engines must be running for either direction to exist. */
    val delegateAvailable: Boolean get() = dshOn && piOn

    fun isOn(engine: EngineMode): Boolean = if (engine == EngineMode.DSH) dshOn else piOn

    /** The same switches with one side moved; the other side is untouched by construction. */
    fun with(engine: EngineMode, on: Boolean, nowMs: Long): EngineSwitches = when (engine) {
        EngineMode.DSH -> copy(dshOn = on, sinceMs = nowMs)
        EngineMode.PI -> copy(piOn = on, sinceMs = nowMs)
    }

    /** Compatibility projection for the readers that still ask "which engine owns the chat". */
    val mode: EngineMode get() = if (piOn) EngineMode.PI else EngineMode.DSH

    /** Compatibility projection of [delegateAvailable] into the old policy vocabulary. */
    val policy: DelegationPolicy
        get() = if (delegateAvailable) DelegationPolicy.COOPERATIVE else DelegationPolicy.INDEPENDENT

    companion object {
        /**
         * Reads the stored state, including the one-way migration from the v29 exclusive mode.
         *
         * The new keys win whenever either is present. Otherwise the old `mode` key decides: an app
         * that had Pi selected comes back with **only** Pi on, anything else (DSH, a missing key, an
         * unreadable value) comes back with **only** DSH on — which is what every earlier build did
         * by default, so an upgrade never starts an engine the person did not ask for.
         *
         * Pure on purpose: `EngineSwitchesMigrationTest` runs this matrix on a plain JVM.
         */
        fun migrate(
            legacyMode: String?,
            dshOn: Boolean?,
            piOn: Boolean?,
            sinceMs: Long = 0L,
        ): EngineSwitches = when {
            dshOn != null || piOn != null -> EngineSwitches(dshOn ?: true, piOn ?: false, sinceMs)
            EngineMode.parse(legacyMode) == EngineMode.PI -> EngineSwitches(false, true, sinceMs)
            else -> EngineSwitches(true, false, sinceMs)
        }
    }
}

/**
 * What the app reads and writes: the switches, plus one legacy field kept **read-only**.
 *
 * [previous] is the old `previous` mode key: an older build wrote it during a switch and a rollback
 * to that build may still show it, so this app keeps *reading* it and never writes it again. It has
 * no effect on anything: there is no switch transaction left to roll back.
 */
data class ModeState(
    val switches: EngineSwitches = EngineSwitches(),
    val previous: EngineMode? = null,
) {
    val dshOn: Boolean get() = switches.dshOn
    val piOn: Boolean get() = switches.piOn
    val sinceMs: Long get() = switches.sinceMs

    /** Compatibility view only; nothing gates a start on it any more. */
    val mode: EngineMode get() = switches.mode
    val policy: DelegationPolicy get() = switches.policy

    /** True only while both switches are on. Derived, never persisted. */
    val delegationAllowed: Boolean get() = switches.delegateAvailable

    fun isOn(engine: EngineMode): Boolean = switches.isOn(engine)
}

/** Codes the channel and the UI see. A refusal is a code, never a silent no-op. */
object ModeCode {
    /** The request is allowed / the delegation capability exists. */
    const val ALLOWED = "mode_allowed"

    /** The switch was turned on (and, for DSH, the engine is up). */
    const val ENGINE_STARTED = "engine_started"

    /** The switch was turned off (and, for Pi, the host is gone). */
    const val ENGINE_STOPPED = "engine_stopped"

    /** That side was already in the requested state: nothing was done. */
    const val ENGINE_ALREADY = "engine_already"

    /** The switch was turned on but that side would not come up; the switch is back off. */
    const val ENGINE_START_FAILED = "engine_start_failed"

    /** The switch was turned off but that side would not stop; the switch is back on. */
    const val ENGINE_STOP_FAILED = "engine_stop_failed"

    /** A turn or a delegation is in flight; the person has to confirm the change. */
    const val ENGINE_BUSY = "engine_busy"

    /** That side cannot be started or stopped right now (not installed, installing, unsaveable). */
    const val ENGINE_UNAVAILABLE = "engine_unavailable"

    /**
     * The other switch is off, so there is no delegate channel and no child.
     *
     * The wire value keeps its v5 spelling (`…_independent`) because it is part of the published
     * contract the Flutter side matches on; only its meaning moved from "policy is Independent" to
     * "not both engines are on".
     */
    const val DELEGATE_DISABLED = "delegate_disabled_independent"

    /** Both switches are on but the tool is not really mounted/ready. */
    const val DELEGATE_UNAVAILABLE = "delegate_unavailable"
}

/** One ordered step of a switch, for the channel's `result.steps`. */
object EngineStep {
    const val PERSIST = "persist"
    const val CANCEL_DELEGATIONS = "cancel-delegations"
    const val START_ENGINE = "start-engine"
    const val VERIFY_ENGINE = "verify-engine"
    const val STOP_ENGINE = "stop-engine"
    const val VERIFY_ENGINE_STOPPED = "verify-engine-stopped"
    const val STOP_HOST = "stop-host"
    const val VERIFY_HOST_GONE = "verify-host-gone"
    const val RECONCILE_MOUNT = "reconcile-mount"
}
