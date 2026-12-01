package io.github.ccch1mneyyy.dsh_app.pi.lifecycle

import org.json.JSONObject

/**
 * The one delegation path's wire: a master's tool server asks **the app** to delegate.
 *
 * There is exactly one spawner for a delegated child — the app — so a child always has an identity
 * record, is visible to the per-direction delegation gate and to the turn counter, is exempted from
 * the engine's cleanup by the same rule as the host, and is stopped by the same code. The tool server
 * never spawns anything itself; it forwards one request over a local socket and returns the app's
 * answer.
 *
 * Requests and answers are one JSON object per LF-terminated line, in both directions:
 *
 * ```
 * {"op":"ping","direction":"dsh","token":"…"}     -> {"ok":true,"direction":…,"policy":…,"tool":…,"uid":…,"pid":…,"turn":…}
 * {"op":"delegate","direction":"dsh","token":"…","turn":"…","prompt":"…","timeoutMs":…}
 *                                                 -> {"ok":true,"text":"…"} | {"ok":false,"error":"code"}
 * {"op":"cancel","direction":"dsh","token":"…","turn":"…"} -> {"ok":true,"cancelled":true|false}
 * ```
 *
 * **`direction` is mandatory and whitelisted** ([EngineMode.DSH] or [EngineMode.PI]). It names the
 * master whose chat is calling, which is what selects the child, the tool name, the turn slot and the
 * capability token. A request without it, or with anything else, is refused before a token is even
 * looked at: a tool server that does not say which side it speaks for has no direction to delegate
 * in, and guessing would be the one thing this channel must never do.
 *
 * Every request carries the random per-boot **capability token** published for its own direction in
 * the endpoint file (0600). The socket also checks the peer uid, so another app on the phone cannot
 * reach it; the token is what stops *another guest process of the same uid* (a skill script, a
 * terminal, the phone relay) from spending a delegation it was never given — and the per-direction
 * pairing is what stops the Pi-side tool from spending the DSH side's capability.
 *
 * The protocol is deliberately tiny and pure: the socket transport is the caller's, so both halves
 * are testable without Android, and a refusal is a code rather than a sentence the tool would have
 * to parse.
 */
object DelegateProtocol {
    const val OP_PING = "ping"
    const val OP_DELEGATE = "delegate"
    const val OP_CANCEL = "cancel"

    /** Largest request accepted from the tool server, in bytes. */
    const val MAX_REQUEST_BYTES = 320 * 1024

    data class Request(
        val op: String,
        /** The master's side. Never null: a request without one does not parse. */
        val direction: EngineMode,
        val token: String?,
        val turn: String?,
        val prompt: String?,
        val timeoutMs: Long,
    )

    /** null for anything that is not a well-formed request — including a missing/illegal direction. */
    fun parse(line: String): Request? {
        val json = try {
            JSONObject(line)
        } catch (_: Exception) {
            return null
        }
        val op = json.optString("op").takeIf { it.isNotEmpty() } ?: return null
        if (op != OP_PING && op != OP_DELEGATE && op != OP_CANCEL) return null
        val direction = EngineMode.parse(json.optString("direction")) ?: return null
        val timeout = json.optLong("timeoutMs", 0L).takeIf { it > 0L } ?: 0L
        return Request(
            op = op,
            direction = direction,
            token = json.optString("token").takeIf { it.isNotEmpty() },
            turn = json.optString("turn").takeIf { it.isNotEmpty() },
            prompt = json.optString("prompt").takeIf { it.isNotEmpty() },
            timeoutMs = timeout,
        )
    }

    const val BAD_REQUEST = "delegate_bad_request"
    const val UNAUTHORIZED = "delegate_unauthorized"
    const val TURN_REQUIRED = "delegate_turn_required"
    const val TURN_BUSY = "delegate_turn_busy"
    const val CANCELLED = "delegate_cancelled"
    const val MASTER_UNVERIFIED = "delegate_master_unverified"
    const val ANSWER_TOO_LONG = "delegate_answer_too_long"

