package io.github.ccch1mneyyy.dsh_app.pi

import android.content.Context
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.DelegationAvailability
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.DelegationGate
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.EngineMode
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.EngineStep
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.ModeCode
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.ModeState
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.PiModeAvailability
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.SwitchBusy
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.TurnBusy
import io.github.ccch1mneyyy.dsh_app.runtime.RuntimeController
import java.io.File

/**
 * The one owner of the two independent engine switches.
 *
 *  - **DSH** and **Pi** are separate on/off switches. Either may be on alone, both may be on
 *    together, both may be off. There is no "the selected engine" and no transaction between them:
 *    [setEngine] moves **one side** and never the other.
 *  - **Delegation is derived**: it exists exactly while both switches are on
 *    ([ModeState.delegationAllowed]). Nothing persists it, so it cannot drift from the switches.
 *
 * Consequences the code keeps on purpose:
 *
 *  - turning Pi off does **not** stop the engine, and turning the engine off does **not** stop Pi;
 *  - turning one side off **cancels that side's delegations** ([DelegationCoordinator.cancelDirection])
 *    — a delegation belongs to the master that started it, so it cannot outlive that master's switch;
 *  - the switch is persisted **before** the side is stopped (a crash mid-switch leaves the switches
 *    the person asked for) and **put back** if that side then refuses to start or stop, so the stored
 *    state never claims something the phone is not doing;
 *  - [reconcileMount] writes **both** mounts whenever delegation is available. It never removes "the
 *    other side" — there is no other side to remove.
 */
object AppModeController {
    private const val ENGINE_STOP_TIMEOUT_MS = 12_000L
    private const val ENGINE_START_TIMEOUT_MS = 20_000L
    private const val PI_STOP_TIMEOUT_MS = 4_000L
    private const val POLL_MS = 100L

    /** What one switch did: a code, the ordered steps, and a detail when the code needs one. */
    data class Result(
        val code: String,
        val steps: List<String>,
        val detail: String? = null,
    ) {
        fun toMap(): Map<String, Any?> = mapOf(
            "code" to code,
            "detail" to detail,
            "steps" to steps,
        )
    }

    fun state(context: Context): ModeState = ModeStore.read(context)

    /**
     * Kept as the last line of defence at every engine start path, and **no longer a mode check**:
     * the two switches are independent, so no switch state refuses an engine start. What still keeps
     * the engine from running twice is the engine's own single-process guard, not this.
     */
    @Suppress("UNUSED_PARAMETER")
    fun blocksDshStart(context: Context): Boolean = false

    /** True while both switches are on: the derived delegation capability. */
    fun delegationAllowed(context: Context): Boolean = state(context).delegationAllowed

    /**
     * A turn (either engine, as reported) or a delegation in either direction is in flight.
     *
     * This is what the `mode` map reports as `busyTurn`: "is anything running at all?" — a UI badge,
     * not a switch gate.
     */
    fun busy(): Boolean = TurnBusy.busy || DelegationGate.busy

    /** True when **this** engine has work in flight: its own turn, or a delegation in its direction. */
    fun busyFor(engine: EngineMode): Boolean = TurnBusy.busyIn(engine) || DelegationGate.busyIn(engine)

    /**
     * Would moving [engine] to [on] disturb work in flight?
     *
     * Per engine, because a switch that starts nothing cuts nothing: a DSH turn must not force a
     * confirmation for flipping Pi **on** (v29 asked one global question and did). Turning a side
     * **off** while delegation is available also counts the other direction: both mounts and the
     * socket go away when the switches stop being both-on, which cancels that delegation too.
     */
    fun switchDisturbsWork(engine: EngineMode, on: Boolean, state: ModeState): Boolean {
        val other = engine.other
        return SwitchBusy.disturbsWork(
            on = on,
            delegateAvailable = state.delegationAllowed,
            ownBusy = busyFor(engine),
            otherBusy = busyFor(other),
        )
    }

    /**
     * Moves **one** switch. Blocking (up to ~20 s for the engine); call it off the platform thread.
     *
     * [confirmBusy] is the person's answer to "a turn is running, change it anyway?". A switch that
     * would cut a turn in half is refused with [ModeCode.ENGINE_BUSY] unless they confirmed.
     */
    @Synchronized
    fun setEngine(context: Context, engine: EngineMode, on: Boolean, confirmBusy: Boolean = false): Result {
        val app = context.applicationContext
        val current = ModeStore.read(app)
        if (!PiModeAvailability.ENABLED && engine == EngineMode.PI && on) {
            return Result(ModeCode.ENGINE_UNAVAILABLE, emptyList(), "Pi mode is temporarily disabled")
        }
        if (current.isOn(engine) == on) return Result(ModeCode.ENGINE_ALREADY, emptyList())
        if (switchDisturbsWork(engine, on, current) && !confirmBusy) {
            return Result(ModeCode.ENGINE_BUSY, emptyList(), "a turn is in flight on this side")
        }

        val controller = runCatching { RuntimeController.get(app) }.getOrNull()
        val steps = mutableListOf<String>()
        return when {
            engine == EngineMode.DSH && on -> turnDshOn(app, current, controller, steps)
            engine == EngineMode.DSH -> turnDshOff(app, current, controller, steps)
            on -> turnPiOn(app, current, steps)
            else -> turnPiOff(app, current, steps)
        }
    }

