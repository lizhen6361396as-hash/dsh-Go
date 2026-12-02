package io.github.ccch1mneyyy.dsh_app.pi

import android.content.Context
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.EngineMode
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.EngineStep
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.ModeCode
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.ModeState
import io.github.ccch1mneyyy.dsh_app.runtime.RuntimeController
import java.io.File

/**
 * The **DSH on/off switch** — everything that is left of the two-engine controller.
 *
 * The Pi engine is removed from this build: there is no second process to start, no host to stop, no
 * delegation to mount and no turn to wait for. What remains is the half the switch page still uses:
 * persist one switch, start or stop the engine, verify it, and report the state. `engine:'pi'` is
 * answered rather than obeyed ([ModeCode.ENGINE_UNAVAILABLE]), so an older client hears "this build
 * has no Pi" instead of a missing method.
 *
 * Two behaviours deliberately did not change with the removal:
 *
 *  - **the engine is never gated by a mode** (the old `blocksDshStart` was already a constant `false`
 *    in the previous build, so its call sites are gone rather than inverted);
 *  - **the switches still live in `dsh-app-mode`** with the v29 projection written beside them
 *    ([ModeStore]), so an upgraded Pi-on installation keeps its recorded preference instead of being
 *    silently rewritten.
 */
object AppModeController {
    private const val ENGINE_STOP_TIMEOUT_MS = 12_000L
    private const val ENGINE_START_TIMEOUT_MS = 20_000L
    private const val POLL_MS = 100L

    /** What the Pi switch answers with, and why: a code the UI already knows how to show. */
    const val PI_REMOVED_DETAIL = "Pi mode is not part of this build"

    /** What one switch did: a code, the ordered steps, and a detail when the code needs one. */
    data class Result(
        val code: String,
        val steps: List<String>,
        val detail: String? = null,
    ) {
        /**
         * True when the phone really is in the state the switch asked for: started, stopped, or
         * already there. A refusal or a failed verification is `false`, and the event says so.
         */
        fun committed(): Boolean = code == ModeCode.ENGINE_STARTED ||
            code == ModeCode.ENGINE_STOPPED ||
            code == ModeCode.ENGINE_ALREADY

        fun toMap(): Map<String, Any?> = mapOf(
            "code" to code,
            "detail" to detail,
            "steps" to steps,
        )
    }

    /**
     * Moves **one** switch. Blocking (up to ~20 s for the engine); call it off the platform thread.
     *
     * [confirmBusy] is kept because it is part of the channel's arguments, and it can no longer
     * change the answer: the turn counter went with the Pi engine, so nothing here can observe a turn
     * in flight. A switch therefore never answers [ModeCode.ENGINE_BUSY] any more.
     */
    @Suppress("UNUSED_PARAMETER")
    @Synchronized
    fun setEngine(context: Context, engine: EngineMode, on: Boolean, confirmBusy: Boolean = false): Result {
        val app = context.applicationContext
        val current = ModeStore.read(app)
        if (engine == EngineMode.PI) {
            // Nothing to start: this build ships no Pi. Nothing to stop either — the switch is
            // already off wherever it is read (see ModeStore/PiModeAvailability).
            return if (on) {
                Result(ModeCode.ENGINE_UNAVAILABLE, emptyList(), PI_REMOVED_DETAIL)
            } else {
                Result(ModeCode.ENGINE_ALREADY, emptyList())
            }
        }
        if (current.isOn(engine) == on) return Result(ModeCode.ENGINE_ALREADY, emptyList())

        val controller = runCatching { RuntimeController.get(app) }.getOrNull()
        val steps = mutableListOf<String>()
        return if (on) turnDshOn(app, current, controller, steps) else turnDshOff(app, current, controller, steps)
    }

    /**
     * The read-only `mode` map the channel and the UI read.
     *
     * The Pi fields are **fixed**, not computed: `piOn`/`delegateAvailable` are `false`,
     * `delegateReason`/`piPhase` are `null` and `busyTurn` is `false`. They stay in the map because
     * the frame's *shape* is the contract — a reader that types both switch fields would reject an
     * answer that only carried one.
     */
    fun status(context: Context): Map<String, Any?> {
        val app = context.applicationContext
        val state = ModeStore.read(app)
        val controller = runCatching { RuntimeController.get(app) }.getOrNull()
        return mapOf(
            "dshOn" to state.dshOn,
            "piOn" to false,
            "delegateAvailable" to false,
            "delegateReason" to null,
            "dshPhase" to controller?.phase?.wire,
            "piPhase" to null,
            "busyTurn" to false,
            "since" to state.sinceMs,
        )
    }

    // ── the two single-sided moves ─────────────────────────────────────────────────────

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
        return Result(ModeCode.ENGINE_STARTED, steps)
    }

    /** DSH off: persist, stop the engine, verify it is stopped. */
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
        steps += EngineStep.STOP_ENGINE
        runCatching { controller?.stop() }
        steps += EngineStep.VERIFY_ENGINE_STOPPED
        if (!awaitEngineStopped(app, ENGINE_STOP_TIMEOUT_MS)) {
            ModeStore.write(app, current.switches)
            return Result(ModeCode.ENGINE_STOP_FAILED, steps, "the engine did not stop")
        }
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
