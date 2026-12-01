package io.github.ccch1mneyyy.dsh_app.pi.lifecycle

import java.util.concurrent.ConcurrentHashMap

/**
 * Per-turn binding for delegations, keyed by **(engine, turn)**.
 *
 * A delegation belongs to exactly one turn of one master's chat. The turn is a short opaque token
 * the caller creates before the call and ends after it; the app refuses a request whose turn it does
 * not know, and a turn can only have one delegation in flight. That is what makes "cancel on master
 * abort / exit / engine switch" possible at all: the app always knows which turn a child belongs to,
 * so it can stop that child by identity when the turn goes away.
 *
 * The engine is part of the key because both engines can now be open at once: the DSH chat's turn
 * `t1` and the Pi chat's turn `t1` are two different turns, and a delegation in one direction must
 * never borrow the other direction's turn.
 */
object DelegationTurns {
    /** One open turn of one engine. */
    data class TurnKey(val engine: EngineMode, val turn: String) {
        override fun toString(): String = "${engine.wire}:$turn"
    }

    /** Turns the app has been told about and that are still open. */
    private val open = ConcurrentHashMap<TurnKey, Long>()

    /** Turn → the delegation running for it (one at a time). */
    private val running = ConcurrentHashMap<TurnKey, Boolean>()

    const val MAX_TURN_LENGTH = 64

    fun valid(turn: String?): Boolean =
        !turn.isNullOrEmpty() && turn.length <= MAX_TURN_LENGTH && turn.all { it.isLetterOrDigit() || it in "-_:." }

    /** Opens a turn for [engine]. False when the token is malformed or already open. */
    fun begin(engine: EngineMode, turn: String?, nowMs: Long): Boolean {
        if (!valid(turn)) return false
        return open.putIfAbsent(TurnKey(engine, turn!!), nowMs) == null
    }

    fun end(engine: EngineMode, turn: String?) {
        if (!valid(turn)) return
        val key = TurnKey(engine, turn!!)
        open.remove(key)
        running.remove(key)
    }

    fun isOpen(engine: EngineMode, turn: String?): Boolean =
        valid(turn) && open.containsKey(TurnKey(engine, turn!!))

    /** Binds a delegation to [turn]; false when the turn is unknown or already delegating. */
    fun claim(engine: EngineMode, turn: String?): Boolean {
        if (!isOpen(engine, turn)) return false
        return running.putIfAbsent(TurnKey(engine, turn!!), true) == null
    }

    fun release(engine: EngineMode, turn: String?) {
        if (!valid(turn)) return
        running.remove(TurnKey(engine, turn!!))
    }

    fun busy(engine: EngineMode, turn: String?): Boolean =
        valid(turn) && running.containsKey(TurnKey(engine, turn!!))

    /**
     * The turn of [engine] a delegation belongs to when the request did not name one: the **newest**
     * open turn, or null when that engine has none.
     *
     * Newest, and not "whatever the map iterates first": `ConcurrentHashMap` has no order, so an
     * arbitrary pick made a delegation name the wrong turn when a chat had two open (and the request
     * then failed as `delegate_turn_required`). The order is the one turns were opened in; equal
     * timestamps break the tie by token so the answer is always the same.
     */
    fun openFor(engine: EngineMode): String? =
        open.entries
            .filter { it.key.engine == engine }
            .maxWithOrNull(compareBy<Map.Entry<TurnKey, Long>> { it.value }.thenBy { it.key.turn })
            ?.key?.turn

    /** The open turns of [engine]. */
    fun openTurns(engine: EngineMode): Set<String> =
        open.keys.filter { it.engine == engine }.mapTo(LinkedHashSet()) { it.turn }

    fun activeKeys(): Set<TurnKey> = open.keys.toSet()

    fun reset() {
        open.clear()
        running.clear()
    }
}