    /**
     * Brings the mounts in line with the switches: both mounts and the socket while delegation is
     * available, neither while it is not.
     */
    fun reconcileMount(context: Context) {
        val app = context.applicationContext
        val state = ModeStore.read(app)
        DelegationMount.forgetProbe()
        if (!state.delegationAllowed) {
            DelegateSocketServer.stop()
            DelegationMount.unmountAll(app)
            return
        }
        DelegateSocketServer.start(app, DelegateSocketServer.handlerFor(app))
        // Both sides, in one pass: each engine may be the one the person is talking to.
        DelegationMount.writeFiles(app)
    }

    /**
     * The read-only `mode` map the channel and the UI read: the two switches, the derived delegation
     * capability (with the reason when it is missing), both phases and the busy flag.
     *
     * `busyTurn` is "either engine has work in flight" — a badge, not a gate: each switch asks about
     * its own side ([switchDisturbsWork]).
     *
     * `delegateReason` is null whenever delegation is available or merely **unproven**: it names only
     * facts that really stop the tool (no socket, a missing mount, a probe that already failed for the
     * current files). It never probes — this runs on the platform thread and from the mode channel's
     * first frame.
     */
    fun status(context: Context): Map<String, Any?> {
        val app = context.applicationContext
        val state = ModeStore.read(app)
        val controller = runCatching { RuntimeController.get(app) }.getOrNull()
        val piPhase = runCatching { PiLifecycle.phase(app) }.getOrNull()
        val reason = runCatching {
            DelegationAvailability.reason(
                delegateAvailable = state.delegationAllowed,
                socketRunning = DelegateSocketServer.serving(app),
                mounted = EngineMode.entries.associateWith { DelegationMount.mountReady(app, it) },
                probeFailed = EngineMode.entries.associateWith {
                    DelegationMount.probeVerdict(app, it)?.not()
                },
            )
        }.getOrNull()
        return mapOf(
            "dshOn" to state.dshOn,
            "piOn" to state.piOn,
            "delegateAvailable" to state.delegationAllowed,
            "delegateReason" to reason,
            "dshPhase" to controller?.phase?.wire,
            "piPhase" to piPhase,
            "busyTurn" to busy(),
            "since" to state.sinceMs,
        )
    }

    // ── the four single-sided moves ─────────────────────────────────────────────────────

    /** DSH on: persist, start the engine with the person's own launch options, verify it is up. */
    private fun turnDshOn(
        app: Context,
        current: ModeState,
        controller: RuntimeController?,
        steps: MutableList<String>,
    ): Result {
        if (!runtimeReopenable(app)) {
            return Result(ModeCode.ENGINE_UNAVAILABLE, emptyList(), "the runtime is not installed")
        }
        if (controller?.phase == RuntimeController.Phase.INSTALLING) {
            return Result(ModeCode.ENGINE_UNAVAILABLE, emptyList(), "the runtime is installing")
        }
        val next = current.switches.with(EngineMode.DSH, true, System.currentTimeMillis())
        steps += EngineStep.PERSIST
        if (!ModeStore.write(app, next)) {
            return Result(ModeCode.ENGINE_UNAVAILABLE, emptyList(), "the switch could not be saved")
        }
        steps += EngineStep.START_ENGINE
        runCatching { controller?.restartForModeSwitch() }
        steps += EngineStep.VERIFY_ENGINE
        if (!awaitEngineUp(app, ENGINE_START_TIMEOUT_MS)) {
            ModeStore.write(app, current.switches)
            return Result(ModeCode.ENGINE_START_FAILED, steps, "the engine did not start")
        }
        steps += EngineStep.RECONCILE_MOUNT
        reconcileMount(app)
        return Result(ModeCode.ENGINE_STARTED, steps)
    }

