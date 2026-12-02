package io.github.ccch1mneyyy.dsh_app.agy.acp

import io.github.ccch1mneyyy.dsh_app.agy.AgyAcpCodes
import io.github.ccch1mneyyy.dsh_app.agy.AgyAcpPolicy
import java.io.BufferedReader
import java.io.BufferedWriter
import java.io.IOException
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutionException
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import org.json.JSONObject

/**
 * The ACP v1 client for one `agy acp` child.
 *
 * The constructor takes the [Process] the launcher already started
 * ([io.github.ccch1mneyyy.dsh_app.agy.AgyAcpProcess]) and nothing else about the machine: no
 * `Context`, no rootfs, no path, no environment, and above all no credential. Everything that
 * decides *what* is started (argv, `env -i`, the agent's own `HOME=/root`) stays with the
 * launcher; this class only speaks to the pipes it is handed.
 *
 * What this client is allowed to do, and what it therefore never does:
 *
 *  - **No capability for the agent to use this app.** `initialize` advertises `fs` and `terminal`
 *    as false; a request for `fs/…` or `terminal/…` is answered with `-32601` and only reported.
 *  - **No automatic answer.** A `session/request_permission` is surfaced to [Listener] and left
 *    unanswered until a person calls [answerPermission]. Nothing answers it on its own: not a
 *    timer, not a "default allow", not a retry.
 *  - **No automatic turn.** [sendPrompt] is the only way text reaches the agent; it refuses blank
 *    text and refuses to run while another turn is in flight. A failed or timed-out prompt is
 *    reported, never re-sent, and nothing here schedules a message.
 *  - **No raw payload anywhere.** There is no logging in this package. A fault carries a generic
 *    detail; an agent error carries the agent's own message; a record is never echoed.
 *  - **Fail closed.** EOF, a broken record, an oversized record, a failed write, or a queue that
 *    overflowed because the consumer is gone all end the client: outstanding permissions are
 *    cancelled, pending calls fail, the phase becomes [Phase.DEAD] and the child is reaped.
 *
 * Sessions are single-use per client and generation-stamped: [generation] increments each time a
 * session is opened or resumed, and a permission request remembers the generation it was minted
 * for. An answer for an older generation, or an update for a session this client no longer owns,
 * never reaches the new one.
 */
