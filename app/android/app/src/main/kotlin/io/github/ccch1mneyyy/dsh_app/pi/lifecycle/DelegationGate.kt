package io.github.ccch1mneyyy.dsh_app.pi.lifecycle

import java.util.concurrent.ConcurrentHashMap

/**
 * One delegation at a time **per direction**, app-wide.
 *
 * "A single other-child result" is not a slogan: two prompts in flight in the same direction would
 * interleave two answers, and a child started twice would be two children. The gate is the cheapest
 * thing that makes that true, and a second attempt in the same direction gets a code ([BUSY])
 * instead of a queue it cannot see.
 *
 * There are **two** slots, not one: with both engines on, the DSH chat and the Pi chat may each
 * delegate to the other at the same time. The direction is the master's side ([EngineMode.DSH] means
 * "the DSH chat delegates to Pi"), so the two slots never describe the same child.
 */
object DelegationGate {
    const val BUSY = "delegate_busy"

    private val inFlight = ConcurrentHashMap<EngineMode, Boolean>()

    /** True when this caller owns the slot for [direction]; it must call [end] in a `finally`. */
    fun tryBegin(direction: EngineMode): Boolean = inFlight.putIfAbsent(direction, true) == null

    fun end(direction: EngineMode) {
        inFlight.remove(direction)
    }

    /** True when that direction has a delegation in flight. */
    fun busyIn(direction: EngineMode): Boolean = inFlight.containsKey(direction)

    /** True when either direction has one: a switch has to ask about both. */
    val busy: Boolean get() = inFlight.isNotEmpty()

    fun reset() {
        inFlight.clear()
    }
}