    /** DSH off: persist, cancel the DSH-side delegations, stop the engine, verify it is stopped. */
    private fun turnDshOff(
        app: Context,
        current: ModeState,
        controller: RuntimeController?,
        steps: MutableList<String>,
    ): Result {
        val next = current.switches.with(EngineMode.DSH, false, System.currentTimeMillis())
        steps += EngineStep.PERSIST
        if (!ModeStore.write(app, next)) {
            return Result(ModeCode.ENGINE_UNAVAILABLE, emptyList(), "the switch could not be saved")
        }
        steps += EngineStep.CANCEL_DELEGATIONS
        runCatching { DelegationCoordinator.cancelDirection(EngineMode.DSH) }
        steps += EngineStep.STOP_ENGINE
        runCatching { controller?.stop() }
        steps += EngineStep.VERIFY_ENGINE_STOPPED
        if (!awaitEngineStopped(app, ENGINE_STOP_TIMEOUT_MS)) {
            ModeStore.write(app, current.switches)
            return Result(ModeCode.ENGINE_STOP_FAILED, steps, "the engine did not stop")
        }
        steps += EngineStep.RECONCILE_MOUNT
        reconcileMount(app)
        return Result(ModeCode.ENGINE_STOPPED, steps)
    }

    /**
     * Pi on: persist the switch and bring the mounts in line.
     *
     * The Pi host itself is started by the Pi channel's own `start` (a Pi host with no event sink
     * would be a process nobody can talk to), so this side only makes it *allowed* — and writes the
     * Pi-side mount before that start, because the engine's launch path cannot write it when the
     * engine is not running.
     */
    private fun turnPiOn(app: Context, current: ModeState, steps: MutableList<String>): Result {
        val next = current.switches.with(EngineMode.PI, true, System.currentTimeMillis())
        steps += EngineStep.PERSIST
        if (!ModeStore.write(app, next)) {
            return Result(ModeCode.ENGINE_UNAVAILABLE, emptyList(), "the switch could not be saved")
        }
        steps += EngineStep.RECONCILE_MOUNT
        reconcileMount(app)
        return Result(ModeCode.ENGINE_STARTED, steps)
    }

    /** Pi off: persist, cancel the Pi-side delegations, stop the host, verify it is gone. */
    private fun turnPiOff(app: Context, current: ModeState, steps: MutableList<String>): Result {
        val next = current.switches.with(EngineMode.PI, false, System.currentTimeMillis())
        steps += EngineStep.PERSIST
        if (!ModeStore.write(app, next)) {
            return Result(ModeCode.ENGINE_UNAVAILABLE, emptyList(), "the switch could not be saved")
        }
        steps += EngineStep.CANCEL_DELEGATIONS
        runCatching { DelegationCoordinator.cancelDirection(EngineMode.PI) }
        steps += EngineStep.STOP_HOST
        val stopped = runCatching { PiLifecycle.stopHost(app) }.getOrDefault(false)
        steps += EngineStep.VERIFY_HOST_GONE
        if (!stopped && !awaitPiGone(app, PI_STOP_TIMEOUT_MS)) {
            ModeStore.write(app, current.switches)
            return Result(ModeCode.ENGINE_STOP_FAILED, steps, "the Pi host did not stop")
        }
        steps += EngineStep.RECONCILE_MOUNT
        reconcileMount(app)
        return Result(ModeCode.ENGINE_STOPPED, steps)
    }

    // ── waiting ────────────────────────────────────────────────────────────────────────

    private fun runtimeReopenable(context: Context): Boolean {
        val rootfs = File(context.filesDir, "runtime/rootfs")
        if (!rootfs.isDirectory) return false
        val phase = runCatching { RuntimeController.get(context).phase }.getOrNull() ?: return false
        return phase != RuntimeController.Phase.NOT_INSTALLED
    }

    private fun awaitEngineStopped(context: Context, timeoutMs: Long): Boolean = await(timeoutMs) {
        val phase = runCatching { RuntimeController.get(context).phase }.getOrNull() ?: return@await true
        phase !in setOf(
            RuntimeController.Phase.STARTING, RuntimeController.Phase.RUNNING,
            RuntimeController.Phase.STOPPING, RuntimeController.Phase.INSTALLING,
        )
    }

    private fun awaitEngineUp(context: Context, timeoutMs: Long): Boolean = await(timeoutMs) {
        val phase = runCatching { RuntimeController.get(context).phase }.getOrNull()
        phase == RuntimeController.Phase.STARTING || phase == RuntimeController.Phase.RUNNING
    }

    private fun awaitPiGone(context: Context, timeoutMs: Long): Boolean = await(timeoutMs) {
        runCatching { PiLifecycle.readRecord(context) }.getOrNull() == null
    }

    private inline fun await(timeoutMs: Long, condition: () -> Boolean): Boolean {
        if (condition()) return true
        val deadline = System.nanoTime() + timeoutMs * 1_000_000L
        while (System.nanoTime() < deadline) {
            try {
                Thread.sleep(POLL_MS)
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
                return false
            }
            if (condition()) return true
        }
        return condition()
    }
}
