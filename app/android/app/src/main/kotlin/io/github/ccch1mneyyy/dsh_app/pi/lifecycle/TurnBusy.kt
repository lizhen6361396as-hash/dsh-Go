package io.github.ccch1mneyyy.dsh_app.pi.lifecycle

import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

/**
 * Work in flight, **counted per engine and per turn token**.
 *
 * Turning an engine off stops that engine, so it must not silently cut a turn in half. The switch
 * asks this first and refuses with [ModeCode.ENGINE_BUSY] unless the person confirmed.
 *
 * Three properties, each of them a defect this replaced:
 *
 *  1. **Per engine.** v29 kept one number and cleared it wholesale when the Pi host exited, so with
 *     both engines on a Pi exit marked a running DSH turn as finished. Each engine's work is its own
 *     ([resetEngine] clears one side only).
 *  2. **Per token, and idempotent.** The channel's `turn {active:true}` carries the turn token, and
 *     the Dart side can replay the same token (it puts a request back and re-sends it). Opening the
 *     same `(engine, token)` twice must count **once**, and closing a token that was never opened must
 *     do nothing — otherwise every replay leaks a unit that nothing ever exits.
 *  3. **One settle, one exit.** A record that settles a turn closes exactly one open turn of that
 *     engine ([exitLatest]), never one of the other engine's.
 *
 * A delegation is work in flight without a token of its own ([enter] with no token): it is balanced by
 * its own `try/finally` and lands on the engine that asked for it.
 */
object TurnBusy {
    /** One open turn: the engine whose chat it is, and the opaque token the channel sent. */
    data class TurnKey(val engine: EngineMode, val token: String) {
        override fun toString(): String = "${engine.wire}:$token"
    }

    /** Open turns → the order they were opened in (bigger is newer). */
    private val open = ConcurrentHashMap<TurnKey, Long>()

    /** Work without a token (a delegation), per engine. */
    private val extras = ConcurrentHashMap<EngineMode, AtomicInteger>()

    private val sequence = AtomicLong(0)

    private fun key(engine: EngineMode, token: String?): TurnKey? =
        token?.trim()?.takeIf { it.isNotEmpty() }?.let { TurnKey(engine, it) }

    private fun extras(engine: EngineMode): AtomicInteger =
        extras.computeIfAbsent(engine) { AtomicInteger(0) }

    /**
     * Opens one unit of work for [engine]. With a [token] this is the turn boundary: a replay of the
     * same token is a no-op and returns false. Without one it is a plain depth unit.
     */
    fun enter(engine: EngineMode, token: String? = null): Boolean {
        val key = key(engine, token) ?: run {
            extras(engine).incrementAndGet()
            return true
        }
        return open.putIfAbsent(key, sequence.incrementAndGet()) == null
    }

    /** Closes [engine]'s work: that exact token when given, else one depth unit. Unknown tokens are a no-op. */
    fun exit(engine: EngineMode, token: String? = null) {
        val key = key(engine, token)
        if (key == null) {
            extras[engine]?.updateAndGet { if (it > 0) it - 1 else 0 }
            return
        }
        open.remove(key)
    }

    /**
     * The host said the turn is over: close the **newest** open turn of [engine], and only that one.
     * Returns false when that engine has no open turn.
     */
    fun exitLatest(engine: EngineMode): Boolean {
        val newest = open.entries
            .filter { it.key.engine == engine }
            .maxByOrNull { it.value }
            ?: return false
        return open.remove(newest.key) != null
    }

    /** True when **either** engine has work in flight: that is what the mode map reports. */
    val busy: Boolean get() = open.isNotEmpty() || extras.values.any { it.get() > 0 }

    /** True when [engine] has work in flight: that is what a switch on that side has to ask about. */
    fun busyIn(engine: EngineMode): Boolean =
        open.keys.any { it.engine == engine } || (extras[engine]?.get() ?: 0) > 0

    fun isOpen(engine: EngineMode, token: String?): Boolean {
        val key = key(engine, token) ?: return false
        return open.containsKey(key)
    }

    /** The open turn tokens of [engine], oldest first. Diagnostics and tests. */
    fun openTokens(engine: EngineMode): List<String> =
        open.entries.filter { it.key.engine == engine }.sortedBy { it.value }.map { it.key.token }

    /** Diagnostics and tests only: how many units [engine] has open. */
    fun depthFor(engine: EngineMode): Int =
        open.keys.count { it.engine == engine } + (extras[engine]?.get() ?: 0)

    /** Diagnostics and tests only: how many units both engines have open. */
    val depthNow: Int get() = open.size + extras.values.sumOf { it.get() }

    /**
     * Clears **one** engine's work. Called when that engine's own process ends (a Pi host exiting):
     * its turns cannot outlive it, while the other engine's turns are none of its business.
     */
    fun resetEngine(engine: EngineMode) {
        open.keys.filter { it.engine == engine }.forEach { open.remove(it) }
        extras[engine]?.set(0)
    }

    /** Clears everything: process shutdown, and tests. */
    fun reset() {
        open.clear()
        extras.clear()
    }
}