    /**
     * The ping carries direction/uid/pid/turn so the tool can refuse a stale endpoint, a mismatched
     * direction or a closed turn.
     */
    fun pingAnswer(
        tool: String?,
        direction: EngineMode,
        policy: String,
        uid: Int,
        pid: Int,
        turn: String?,
    ): String = JSONObject().apply {
        put("ok", true)
        put("direction", direction.wire)
        put("policy", policy)
        put("uid", uid)
        put("pid", pid)
        if (tool != null) put("tool", tool)
        if (turn != null) put("turn", turn)
    }.toString()

    fun cancelAnswer(cancelled: Boolean): String = JSONObject().apply {
        put("ok", true)
        put("cancelled", cancelled)
    }.toString()

    fun answer(ok: Boolean, text: String?, error: String?): String = JSONObject().apply {
        put("ok", ok)
        if (text != null) put("text", text)
        if (error != null) put("error", error)
    }.toString()

    /** What a connection does with a parsed request; implemented by the app, faked in tests. */
    interface Handler {
        /** True when this request may use the channel: the token matches **its own** direction. */
        fun authorize(token: String?, direction: EngineMode): Boolean

        /** The app's own uid/pid, echoed in the ping so a stale endpoint is detectable. */
        fun identity(): Pair<Int, Int>

        /**
         * The turn a delegation belongs to when the request does not name one (the ping), or null when
         * that master has no open turn.
         */
        fun openTurn(direction: EngineMode): String?

        /**
         * True when [turn] is an open turn of [direction]. Asked **per request**, because a chat may
         * have more than one turn open and the request names the one it belongs to.
         */
        fun isTurnOpen(direction: EngineMode, turn: String?): Boolean

        /** Stops the delegation bound to [turn] in [direction]; true when something was stopped. */
        fun cancel(direction: EngineMode, turn: String?): Boolean

        /** The tool name this app would answer for [direction] right now, or null when none exists. */
        fun tool(direction: EngineMode): String?

        /** One delegation in [direction], for [turn]. Blocking; called on a connection thread. */
        fun delegate(direction: EngineMode, turn: String, prompt: String, timeoutMs: Long): Pair<Boolean, String>
    }

    /** Handles one line and returns the line to write back (never null: a request always answers). */
    fun handle(line: String, handler: Handler): String {
        if (line.toByteArray(Charsets.UTF_8).size > MAX_REQUEST_BYTES) return answer(false, null, "delegate_request_too_long")
        val request = parse(line) ?: return answer(false, null, BAD_REQUEST)
        // Authorization is per direction: the Pi-side tool cannot spend the DSH side's capability.
        if (!handler.authorize(request.token, request.direction)) return answer(false, null, UNAUTHORIZED)
        val (uid, pid) = handler.identity()
        return when (request.op) {
            OP_PING -> pingAnswer(
                handler.tool(request.direction),
                request.direction,
                "cooperative",
                uid,
                pid,
                handler.openTurn(request.direction),
            )
            OP_CANCEL -> cancelAnswer(handler.cancel(request.direction, request.turn))
            else -> {
                val engine = request.direction
                if (!DelegationTurns.valid(request.turn)) return answer(false, null, TURN_REQUIRED)
                // The request's **own** turn, checked against that direction's open turns. Comparing
                // it with "the newest open turn" refused a delegation that named an older turn of the
                // same chat, which is a real state: a chat can have two turns open.
                if (!handler.isTurnOpen(engine, request.turn)) return answer(false, null, TURN_REQUIRED)
                val prompt = request.prompt ?: return answer(false, null, "delegate_prompt_missing")
                DelegationBudget.promptRefusal(prompt.toByteArray(Charsets.UTF_8).size)?.let {
                    return answer(false, null, it)
                }
                val timeout = DelegationBudget.clamp(request.timeoutMs)
                val (ok, value) = handler.delegate(engine, request.turn!!, prompt, timeout)
                if (!ok) return answer(false, null, value)
                if (!DelegationBudget.answerFits(value.toByteArray(Charsets.UTF_8).size)) {
                    return answer(false, null, ANSWER_TOO_LONG)
                }
                answer(true, value, null)
            }
        }
    }

    /** Kept for callers that predate [DelegationBudget]; it is clamped by the budget anyway. */
    const val DEFAULT_TIMEOUT_MS = DelegationBudget.MAX_DELEGATION_MS
}
