package io.github.ccch1mneyyy.dsh_app.pi.lifecycle

/**
 * A local engine name, kept because it is **stored vocabulary**.
 *
 * [DSH] is the engine this build runs. [PI] is the engine this build no longer has: the word survives
 * because the switches, the v29 `mode` key and the channel's argument all still spell it, and a build
 * that dropped the spelling would have to guess what an old preference meant.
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
 * The legacy delegation-policy vocabulary, **derived and never chosen**.
 *
 * Delegation itself is removed with Pi, so nothing here describes a capability. The enum survives for
 * one reason: [ModeStore] still *projects* it into the old `policy` preference key, so an older build
 * (or a rollback) reads a coherent state instead of a stale one, and a person's file keeps its shape.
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
 * The stored switches, and when the last one moved.
 *
 * The only switch this build can move is [dshOn]. [piOn] is read back and written through so an
 * upgraded installation's preference keeps its meaning, and [ModeStore] reports it as `false`
 * everywhere because no Pi process can exist any more (see `PiModeAvailability`).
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

    /** Legacy view of a capability this build no longer has; kept because the switch map still reports
     *  the field, and it is `false` by construction (Pi is never on). */
    val delegationAllowed: Boolean get() = switches.delegateAvailable

    fun isOn(engine: EngineMode): Boolean = switches.isOn(engine)
}

/** Codes the channel and the UI see. A refusal is a code, never a silent no-op. */
object ModeCode {
    /** The request was allowed: the single switch that can move is DSH, and the engine is up. */
    const val ALLOWED = "mode_allowed"

    /** The switch was turned on and the engine is up. */
    const val ENGINE_STARTED = "engine_started"

    /** The switch was turned off and the engine is gone. */
    const val ENGINE_STOPPED = "engine_stopped"

    /** That side was already in the requested state: nothing was done. */
    const val ENGINE_ALREADY = "engine_already"

    /** The switch was turned on but that side would not come up; the switch is back off. */
    const val ENGINE_START_FAILED = "engine_start_failed"

    /** The switch was turned off but that side would not stop; the switch is back on. */
    const val ENGINE_STOP_FAILED = "engine_stop_failed"

    /**
     * A turn or a delegation is in flight; the person has to confirm the change.
     *
     * No longer emitted: the turn counter went with the Pi engine, so nothing can observe work in
     * flight. The word stays because it is part of the published code set the UI matches on.
     */
    const val ENGINE_BUSY = "engine_busy"

    /** That side cannot be started or stopped right now (not installed, installing, unsaveable). */
    const val ENGINE_UNAVAILABLE = "engine_unavailable"
}

/**
 * One ordered step of a switch, for the channel's `result.steps`.
 *
 * The Pi-era steps (`stop-host`, `verify-host-gone`, `cancel-delegations`, `reconcile-mount`) are gone
 * with the moves that produced them; the four below are what a DSH switch is made of.
 */
object EngineStep {
    const val PERSIST = "persist"
    const val START_ENGINE = "start-engine"
    const val VERIFY_ENGINE = "verify-engine"
    const val STOP_ENGINE = "stop-engine"
    const val VERIFY_ENGINE_STOPPED = "verify-engine-stopped"
}
