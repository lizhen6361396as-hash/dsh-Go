package io.github.ccch1mneyyy.dsh_app.pi.lifecycle

/**
 * The counter rules of one chat turn, as data — per engine, per token.
 *
 * This exists because the counter is a safety flag ("is anything in flight right now?") and every
 * unbalanced enter turns into a lie: a switch that reports `engine_busy` while nothing is running,
 * and a person who has to confirm a switch that is not busy.
 *
 * The rule, in one place so it cannot drift:
 *
 *  - the **channel's** `turn {active:…}` call is the turn boundary — one enter when a turn opens, one
 *    exit when it closes, **for the engine that reported it and for that token**;
 *  - a **replay** of the same `(engine, token)` is a no-op: the Dart side can put a request back and
 *    re-send it, and the second send must not count as a second turn;
 *  - a **prompt record** is one record *inside* an already-open turn (an interjection is another
 *    prompt in the same turn) and never moves the counter;
 *  - the **`agent_settled` record** is the host saying the turn is over, so it closes exactly one open
 *    turn of that engine — never the other engine's.
 *
 * v29 entered on every prompt and only ever exited once per turn, so each turn leaked one unit —
 * amplified by every interjection. `TurnAccountingTest` pins the arithmetic.
 */
object TurnAccounting {
    /** The record the host sends when a turn is over. */
    const val SETTLED_RECORD = "agent_settled"

    /** The channel's turn boundary, for [engine]'s chat and [turn]. True when this call opened it. */
    fun onTurnCall(engine: EngineMode, turn: String?, active: Boolean): Boolean =
        if (active) TurnBusy.enter(engine, turn) else {
            TurnBusy.exit(engine, turn)
            false
        }

    /** One record from [engine]'s host: only a settle moves the counter, and it closes one turn. */
    fun onRecord(engine: EngineMode, type: String?): Boolean =
        type == SETTLED_RECORD && TurnBusy.exitLatest(engine)
}
