package io.github.ccch1mneyyy.dsh_app.pi

import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.DelegationTurns
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.EngineMode
import java.util.concurrent.ConcurrentHashMap

/**
 * The in-flight delegations, keyed by **(direction, turn)**, with a cancel hook each.
 *
 * One place to stop a child: when the master aborts, its tool server exits, or the person turns that
 * engine's switch off, the same [cancel] runs — the adapter's own stop ladder, by the child's recorded
 * identity. Nothing else in the app kills a delegated child.
 *
 * The direction is part of the key because both directions can be in flight at once: turning the DSH
 * switch off cancels the DSH → Pi delegations and leaves the Pi → DSH one alone ([cancelDirection]).
 */
object DelegationCoordinator {
    private data class Key(val direction: EngineMode, val turn: String)

    private val cancels = ConcurrentHashMap<Key, () -> Unit>()

    fun register(direction: EngineMode, turn: String, cancel: () -> Unit) {
        cancels[Key(direction, turn)] = cancel
    }

    fun unregister(direction: EngineMode, turn: String) {
        cancels.remove(Key(direction, turn))
    }

    /** Stops the delegation bound to [turn] in [direction]; true when something was running. */
    fun cancel(direction: EngineMode, turn: String?): Boolean {
        if (turn == null) return false
        val key = Key(direction, turn)
        val hook = cancels.remove(key) ?: return false
        DelegationTurns.release(direction, turn)
        runCatching { hook() }
        return true
    }

    /** Stops every delegation in [direction]: what turning that engine's switch off does. */
    fun cancelDirection(direction: EngineMode): Int {
        val snapshot = cancels.keys.filter { it.direction == direction }.map { it.turn }
        var stopped = 0
        for (turn in snapshot) if (cancel(direction, turn)) stopped++
        return stopped
    }

    /** Stops everything: used by process shutdown. */
    fun cancelAll(): Int {
        val snapshot = cancels.keys.toList()
        var stopped = 0
        for (key in snapshot) if (cancel(key.direction, key.turn)) stopped++
        return stopped
    }

    fun active(): Set<String> = cancels.keys.map { "${it.direction.wire}:${it.turn}" }.toSet()
}
