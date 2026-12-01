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
    /**
     * The agent's own `agentCapabilities.promptCapabilities.image`. False when it is absent or not
     * a boolean: an image block is only ever built for an agent that said it takes one.
     */
    val promptImages: Boolean = false,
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
        /** The bounded `content` the agent attached to this call; empty when it attached none. */
        val content: List<AgyToolContent> = emptyList(),
    ) : AgyUpdate()

    /**
     * One piece of a tool call's own output, reduced to the two shapes a phone may draw.
     *
     * Only ACP's standard `content` blocks are read — a text block and a diff block. Everything else
     * (images, audio, resource links, terminals, and any type this build does not know) is dropped
     * without guessing, and never turns a call into an error. Every piece is bounded, and a piece
     * that had to be shortened says so ([truncated]) instead of pretending to be the whole thing.
     */
    sealed class AgyToolContent {
        data class Text(val text: String, val truncated: Boolean) : AgyToolContent()

        data class Diff(
            val path: String,
            val oldText: String?,
            val newText: String,
            val truncated: Boolean,
        ) : AgyToolContent()

        companion object {
            const val MAX_BLOCKS = 16
            const val MAX_TEXT_CHARS = 4 * 1024
            const val MAX_DIFF_CHARS = 4 * 1024
            const val MAX_PATH_CHARS = 512

            /** Said in place, so a shortened output never reads as the whole output. */
            const val TRUNCATED_MARK = "…（已截断）"
        }
    }

    data class Plan(val entries: List<String>) : AgyUpdate()

    /**
     * ACP `config_option_update`: the agent's whole configuration state, after it changed something
     * itself. Only the options this client understands are kept — see [AgyConfigOption].
     */
    data class ConfigOptions(val options: List<AgyConfigOption>) : AgyUpdate()

    data class Other(val kind: String) : AgyUpdate()
}

/**
 * One selectable value of a session configuration option (ACP `SessionConfigSelectOption`).
 *
 * [value] is the wire id the agent accepts back in `session/set_config_option`; [name] is what the
 * person reads. Neither is ever derived from the other.
 */
data class AgyConfigValue(val value: String, val name: String, val description: String?)

/**
 * One session configuration option exactly as the agent advertised it (ACP
 * `SessionConfigOption`), read from the `session/new` / `session/load` result or from a
 * `config_option_update` notification.
 *
 * Only `select` options reach this type: this client does not advertise ACP's boolean
 * `configOptions` capability, so a `boolean` option is an offer it could not honour and is dropped
 * instead of being shown as a select with invented values. [currentValue] is the agent's own value
 * and is `null` only when the agent sent a non-string; an option whose current value is not among
 * [options] is still reported as the agent sent it — the page then says so instead of picking one.
 */
data class AgyConfigOption(
    val id: String,
    val name: String,
    val category: String?,
    val type: String,
    val currentValue: String?,
    val options: List<AgyConfigValue>,
    val description: String?,
) {
    /** The advertised value with this id, or null: a value the agent did not list is never used. */
    fun valueOf(id: String?): AgyConfigValue? = id?.let { wanted -> options.firstOrNull { it.value == wanted } }

    /** What the person reads for [currentValue]; null when the agent listed no such value. */
    val currentName: String? get() = valueOf(currentValue)?.name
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

/**
 * The history one `session/load` replayed, captured as a transaction rather than as live events.
 *
 * ACP makes the agent replay the whole conversation as `session/update` notifications **before** it
 * answers `session/load`. Those notifications arrive while this client still has no session (or is
 * still on the previous one), so delivering them as live events would either be dropped or land on
 * the wrong conversation. They are therefore buffered against the load itself and handed back with
 * its answer, in arrival order.
 *
 * Bounded on purpose ([MAX_UPDATES], [MAX_CHARS]): a long conversation must not be able to grow this
 * client's memory. What did not fit is counted in [dropped], and [complete] says only what can be
 * proven — that every item the agent sent **before its answer** is here. It is not a claim about a
 * history the agent chose not to replay.
 */
data class AgyReplay(
    val updates: List<AgyUpdate>,
    val received: Int,
    val dropped: Int,
    /** Permission prompts refused during the load: a load never asks a person anything. */
    val permissionsCancelled: Int,
) {
    val complete: Boolean get() = received == 0 || dropped == 0

    companion object {
        const val MAX_UPDATES = 2_000
        const val MAX_CHARS = 65_536

        val EMPTY = AgyReplay(emptyList(), 0, 0, 0)

        /** The authority line the channel reports: what this replay is, and is not. */
        const val AUTHORITY = "buffered_until_load_response"
    }
}

/** What `session/load` brought back: the session, and the history it replayed before answering. */
data class AgyLoadedSession(val sessionId: String, val replay: AgyReplay)

/** What `answerPermission` did, so the host can report one of its own refusal codes. */
sealed class AgyPermissionReply {
    /** A one-shot option was sent to the agent. */
    object Selected : AgyPermissionReply()

    /** A cancellation was sent to the agent (the person dismissed the sheet). */
    object Rejected : AgyPermissionReply()

    /** Nothing was sent for the person's choice; [code] is one of `AgyAcpCodes`. */
    data class Refused(val code: String) : AgyPermissionReply()
}
