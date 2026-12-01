package io.github.ccch1mneyyy.dsh_app.agy.acp

/**
 * The one turn of one session, as this client can prove it.
 *
 * ACP has no "the turn is over" notification: the only proof is the answer to `session/prompt`.
 * When that answer does not arrive inside the turn window the agent may still be generating, so the
 * turn is **not** over — a page that says 「就绪」 then would let a second prompt overlap the first
 * one, which ACP cannot express. This machine therefore keeps the turn open, remembers the one
 * request whose answer is still owed, and lets that later answer settle the turn without being
 * delivered to anybody.
 *
 * Two bounded facts live here, and nowhere else:
 *
 *  - a `session/cancel` is written **once** per turn ([cancelSent] is the only way in);
 *  - if no answer comes back inside the acknowledgement window the agent ignored the stop, and the
 *    turn becomes [Phase.STUCK]: the page then offers the person an explicit process stop. Nothing
 *    here ever kills the child on its own.
 *
 * Pure state, no IO: the wire writes, the timers and the events stay in [AgyAcpClient]. Every method
 * is synchronized because three threads meet here (the turn's worker, the control thread a stop
 * arrives on, and the reader that settles it).
 */
class AgyTurnMachine {
    /** What the one turn is doing. `wire` is the value the channel publishes. */
    enum class Phase {
        IDLE,
        PROMPTING,
        CANCELLING,
        STUCK;

        val wire: String get() = name.lowercase()

        /** A turn exists and has not settled: no second turn may start. */
        val open: Boolean get() = this != IDLE
    }

    var phase: Phase = Phase.IDLE
        private set

    /** Monotonic per client: an answer is matched against the turn it belongs to. */
    var turnId: Long = 0L
        private set

    /** The prompt request whose answer is still owed after a timeout; 0 when nothing is owed. */
    var outstandingRequest: Long = 0L
        private set

    private var cancelDeadlineMs: Long = 0L

    /** A prompt was accepted: one turn, one id. */
    @Synchronized
    fun begin(): Long {
        turnId += 1
        phase = Phase.PROMPTING
        outstandingRequest = 0L
        cancelDeadlineMs = 0L
        return turnId
    }

    /**
     * The turn window closed before an answer.
     *
     * The caller has already been told "timeout"; the request is kept so its (possibly late) answer
     * can settle the turn instead of landing as a result for a later one.
     */
    @Synchronized
    fun noteTimeout(requestId: Long) {
        if (!phase.open) return
        outstandingRequest = requestId
    }

    /**
     * True only for the one request this turn is still owed — and only once.
     *
     * That answer is not content: it proves the agent finished, so it settles the turn and is
     * dropped. Any other late id is not this turn's business and takes the ordinary path.
     */
    @Synchronized
    fun claimOutstanding(requestId: Long): Boolean {
        if (requestId <= 0L || requestId != outstandingRequest) return false
        outstandingRequest = 0L
        return true
    }

    /**
     * Claims the one `session/cancel` of this turn.
     *
     * Returns false when there is no running turn, or when a stop is already on the wire: one turn
     * gets one stop instruction, however many surfaces ask for it.
     */
    @Synchronized
    fun cancelSent(nowMs: Long, ackWindowMs: Long): Boolean {
        if (phase != Phase.PROMPTING) return false
        phase = Phase.CANCELLING
        cancelDeadlineMs = nowMs + ackWindowMs.coerceAtLeast(1L)
        return true
    }

    /**
     * The acknowledgement window closed with no answer: the agent ignored the stop.
     *
     * True exactly once per turn, so the "the agent did not stop" report cannot repeat.
     */
    @Synchronized
    fun escalate(nowMs: Long): Boolean {
        if (phase != Phase.CANCELLING) return false
        if (nowMs < cancelDeadlineMs) return false
        phase = Phase.STUCK
        cancelDeadlineMs = 0L
        return true
    }

    /** The turn is over. Idempotent: the id is returned only by the call that settled it. */
    @Synchronized
    fun settle(): Long? {
        if (!phase.open) return null
        phase = Phase.IDLE
        outstandingRequest = 0L
        cancelDeadlineMs = 0L
        return turnId
    }
}
