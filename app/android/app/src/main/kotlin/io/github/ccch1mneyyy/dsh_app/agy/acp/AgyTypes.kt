package io.github.ccch1mneyyy.dsh_app.agy.acp

/**
 * The typed values the agy ACP client hands to its caller.
 *
 * Nothing here mirrors the wire byte for byte: a `session/update` payload is reduced to the few
 * shapes the native chat renders, and a broken record becomes one of [AgyFailure] with a safe,
 * generic detail. Raw records never leave the client — there is no logging anywhere in this
 * package — so a tool argument, a file path or a piece of a prompt cannot reach a log line or a
 * Flutter event by accident.
 */
sealed class AgyCall<out T> {
    data class Ok<T>(val value: T) : AgyCall<T>()
    data class Err(val failure: AgyFailure) : AgyCall<Nothing>()
}

/** Why a call did not produce a value. Each maps onto one `AgyAcpCodes` constant at the host. */
sealed class AgyFailure {
    /** The agent answered with a JSON-RPC error; [message] is its own text, never our echo. */
    data class Rejected(val code: Int?, val message: String) : AgyFailure()

    /** The pipe is gone (EOF, a failed write, or the process was reaped under us). */
    data class Transport(val detail: String) : AgyFailure()

    /** The agent broke the protocol: bad JSON, a missing field, an unsupported version. */
    data class Protocol(val detail: String) : AgyFailure()

    /** The call is not legal in the client's current phase: nothing was written. */
    data class State(val detail: String) : AgyFailure()

    /** Nobody answered in time. The call may still complete later; nothing is re-sent. */
    object Timeout : AgyFailure()
}

data class AgyAgentInfo(
    val protocolVersion: Int,
    /** `agentInfo.name` as the agent reports it ("Antigravity ACP Server" for stock agy). */
    val agentName: String?,
    /**
     * The agent's own `session/load` claim. [AgyAcpClient.resumeSession] refuses to send the
     * method unless this came back true, and this build never sends it on its own.
     */
    val loadSession: Boolean,
    /** Auth method ids the agent advertises. Reported only: this client never performs OAuth. */
    val authMethods: List<String>,
)

data class AgyTurn(val stopReason: String) {
    /** True for `stopReason: "cancelled"`: the person stopped it, it is not a failure. */
    val cancelled: Boolean get() = stopReason == STOP_REASON_CANCELLED

    companion object {
        const val STOP_REASON_CANCELLED = "cancelled"
    }
}

/** One rendered step of a turn. Unknown shapes are preserved as [Other] rather than guessed at. */
sealed class AgyUpdate {
    enum class TextFrom { USER, AGENT, THOUGHT }

    data class Text(val from: TextFrom, val text: String) : AgyUpdate()

    /** `tool_call` and `tool_call_update`: the same tool, later statuses arrive as more of these. */
    data class ToolCall(
        val toolCallId: String,
        val title: String?,
        val kind: String?,
        val status: String?,
    ) : AgyUpdate()

    data class Plan(val entries: List<String>) : AgyUpdate()

    data class Other(val kind: String) : AgyUpdate()
}

enum class AgyFaultKind { DISCONNECTED, PROTOCOL, BACKLOG }

/** A terminal fault of one client. [detail] is generic: no payload, no path, no argument text. */
data class AgyFault(val kind: AgyFaultKind, val detail: String)

/** One option exactly as the agent advertised it, with the kind it advertised. */
data class AgyPermissionOption(val optionId: String, val name: String, val kind: String)

/**
 * One permission prompt, reduced to what a person can be asked.
 *
 * [options] holds **only** the one-shot kinds (`allow_once`, `reject_once`): a durable
 * `allow_always` / `reject_always` grant is never offered as something to click, and
 * [durableOptions] only counts how many such offers were dropped. A request that advertised
 * nothing else is cancelled by the client before the caller ever sees it.
 */
data class AgyPermissionRequest(
    val requestId: String,
    val sessionId: String,
    val generation: Long,
    val toolCallId: String?,
    val title: String?,
    val kind: String?,
    val options: List<AgyPermissionOption>,
    val durableOptions: Int,
)

/** What `answerPermission` did, so the host can report one of its own refusal codes. */
sealed class AgyPermissionReply {
    /** A one-shot option was sent to the agent. */
    object Selected : AgyPermissionReply()

    /** A cancellation was sent to the agent (the person dismissed the sheet). */
    object Rejected : AgyPermissionReply()

    /** Nothing was sent for the person's choice; [code] is one of `AgyAcpCodes`. */
    data class Refused(val code: String) : AgyPermissionReply()
}