class AgyAcpClient(
    private val process: Process,
    private val listener: Listener,
    private val config: Config = Config(),
) {
    interface Listener {
        /** One rendered step of the current turn, with the session and generation it belongs to. */
        fun onUpdate(update: AgyUpdate, sessionId: String, generation: Long)

        /** A person-facing permission prompt. It stays unanswered until [answerPermission]. */
        fun onPermissionRequest(request: AgyPermissionRequest)

        /** Nobody answered in time; the client has already told the agent "cancelled". */
        fun onPermissionExpired(requestId: String)

        /**
         * The agent asked for a method this client does not serve (for example `fs/…`).
         */
        fun onUnsupportedRequest(method: String)

        /**
         * A turn just began, with the id a later [onTurnSettled] will carry.
         *
         * The answer to `session/prompt` only arrives when the turn is over, so this is the only
         * moment a page can be told which turn it is waiting on — and therefore the only way it can
         * tell its own turn's settle from a stale one.
         */
        fun onTurnStarted(turnId: Long)

        /**
         * The one turn is over, and [stopReason] is the agent's own (or null when the answer was a
         * late one this side had already given up on). Called exactly once per turn.
         */
        fun onTurnSettled(turnId: Long, stopReason: String?)

        /**
         * A `session/cancel` went unanswered past the acknowledgement window: the agent kept
         * working. Nothing has been killed — this is the signal that a person may now stop agy.
         */
        fun onTurnStuck(turnId: Long)

        /** Terminal: the client is dead and will not speak again. Reported once. */
        fun onFault(fault: AgyFault)
    }

    data class Config(
        val clientName: String = "dsh-go",
        val clientVersion: String = "1",
        val maxRecordChars: Int = AgyAcpPolicy.MAX_RECORD_CHARS,
        /** Above this many undelivered events the consumer is gone: the client fails closed. */
        val maxQueuedEvents: Int = 4096,
        val startTimeoutMs: Long = AgyAcpPolicy.START_TIMEOUT_MS,
        val sessionTimeoutMs: Long = AgyAcpPolicy.NEW_SESSION_TIMEOUT_MS,
        val turnTimeoutMs: Long = AgyAcpPolicy.PROMPT_TIMEOUT_MS,
        /**
         * How long a `session/cancel` may go unanswered before the agent is reported as not
         * stopping. Nothing is killed when it expires: the page offers the person a process stop.
         */
        val cancelAckTimeoutMs: Long = AgyAcpPolicy.CANCEL_ACK_TIMEOUT_MS,
        /** How long a permission sheet may sit unanswered before the agent is told "cancelled". */
        val permissionTimeoutMs: Long = AgyAcpPolicy.PERMISSION_DEADLINE_MS,
    )

    enum class Phase { NEW, INITIALIZED, READY, PROMPTING, DEAD }

    private data class PendingPermission(
        val requestId: String,
        val recordId: AcpId,
        val prompt: AcpPermissionPrompt,
        val generation: Long,
    )

    private sealed class Event {
        class Update(val params: JSONObject?) : Event()
        class Request(val record: AcpRecord.Request) : Event()

        /**
         * A fence in the delivery queue. The agent writes its replay *before* the answer, so this is
         * what makes "everything it replayed is in the buffer" true rather than hopeful: the answer
         * waits until the queue has been consumed up to here.
         */
        class Barrier(val passed: CompletableFuture<Boolean>) : Event()
    }

    private sealed class RecordRead {
        class Line(val text: String) : RecordRead()
        object End : RecordRead()
        object TooLong : RecordRead()
    }

    private class TransportClosed(message: String) : Exception(message)

    private data class Reply(val result: JSONObject?, val failure: AgyFailure?) {
        companion object {
            fun ok(result: JSONObject): Reply = Reply(result, null)
            fun err(failure: AgyFailure): Reply = Reply(null, failure)
        }
    }

    @Volatile
    var phase: Phase = Phase.NEW
        private set

    @Volatile
    var sessionId: String? = null
        private set

    /** Bumped by every opened or resumed session: the stamp a permission answer must match. */
    @Volatile
    var generation: Long = 0L
        private set

    /**
     * The selectors **this** session's own answer advertised, newest-first truth.
     *
     * Filled from the `session/new` / `session/load` result, replaced wholesale by every
     * `session/set_config_option` answer and by every `config_option_update` the agent sends, and
     * cleared the moment a different session is adopted. Nothing here is cached across sessions and
     * nothing is fetched from anywhere else: a model list that the live session did not send does
     * not exist for this client.
     */
    @Volatile
    private var configOptions: List<AgyConfigOption> = emptyList()

    /** The current session's catalog; empty when the agent advertised none or none is open. */
    fun configOptions(): List<AgyConfigOption> = configOptions

    /** What the one turn is doing right now, as `status` and a `cancel` answer report it. */
    fun turnPhase(): AgyTurnMachine.Phase = turn.phase

    /** The turn's own id: a page matches a settle against the turn it is looking at with it. */
    fun turnId(): Long = turn.turnId

    /**
     * Advances the turn's clock and reports an ignored stop once.
     *
     * A read of `status` is enough to learn that the agent never acknowledged the `session/cancel`:
     * the watchdog below is a convenience, this poll is the source of truth. Nothing is written and
     * nothing is killed here.
     */
    fun pollTurn(): AgyTurnMachine.Phase {
        if (turn.phase == AgyTurnMachine.Phase.CANCELLING && turn.escalate(System.currentTimeMillis())) {
            val id = turn.turnId
            report { listener.onTurnStuck(id) }
        }
        return turn.phase
    }


    /**
     * The `session/load` in flight, if any: the conversation it is replaying is buffered here
     * instead of being delivered as live updates (ACP replays history **before** it answers).
     *
     * Guarded by [loadLock] together with [sessionId], so the "stop buffering + adopt the session"
     * step is atomic: no replayed update can slip between them and be lost.
     */
    private var loadInFlight: LoadReplay? = null

    private val loadLock = Any()

    private class LoadReplay(val sessionId: String) {
        val updates = ArrayList<AgyUpdate>()
        var chars = 0
        var received = 0
        var dropped = 0
        var permissionsCancelled = 0

        fun offer(update: AgyUpdate): Boolean {
            received += 1
            val size = replayCharCost(update)
            if (updates.size >= AgyReplay.MAX_UPDATES || chars + size > AgyReplay.MAX_CHARS) {
                dropped += 1
                return false
            }
            updates.add(update)
            chars += size
            return true
        }

        fun toReplay(): AgyReplay =
            AgyReplay(updates.toList(), received, dropped, permissionsCancelled)
    }


    @Volatile
    private var lastFault: AgyFault? = null

    @Volatile
    private var loadSessionAdvertised = false

    @Volatile
    private var readerThread: Thread? = null

    @Volatile
    private var dispatchThread: Thread? = null

    /**
     * The tail of the child's stderr, bounded and newest-last.
     *
     * The pipe is drained by its own daemon thread for two reasons: an undrained stderr can block
     * the child once the pipe buffer fills, and a child that dies before its first ACP record
     * explains itself exactly here (PRoot and the loader both fail on stderr). Nothing else in
     * this package logs; this is the one place that keeps the child's own words.
     *
     * Bounded twice: at most [stderrLimit] lines, and at most [maxStderrLineChars] characters per
     * line — the reader discards the rest of an over-long line as it arrives, so a single enormous
     * line costs the same as a short one. This collection never reaches Flutter: the host digests
     * it into a fixed vocabulary of failure layers.
     */
    private val stderrLines = ArrayDeque<String>()
    private val stderrLock = Any()
    private val stderrLimit = 40
    private val maxStderrLineChars = 512

    /** How many lines the child wrote in total, kept lines included: a count, never text. */
    @Volatile
    private var stderrSeen: Long = 0

    @Volatile
    private var stderrThread: Thread? = null

    /** Up to [limit] newest stderr lines, for the host's own digest. Never content of a turn. */
    fun stderrTail(limit: Int = 20): List<String> = synchronized(stderrLock) {
        stderrLines.takeLast(limit.coerceIn(1, stderrLimit))
    }

    /** Every stderr line the child wrote so far, as a number. */
    fun stderrSeenLines(): Long = stderrSeen

    @Volatile
    private var scheduler: ScheduledExecutorService? = null

    private val writeLock = Any()
    private val schedulerLock = Any()
    private val writer = BufferedWriter(OutputStreamWriter(process.outputStream, Charsets.UTF_8))
    private val nextId = AtomicLong(0)
    private val permissionTokens = AtomicLong(0)
    private val dead = AtomicBoolean(false)
    private val threadsStarted = AtomicBoolean(false)
    private val pending = ConcurrentHashMap<Long, CompletableFuture<AcpRecord.Response>>()
    private val pendingPermissions = ConcurrentHashMap<String, PendingPermission>()
    private val sessionCalls = java.util.concurrent.locks.ReentrantReadWriteLock()
    private val executionModes = setOf("default", "accept-edits", "auto", "plan")

    private inline fun <T> sessionCall(exclusive: Boolean = false, call: () -> AgyCall<T>): AgyCall<T> {
        val gate = if (exclusive) sessionCalls.writeLock() else sessionCalls.readLock()
        if (!gate.tryLock()) return AgyCall.Err(AgyFailure.State("another session operation is in progress"))
        try {
            return call()
        } finally {
            gate.unlock()
        }
    }
    private val events = LinkedBlockingQueue<Event>(config.maxQueuedEvents)

    /**
     * The one turn: whether it is running, being stopped, or stuck.
     *
     * [Phase.PROMPTING] (the client's own phase) says a request is outstanding; this machine says
     * what the **turn** is doing once that request stops being awaited honestly — a timed-out turn
     * is still running, and a cancelled one is only over when the agent says so.
     */
    private val turn = AgyTurnMachine()


    // ---- the public seam ------------------------------------------------------

    /**
     * `initialize`, and a version check: an agent that answers a version other than 1 is not
     * guessed at. A `-32000 Authentication required` here or at the next call is reported as
     * [AgyFailure.Rejected]; logging in is the person's business in their own terminal, never this
     * client's.
     */
    fun start(): AgyCall<AgyAgentInfo> {
        if (phase != Phase.NEW) return AgyCall.Err(AgyFailure.State("start() in phase $phase"))
        phase = Phase.INITIALIZED
        ensureThreads()
        val reply = request({ id -> AcpMessages.initialize(id, config.clientName, config.clientVersion) }, config.startTimeoutMs)
        val failure = reply.failure
        if (failure != null) {
            if (phase != Phase.DEAD) phase = Phase.NEW
            return AgyCall.Err(failure)
        }
        val result = reply.result ?: return protocolFailure("initialize returned no result object")
        val info = AcpMessages.readInitialize(result)
            ?: return protocolFailure("initialize returned no protocolVersion")
        if (info.protocolVersion != AcpMessages.PROTOCOL_VERSION) {
            return protocolFailure("the agent speaks ACP ${info.protocolVersion}, not ${AcpMessages.PROTOCOL_VERSION}")
        }
        loadSessionAdvertised = info.loadSession
        return AgyCall.Ok(info)
    }

    fun newSession(cwd: String): AgyCall<String> = sessionCall {
        if (cwd.isBlank()) return AgyCall.Err(AgyFailure.State("a session needs a cwd"))
        val refusal = sessionOpenRefusal()
        if (refusal != null) return AgyCall.Err(refusal)
        val reply = request({ id -> AcpMessages.newSession(id, cwd) }, config.sessionTimeoutMs)
        val failure = reply.failure
        if (failure != null) return AgyCall.Err(failure)
        val result = reply.result ?: return protocolFailure("session/new returned no result object")
        val opened = result.optString("sessionId", "").takeIf { it.isNotEmpty() }
            ?: return protocolFailure("session/new returned no sessionId")
        openSession(opened)
        // Only the answer just received defines this session's selectors. A null list means the
        // agent sent no `configOptions` at all, which the page must report as "nothing selectable"
        // instead of showing a picker built from somewhere else.
        configOptions = AcpMessages.readConfigOptions(result) ?: emptyList()
        return AgyCall.Ok(opened)
    }

    /**
     * `session/load`, and only when the agent's own `initialize` answer said `loadSession: true`.
     *
     * Without that claim the call is refused with [AgyFailure.State] and **nothing is written** —
     * the method is not probed hopefully, and this build never resumes on its own. Resuming is not
     * a turn: no prompt follows it, here or anywhere else.
     */
    fun resumeSession(sessionId: String, cwd: String = "."): AgyCall<AgyLoadedSession> = sessionCall {
        if (!loadSessionAdvertised) {
            return AgyCall.Err(AgyFailure.State("the agent did not advertise session/load; it is not attempted"))
        }
        if (sessionId.isBlank()) return AgyCall.Err(AgyFailure.State("a session id is required"))
        if (cwd.isBlank()) return AgyCall.Err(AgyFailure.State("a session needs a cwd"))
        val refusal = sessionOpenRefusal()
        if (refusal != null) return AgyCall.Err(refusal)
        // ACP replays the whole conversation as `session/update` notifications *before* it answers
        // `session/load`. They are buffered against this load — keyed by the session id it names —
        // instead of being delivered as live turns, because at this moment this client still owns
        // the previous session (or none), and a replay delivered as live would either be dropped by
        // the session filter or land on the wrong conversation.
        val replay = LoadReplay(sessionId)
        synchronized(loadLock) { loadInFlight = replay }
        val stamp = generation
        val reply = request({ id -> AcpMessages.loadSession(id, sessionId, cwd) }, config.sessionTimeoutMs)
        // The replay was written before the answer, so everything the reader has already queued is
        // history that belongs to this load. Waiting for the fence puts it in the buffer first.
        awaitDelivered()
        val failure = reply.failure
        if (failure != null) {
            synchronized(loadLock) { if (loadInFlight === replay) loadInFlight = null }
            return AgyCall.Err(failure)
        }
        // One atomic step: stop capturing and adopt the session. Deliveries that arrive after this
        // are for the session the client now owns, so they are delivered as live updates instead of
        // being lost in the gap between the answer and the adoption.
        var changed = false
        val buffered = synchronized(loadLock) {
            if (loadInFlight === replay) loadInFlight = null
            // Another session was adopted while this answer was in flight: the replay describes a
            // conversation nobody is looking at any more, so it is dropped rather than applied.
            if (generation != stamp) {
                changed = true
            } else {
                openSession(sessionId)
                // The answer to `session/load` carries the resumed session's own current values, so
                // a reattach shows that session's model rather than whatever the page had before.
                configOptions = AcpMessages.readConfigOptions(reply.result) ?: emptyList()
            }
            replay.toReplay()
        }
        if (changed) {
            return AgyCall.Err(AgyFailure.State("the session changed while it was being loaded"))
        }
        return AgyCall.Ok(AgyLoadedSession(sessionId, buffered))
    }

    /**
     * One turn, one prompt.
     *
     * [text] is what the person typed and sent in the foreground; this method has no other source
     * of text and never calls itself. Blocks until the agent answers with a `stopReason`, so call
     * it from a worker thread. Nothing is retried: a failure is returned and the turn is over —
     * except a **timeout**, which closes the wait, not the turn: see [turn].
     */
    fun sendPrompt(
        text: String,
        images: List<JSONObject> = emptyList(),
        expectedSession: String? = null,
    ): AgyCall<AgyTurn> = sessionCall {
        val content = ArrayList<JSONObject>()
        if (text.isNotBlank()) content.add(AcpMessages.textBlock(text))
        // Image blocks are built by the caller (see `AgyImageContent`): nothing is invented here.
        content.addAll(images)
        if (content.isEmpty()) {
            return AgyCall.Err(AgyFailure.State("an empty prompt is not a turn and is not sent"))
        }
        val open = sessionId
        if (phase == Phase.DEAD) return AgyCall.Err(AgyFailure.Transport(closedDetail()))
        if (phase != Phase.READY || open == null) {
            return AgyCall.Err(AgyFailure.State("no session is ready for a turn (phase $phase)"))
        }
        if (expectedSession != null && expectedSession != open) {
            return AgyCall.Err(AgyFailure.State("the session changed before the prompt was sent"))
        }
        phase = Phase.PROMPTING
        val startedTurn = turn.begin()
        report { listener.onTurnStarted(startedTurn) }
        val reply = request({ id -> AcpMessages.prompt(id, open, content) }, config.turnTimeoutMs, turnRequest = true)
        val failure = reply.failure
        if (failure != null) {
            if (failure == AgyFailure.Timeout) {
                // The window closed, not the turn: the agent may still be generating, and a second
                // prompt now would be two turns on one session. Ask for the stop once, on the
                // protocol, and keep the turn open until its answer (or the acknowledgement
                // window) settles it. Nothing is killed and nothing is re-sent.
                cancelTurn()
                return AgyCall.Err(failure)
            }
            // A rejected or transport-failed prompt is over: nothing is running any more.
            settleTurn(null)
            return AgyCall.Err(failure)
        }
        val result = reply.result
        if (result == null) {
            val broken = protocolFailure("session/prompt returned no result object")
            settleTurn(null)
            return broken
        }
        val stopReason = result.optString("stopReason", "").takeIf { it.isNotEmpty() }
        if (stopReason == null) {
            val broken = protocolFailure("session/prompt returned no stopReason")
            settleTurn(null)
            return broken
        }
        settleTurn(stopReason)
        return AgyCall.Ok(AgyTurn(stopReason))
    }

    /**
     * Stops the running turn with `session/cancel`.
     *
     * True when a turn is (or already is being) stopped. One turn gets **one** cancel on the wire:
     * the person's stop and the client's own timeout-stop cannot both write one. False means there
     * is no running turn — nothing is left to stop, and nothing is written.
     */
    fun cancelTurn(): Boolean {
        val open = sessionId ?: return false
        if (phase == Phase.DEAD) return false
        when (turn.phase) {
            // Already on the wire (or the agent is ignoring it): the same instruction is not sent
            // twice, and the caller still hears that a stop is in effect.
            AgyTurnMachine.Phase.CANCELLING, AgyTurnMachine.Phase.STUCK -> return true
            AgyTurnMachine.Phase.IDLE -> return false
            AgyTurnMachine.Phase.PROMPTING -> Unit
        }
        // Claim the stop before writing it: whoever wins this call is the one that writes.
        if (!turn.cancelSent(System.currentTimeMillis(), config.cancelAckTimeoutMs)) return true
        armCancelAck(turn.turnId)
        return send(AcpMessages.cancel(open))
    }

    /**
     * Ends the one turn on this side, once.
     *
     * Called from four places that all mean the same thing — the prompt answered, the prompt was
     * refused, a late answer finally arrived, the child died — so no caller has to know which one
     * it is. Settling delivers nothing: the turn's content went out as updates, and a late answer
     * has no content anybody is watching.
     */
    private fun settleTurn(stopReason: String?) {
        val id = turn.settle() ?: return
        if (phase == Phase.PROMPTING) phase = Phase.READY
        report { listener.onTurnSettled(id, stopReason) }
    }

    /**
     * Watches the acknowledgement window of one cancel. Fires at most once per turn, and does
     * nothing when the turn settled first — the timer is not cancelled, it is simply stale.
     */
    private fun armCancelAck(id: Long) {
        runCatching {
            schedulerOrCreate().schedule(
                {
                    if (turn.turnId == id && turn.escalate(System.currentTimeMillis())) {
                        report { listener.onTurnStuck(id) }
                    }
                },
                config.cancelAckTimeoutMs,
                TimeUnit.MILLISECONDS,
            )
        }
    }

    /** Sets a supported, advertised selector. Only models may change during a turn. */
    fun setConfigOption(
        configId: String,
        value: String,
        expectedSession: String? = null,
    ): AgyCall<List<AgyConfigOption>> = sessionCall(exclusive = configId == "mode") {
        if (phase == Phase.DEAD) return AgyCall.Err(AgyFailure.Transport(closedDetail()))
        val open = sessionId
        if (phase == Phase.NEW || open == null) {
            return AgyCall.Err(AgyFailure.State("no session is open (phase $phase)"))
        }
        val option = configOptions.firstOrNull { it.id == configId }
            ?: return AgyCall.Err(AgyFailure.State("the session did not advertise option $configId"))
        val isMode = configId == "mode"
        if (isMode) {
            if (expectedSession != open || phase != Phase.READY ||
                turn.phase != AgyTurnMachine.Phase.IDLE || pendingPermissions.isNotEmpty()
            ) return AgyCall.Err(AgyFailure.State("execution mode requires the current idle session without pending approvals"))
            val current = option.currentValue
            if (option.category != "mode" || value !in executionModes ||
                current == null || current !in executionModes || option.valueOf(current) == null
            ) return AgyCall.Err(AgyFailure.State("unsupported execution mode"))
        } else if (option.id != "model" || (option.category != "model" && option.category != null)) {
            return AgyCall.Err(AgyFailure.State("unsupported configuration selector"))
        }
        if (expectedSession != null && expectedSession != open) {
            return AgyCall.Err(AgyFailure.State("the session changed before the selection was sent"))
        }
        if (option.valueOf(value) == null) {
            return AgyCall.Err(AgyFailure.State("the session did not advertise value $value for $configId"))
        }
        val stamp = generation
        val reply = request(
            { id -> AcpMessages.setConfigOption(id, open, configId, value) },
            config.sessionTimeoutMs,
            guard = if (isMode) ({
                phase == Phase.READY && generation == stamp && pendingPermissions.isEmpty() &&
                    configOptions.any { it === option }
            }) else null,
        )
        val failure = reply.failure
        if (failure != null) return AgyCall.Err(failure)
        // A `session/new` / `session/load` may have replaced the session while this answer was in
        // flight. That answer then describes a session nobody is looking at, so it is dropped
        // instead of overwriting the new session's catalog.
        if (generation != stamp) {
            return AgyCall.Err(AgyFailure.State("the session changed while the change was in flight"))
        }
        val result = reply.result
            ?: return AgyCall.Err(AgyFailure.Protocol("session/set_config_option returned no result object"))
        // The spec makes the answer the complete state, so it replaces the catalog wholesale: a
        // dependent option (a reasoning level that disappears with a model) is never left stale.
        val updated = AcpMessages.readConfigOptions(result)
            ?: return AgyCall.Err(AgyFailure.Protocol("session/set_config_option returned no configOptions"))
        if (isMode && updated.none {
            it.id == "mode" && it.category == "mode" && it.currentValue == value && it.valueOf(value) != null
        }) {
            return AgyCall.Err(AgyFailure.Protocol("session/set_config_option did not confirm the requested mode"))
        }
        configOptions = updated
        return AgyCall.Ok(updated)
    }

    /**
     * The person's answer, and the only path to one.
     *
     * `optionId` must be an option of this request's [AgyPermissionRequest.options] — one-shot only,
     * so `allow_always` / `reject_always` can never be selected even if the agent offered them.
     * `null` means the sheet was dismissed: the agent is told `cancelled`. A stale request
     * ([generation] no longer current, or already answered) is refused with a code and nothing is
     * written.
     */
    fun answerPermission(requestId: String, optionId: String?, generation: Long): AgyPermissionReply {
        AgyAcpPolicy.answerReason(requestId, generation, this.generation)?.let {
            return AgyPermissionReply.Refused(it)
        }
        val permission = pendingPermissions.remove(requestId)
            ?: return AgyPermissionReply.Refused(AgyAcpCodes.PERMISSION_STALE)
        if (optionId == null) {
            send(AcpMessages.permissionCancelled(permission.recordId))
            return AgyPermissionReply.Rejected
        }
        val choice = permission.prompt.options.firstOrNull { it.optionId == optionId }
        val refusal = AgyAcpPolicy.optionRefusal(choice?.kind ?: permission.prompt.durable[optionId])
        if (refusal != null) {
            // Fail closed: the agent must not keep waiting on a choice this client will not make.
            send(AcpMessages.permissionCancelled(permission.recordId))
            return AgyPermissionReply.Refused(refusal)
        }
        send(AcpMessages.permissionSelected(permission.recordId, optionId))
        return AgyPermissionReply.Selected
    }

    /**
     * Ends this client: no message is written, the child is reaped, nothing is left to answer.
     * Closing is process-level on purpose — `session/close` is not sent, because this build cannot
     * confirm the stock agent accepts it.
     */
    fun close() {
        if (!dead.compareAndSet(false, true)) return
        lastFault = AgyFault(AgyFaultKind.DISCONNECTED, "closed by the app")
        phase = Phase.DEAD
        pendingPermissions.clear()
        failPending("closed by the app")
        synchronized(writeLock) { runCatching { writer.close() } }
        scheduler?.shutdownNow()
        runCatching { process.destroy() }
        readerThread?.interrupt()
        dispatchThread?.interrupt()
        stderrThread?.interrupt()
    }

    // ---- phases and sessions --------------------------------------------------

    private fun sessionOpenRefusal(): AgyFailure? {
        if (phase == Phase.NEW) return AgyFailure.State("the client is not initialized")
        if (phase == Phase.DEAD) return AgyFailure.Transport(closedDetail())
        // A turn belongs to the session that started it: replacing the session under a running
        // turn would leave that turn's updates with nowhere to go, so it is refused instead. A
        // timed-out turn still counts as running until it is cancelled.
        if (phase == Phase.PROMPTING) {
            return AgyFailure.State("a turn is running; the session cannot be replaced")
        }
        // A second `session/new` or `session/load` on the same connection replaces the session
        // rather than being refused: ACP allows several sessions per connection, and
        // [openSession] stamps the new one with a higher generation, so an answer minted for the
        // previous one can never apply to it.
        if (phase != Phase.INITIALIZED && phase != Phase.READY) {
            return AgyFailure.State("a session cannot be opened in phase $phase")
        }
        return null
    }

    /**
     * Adopts [id] as the live session.
     *
     * Only ever called after the agent answered the RPC, so a failed `new`/`load` leaves the
     * previous session — its id, its generation and its pending permissions — exactly as it was.
     */
    private fun openSession(id: String) {
        if (sessionId != null) {
            // The previous session cannot be answered any more: tell the agent each prompt is
            // cancelled, then forget them, so no answer for the old one reaches the new one.
            cancelAllPermissions()
            pendingPermissions.clear()
        }
        sessionId = id
        generation += 1
        // A new session's catalog is its own: the previous session's choices are not carried over,
        // and the caller adopts the new list from the answer it just received.
        configOptions = emptyList()
        phase = Phase.READY
    }

    /**
     * Waits (bounded) until every update the reader queued **before** this call has been delivered.
     *
     * Best effort by design: a dead or slow consumer must not hang a call, and the replay is already
     * as complete as the queue allowed. Nothing is retried or reordered.
     */
    private fun awaitDelivered(timeoutMs: Long = 2_000) {
        val fence = CompletableFuture<Boolean>()
        if (!offer(Event.Barrier(fence))) return
        runCatching { fence.get(timeoutMs, TimeUnit.MILLISECONDS) }
    }

    private fun closedDetail(): String = lastFault?.detail ?: "the agent connection is closed"

    private fun protocolFailure(detail: String): AgyCall.Err {
        terminate(AgyFault(AgyFaultKind.PROTOCOL, detail))
        return AgyCall.Err(AgyFailure.Protocol(detail))
    }

    // ---- requests -------------------------------------------------------------

    private fun request(
        build: (Long) -> String,
        timeoutMs: Long,
        turnRequest: Boolean = false,
        guard: (() -> Boolean)? = null,
    ): Reply {
        val id = nextId.incrementAndGet()
        val future = CompletableFuture<AcpRecord.Response>()
        pending[id] = future
        val sent = synchronized(writeLock) {
            if (guard != null && !guard()) {
                pending.remove(id)
                return Reply.err(AgyFailure.State("the mode selection is no longer current"))
            }
            send(build(id))
        }
        if (!sent) {
            pending.remove(id)
            return Reply.err(AgyFailure.Transport(closedDetail()))
        }
        val response = try {
            future.get(timeoutMs, TimeUnit.MILLISECONDS)
        } catch (_: TimeoutException) {
            pending.remove(id)
            // A turn's request is still owed one answer: the agent may answer it later, and that
            // answer is what ends the turn. It is never delivered as a result — the caller was
            // told "timeout" and does not retry.
            if (turnRequest) turn.noteTimeout(id)
            return Reply.err(AgyFailure.Timeout)
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
            pending.remove(id)
            return Reply.err(AgyFailure.Transport("interrupted while waiting for the agent"))
        } catch (error: ExecutionException) {
            pending.remove(id)
            return Reply.err(AgyFailure.Transport(error.cause?.message ?: "the agent connection closed"))
        }
        val rpcError = response.error
        if (rpcError != null) return Reply.err(AgyFailure.Rejected(rpcError.code, rpcError.message))
        val result = response.result
            ?: return Reply.err(AgyFailure.Protocol("a response carried neither result nor error"))
        return Reply.ok(result)
    }

    private fun send(record: String): Boolean {
        synchronized(writeLock) {
            if (dead.get()) return false
            return try {
                writer.write(record)
                writer.write("\n")
                writer.flush()
                true
            } catch (error: IOException) {
                terminate(AgyFault(AgyFaultKind.DISCONNECTED, "writing to the agent failed: ${error.javaClass.simpleName}"))
                false
            }
        }
    }

    // ---- the child's own words --------------------------------------------------

    /**
     * Reads stderr with a **fixed** buffer and a fixed amount of retained text per line.
     *
     * `BufferedReader.readLine()` allocates the whole line before anything can truncate it, so one
     * runaway line from the child could allocate without limit. Here the bytes are scanned in
     * 4 KiB chunks, only the first [maxStderrLineChars] characters of a line are kept, and the rest
     * of that line is dropped as it arrives. What is retained is bounded by
     * [stderrLimit] × [maxStderrLineChars]; everything else is only counted in [stderrSeen].
     *
     * Bytes are widened one-to-one for classification (UTF-8 leaves ASCII unchanged), so the fixed
     * layer vocabulary still matches without a decoder buffering a partial character.
     */
    private fun drainStderr() {
        val stream = process.errorStream
        val buffer = ByteArray(4096)
        val line = StringBuilder(64)
        var overlong = false
        try {
            while (true) {
                val read = stream.read(buffer)
                if (read < 0) break
                for (index in 0 until read) {
                    val char = (buffer[index].toInt() and 0xFF).toChar()
                    if (char == '\n' || char == '\r') {
                        recordStderrLine(line)
                        line.setLength(0)
                        overlong = false
                        continue
                    }
                    if (overlong) continue
                    if (line.length >= maxStderrLineChars) {
                        overlong = true
                        continue
                    }
                    line.append(char)
                }
            }
            // A last line without a newline is still the child's last word.
            recordStderrLine(line)
        } catch (_: IOException) {
            // The child closed its stderr: the tail already recorded why, if it said anything.
        } catch (_: Exception) {
            // A pipe closed under shutdown is not a failure of this reader.
        }
    }

    private fun recordStderrLine(line: StringBuilder) {
        if (line.isEmpty()) return
        stderrSeen += 1
        synchronized(stderrLock) {
            if (stderrLines.size >= stderrLimit) stderrLines.removeFirst()
            stderrLines.addLast(line.toString())
        }
    }

    // ---- the reader -----------------------------------------------------------

    private fun ensureThreads() {
        if (!threadsStarted.compareAndSet(false, true)) return
        if (stderrThread == null) {
            val stderr = Thread(Runnable { drainStderr() }, "agy-acp-stderr").apply { isDaemon = true }
            stderrThread = stderr
            stderr.start()
        }
        val reader = Thread(Runnable { readLoop() }, "agy-acp-reader").apply { isDaemon = true }
        readerThread = reader
        reader.start()
        val dispatch = Thread(Runnable { dispatchLoop() }, "agy-acp-dispatch").apply { isDaemon = true }
        dispatchThread = dispatch
        dispatch.start()
    }

    private fun readLoop() {
        val reader = BufferedReader(InputStreamReader(process.inputStream, Charsets.UTF_8))
        try {
            while (!dead.get()) {
                when (val read = readRecord(reader)) {
                    RecordRead.End -> {
                        terminate(AgyFault(AgyFaultKind.DISCONNECTED, "the agent closed its output"))
                        return
                    }
                    RecordRead.TooLong -> {
                        terminate(AgyFault(AgyFaultKind.PROTOCOL, "a record above ${config.maxRecordChars} chars"))
                        return
                    }
                    is RecordRead.Line -> {
                        val line = read.text.trimEnd('\r')
                        if (line.isNotBlank()) accept(line)
                    }
                }
            }
        } catch (error: IOException) {
            terminate(AgyFault(AgyFaultKind.DISCONNECTED, "reading from the agent failed: ${error.javaClass.simpleName}"))
        } catch (error: Exception) {
            terminate(AgyFault(AgyFaultKind.PROTOCOL, "reading from the agent failed: ${error.javaClass.simpleName}"))
        } finally {
            runCatching { reader.close() }
        }
    }

    private fun readRecord(reader: BufferedReader): RecordRead {
        val builder = StringBuilder()
        while (true) {
            val code = reader.read()
            if (code < 0) return RecordRead.End
            if (code == '\n'.code) return RecordRead.Line(builder.toString())
            if (builder.length >= config.maxRecordChars) return RecordRead.TooLong
            builder.append(code.toChar())
        }
    }

    private fun accept(line: String) {
        when (val record = AcpCodec.parse(line)) {
            is AcpRecord.Response -> {
                val key = (record.id as? AcpId.Num)?.value ?: return
                // The turn's own answer arriving after this side stopped waiting for it: it proves
                // the agent finished, so it settles that turn. It is content for nobody — the turn
                // it belonged to is over as far as any page is concerned — and nothing re-sends it.
                if (turn.claimOutstanding(key)) {
                    val stopReason = record.result?.optString("stopReason", "")?.takeIf { it.isNotEmpty() }
                    settleTurn(stopReason)
                    return
                }
                // A response to something already timed out or cancelled is dropped: nothing retries.
                pending.remove(key)?.complete(record)
            }
            is AcpRecord.Request -> offer(Event.Request(record))
            is AcpRecord.Notification -> if (record.method == AcpMessages.METHOD_UPDATE) {
                offer(Event.Update(record.params))
            }
            is AcpRecord.Invalid -> terminate(AgyFault(AgyFaultKind.PROTOCOL, record.detail))
        }
    }

    /** Queues one event for the dispatcher. False when it could not be queued (dead or full). */
    private fun offer(event: Event): Boolean {
        if (dead.get()) return false
        if (!events.offer(event)) {
            terminate(AgyFault(AgyFaultKind.BACKLOG, "the client queue is full at ${config.maxQueuedEvents} events"))
            return false
        }
        return true
    }

    // ---- the dispatcher -------------------------------------------------------

    private fun dispatchLoop() {
        while (!dead.get()) {
            val event = try {
                events.poll(200, TimeUnit.MILLISECONDS)
            } catch (_: InterruptedException) {
                return
            }
            when (event) {
                null -> continue
                is Event.Update -> deliver(event.params)
                is Event.Request -> serve(event.record)
                is Event.Barrier -> event.passed.complete(true)
            }
        }
    }

    private fun deliver(params: JSONObject?) {
        val update = AcpMessages.parseUpdate(params) ?: return
        val from = AcpMessages.sessionIdOf(params)
        var target: String? = null
        var stamp = 0L
        synchronized(loadLock) {
            val replay = loadInFlight
            if (replay != null && (from == null || from == replay.sessionId)) {
                // A `session/load` is replaying this conversation: its history belongs to the load's
                // answer, not to a live turn on a session this client has not adopted yet.
                replay.offer(update)
            } else {
                val open = sessionId
                // An update for a session this client no longer owns is not shown in the current one.
                if (open != null && (from == null || from == open)) {
                    target = open
                    stamp = generation
                }
            }
        }
        val open = target ?: return
        // The agent's own change is the same truth as its answer to a set: adopt it, so a later
        // set is validated against what the session actually offers now.
        if (update is AgyUpdate.ConfigOptions) configOptions = update.options
        report { listener.onUpdate(update, open, stamp) }
    }

    private fun serve(record: AcpRecord.Request) {
        if (record.method != AcpMessages.METHOD_REQUEST_PERMISSION) {
            // Never a service: this client has no fs and no terminal to lend.
            send(AcpMessages.methodNotFound(record.id, record.method))
            report { listener.onUnsupportedRequest(record.method) }
            return
        }
        servePermission(record)
    }

    private fun servePermission(record: AcpRecord.Request) {
        val prompt = AcpMessages.parsePermission(record.params)
        val open = sessionId
        // A `session/load` never asks a person anything: while a load transaction is open, a
        // permission request is cancelled here and counted, so no sheet can appear over a
        // conversation that is still being rebuilt.
        val loading = synchronized(loadLock) {
            loadInFlight?.let {
                it.permissionsCancelled += 1
                true
            } ?: false
        }
        if (loading) {
            send(AcpMessages.permissionCancelled(record.id))
            return
        }
        if (prompt == null || open == null || (prompt.sessionId != null && prompt.sessionId != open)) {
            send(AcpMessages.permissionCancelled(record.id))
            return
        }
        val stamp = generation
        val requestId = "perm-$stamp-${permissionTokens.incrementAndGet()}"
        val request = AgyPermissionRequest(
            requestId = requestId,
            sessionId = open,
            generation = stamp,
            toolCallId = prompt.toolCallId,
            title = prompt.title,
            kind = prompt.kind,
            options = prompt.options,
            durableOptions = prompt.durable.size,
        )
        synchronized(writeLock) {
            pendingPermissions[requestId] = PendingPermission(requestId, record.id, prompt, stamp)
        }
        schedulerOrCreate().schedule(
            Runnable { expirePermission(requestId) },
            config.permissionTimeoutMs,
            TimeUnit.MILLISECONDS,
        )
        // A listener that fails is not allowed to leave the agent waiting: cancel immediately.
        if (!report { listener.onPermissionRequest(request) }) expirePermission(requestId)
    }

    private fun expirePermission(requestId: String) {
        val permission = pendingPermissions.remove(requestId) ?: return
        send(AcpMessages.permissionCancelled(permission.recordId))
        report { listener.onPermissionExpired(requestId) }
    }

    private fun schedulerOrCreate(): ScheduledExecutorService {
        synchronized(schedulerLock) {
            scheduler?.let { return it }
            val created = Executors.newSingleThreadScheduledExecutor { runnable ->
                Thread(runnable, "agy-acp-permission").apply { isDaemon = true }
            }
            scheduler = created
            return created
        }
    }

    private inline fun report(block: () -> Unit): Boolean = try {
        block()
        true
    } catch (_: Exception) {
        false
    }

    // ---- terminal faults ------------------------------------------------------

    private fun terminate(fault: AgyFault) {
        if (!dead.compareAndSet(false, true)) return
        lastFault = fault
        phase = Phase.DEAD
        cancelAllPermissions()
        failPending(fault.detail)
        synchronized(writeLock) { runCatching { writer.close() } }
        scheduler?.shutdownNow()
        report { listener.onFault(fault) }
        runCatching { process.destroy() }
        readerThread?.interrupt()
        dispatchThread?.interrupt()
        stderrThread?.interrupt()
    }

    private fun cancelAllPermissions() {
        if (pendingPermissions.isEmpty()) return
        synchronized(writeLock) {
            for ((requestId, permission) in pendingPermissions) {
                if (pendingPermissions.remove(requestId) != null) {
                    runCatching {
                        writer.write(AcpMessages.permissionCancelled(permission.recordId))
                        writer.write("\n")
                        writer.flush()
                    }
                }
            }
        }
    }

    private fun failPending(detail: String) {
        if (pending.isEmpty()) return
        for ((_, future) in pending) future.completeExceptionally(TransportClosed(detail))
        pending.clear()
    }
}

/** How much of the bounded replay budget one update costs. Content-free for tool calls. */
private fun replayCharCost(update: AgyUpdate): Int = when (update) {
    is AgyUpdate.Text -> update.text.length
    is AgyUpdate.Plan -> update.entries.sumOf { it.length }
    else -> 1
}
