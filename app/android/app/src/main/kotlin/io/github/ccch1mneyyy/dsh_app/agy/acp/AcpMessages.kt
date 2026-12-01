package io.github.ccch1mneyyy.dsh_app.agy.acp

import io.github.ccch1mneyyy.dsh_app.agy.AgyAcpPolicy
import org.json.JSONArray
import org.json.JSONObject

/**
 * The ACP v1 surface this app speaks, as strings.
 *
 * Client → agent requests: `initialize`, `session/new`, `session/prompt`, `session/load`
 * (only behind the agent's own `loadSession` claim) and the `session/cancel` notification.
 * Agent → client requests: `session/request_permission`, answered with a selection of one of the
 * options it advertised, or with `outcome: "cancelled"`.
 *
 * What the client never advertises: `fs.readTextFile`, `fs.writeTextFile`, `terminal`. An agent
 * that asks for them anyway gets a JSON-RPC error and a report, never a service — so no file is
 * read and no command is run through this client, whatever the agent asks for.
 */
object AcpMessages {
    const val PROTOCOL_VERSION = 1

    const val METHOD_INITIALIZE = "initialize"
    const val METHOD_NEW_SESSION = "session/new"
    const val METHOD_LOAD_SESSION = "session/load"
    const val METHOD_PROMPT = "session/prompt"
    const val METHOD_CANCEL = "session/cancel"
    const val METHOD_UPDATE = "session/update"
    const val METHOD_REQUEST_PERMISSION = "session/request_permission"

    const val ERROR_METHOD_NOT_FOUND = -32601

    private const val TEXT_BLOCK = "text"

    // ---- client → agent ------------------------------------------------------

    fun initialize(id: Long, clientName: String, clientVersion: String): String =
        request(
            id,
            METHOD_INITIALIZE,
            JSONObject()
                .put("protocolVersion", PROTOCOL_VERSION)
                // Present and false, so "this client has no fs and no terminal" is a claim a test,
                // a capture or the agent itself can check — not a default nobody verified.
                .put(
                    "clientCapabilities",
                    JSONObject()
                        .put(
                            "fs",
                            JSONObject().put("readTextFile", false).put("writeTextFile", false),
                        )
                        .put("terminal", false),
                )
                .put("clientInfo", JSONObject().put("name", clientName).put("version", clientVersion)),
        )

    fun newSession(id: Long, cwd: String): String = request(
        id,
        METHOD_NEW_SESSION,
        JSONObject().put("cwd", cwd).put("mcpServers", JSONArray()),
    )

    /** Only called when the agent's initialize answer carried `agentCapabilities.loadSession`. */
    fun loadSession(id: Long, sessionId: String, cwd: String): String = request(
        id,
        METHOD_LOAD_SESSION,
        JSONObject().put("sessionId", sessionId).put("cwd", cwd).put("mcpServers", JSONArray()),
    )

    fun prompt(id: Long, sessionId: String, text: String): String = request(
        id,
        METHOD_PROMPT,
        JSONObject()
            .put("sessionId", sessionId)
            .put(
                "prompt",
                JSONArray().put(JSONObject().put("type", TEXT_BLOCK).put("text", text)),
            ),
    )

    /** A notification: a turn is stopped by cancelling it, never by a second prompt. */
    fun cancel(sessionId: String): String = JSONObject()
        .put("jsonrpc", AcpCodec.JSONRPC)
        .put("method", METHOD_CANCEL)
        .put("params", JSONObject().put("sessionId", sessionId))
        .toString()

    // ---- agent → client answers ---------------------------------------------

    fun permissionSelected(id: AcpId, optionId: String): String = response(
        id,
        JSONObject().put("outcome", JSONObject().put("outcome", "selected").put("optionId", optionId)),
    )

    fun permissionCancelled(id: AcpId): String =
        response(id, JSONObject().put("outcome", JSONObject().put("outcome", "cancelled")))

    fun methodNotFound(id: AcpId, method: String): String = JSONObject()
        .put("jsonrpc", AcpCodec.JSONRPC)
        .put("id", idValue(id))
        .put(
            "error",
            JSONObject()
                .put("code", ERROR_METHOD_NOT_FOUND)
                .put("message", "$method is not served by this client"),
        )
        .toString()

    // ---- parsing agent messages ---------------------------------------------

    /** `agentInfo.name`, the version, the `loadSession` claim and any auth methods. */
    fun readInitialize(result: JSONObject): AgyAgentInfo? {
        val version = result.optInt("protocolVersion", -1)
        if (version <= 0) return null
        val capabilities = result.optJSONObject("agentCapabilities")
        val loadSession = capabilities?.optBoolean("loadSession", false) ?: false
        val authMethods = ArrayList<String>()
        val advertised = result.optJSONArray("authMethods")
        if (advertised != null) {
            for (index in 0 until advertised.length()) {
                val item = advertised.optJSONObject(index) ?: continue
                val methodId = item.optString("id", "")
                if (methodId.isNotEmpty()) authMethods.add(methodId)
            }
        }
        val agentName = result.optJSONObject("agentInfo")?.optString("name", "")?.ifEmpty { null }
        return AgyAgentInfo(version, agentName, loadSession, authMethods)
    }

    fun sessionIdOf(params: JSONObject?): String? =
        params?.optString("sessionId", "")?.takeIf { it.isNotEmpty() }

    /**
     * One `session/update` notification, reduced to a renderable step.
     *
     * Text chunks keep their origin ([AgyUpdate.TextFrom]); `tool_call` and `tool_call_update`
     * become the same [AgyUpdate.ToolCall] shape, because the UI re-renders a tool by id as later
     * statuses arrive. Anything else is [AgyUpdate.Other] with the kind the agent used — never
     * invented, never dropped silently.
     */
    fun parseUpdate(params: JSONObject?): AgyUpdate? {
        val update = params?.optJSONObject("update") ?: return null
        val kind = update.optString("sessionUpdate", "")
        if (kind.isEmpty()) return null
        return when (kind) {
            "user_message_chunk" -> textUpdate(update, AgyUpdate.TextFrom.USER)
            "agent_message_chunk" -> textUpdate(update, AgyUpdate.TextFrom.AGENT)
            "agent_thought_chunk" -> textUpdate(update, AgyUpdate.TextFrom.THOUGHT)
            "tool_call", "tool_call_update" -> AgyUpdate.ToolCall(
                toolCallId = update.optString("toolCallId", ""),
                title = update.optString("title", "").ifEmpty { null },
                kind = update.optString("kind", "").ifEmpty { null },
                status = update.optString("status", "").ifEmpty { null },
            )
            "plan" -> AgyUpdate.Plan(planEntries(update))
            else -> AgyUpdate.Other(kind)
        }
    }

    /**
     * A permission prompt, split into "what a person may click" and "how many durable offers were
     * dropped".
     *
     * Returns null when the request is unusable (no options at all, or no usable option ids): the
     * client then cancels it instead of inventing a choice.
     */
    fun parsePermission(params: JSONObject?): AcpPermissionPrompt? {
        if (params == null) return null
        val optionsJson = params.optJSONArray("options") ?: return null
        val choices = ArrayList<AgyPermissionOption>()
        val durable = LinkedHashMap<String, String>()
        for (index in 0 until optionsJson.length()) {
            val option = optionsJson.optJSONObject(index) ?: continue
            val optionId = option.optString("optionId", "")
            if (optionId.isEmpty()) continue
            val kind = option.optString("kind", "")
            val name = option.optString("name", "").ifEmpty { optionId }
            if (AgyAcpPolicy.optionAllowed(kind)) {
                choices.add(AgyPermissionOption(optionId, name, kind))
            } else {
                durable[optionId] = kind
            }
        }
        if (choices.isEmpty()) return null
        val toolCall = params.optJSONObject("toolCall")
        return AcpPermissionPrompt(
            sessionId = params.optString("sessionId", "").ifEmpty { null },
            toolCallId = toolCall?.optString("toolCallId", "")?.ifEmpty { null },
            title = toolCall?.optString("title", "")?.ifEmpty { null },
            kind = toolCall?.optString("kind", "")?.ifEmpty { null },
            options = choices,
            durable = durable,
        )
    }

    // ---- builders ------------------------------------------------------------

    fun request(id: Long, method: String, params: JSONObject?): String {
        val json = JSONObject().put("jsonrpc", AcpCodec.JSONRPC).put("id", id).put("method", method)
        if (params != null) json.put("params", params)
        return json.toString()
    }

    fun response(id: AcpId, result: JSONObject): String =
        JSONObject().put("jsonrpc", AcpCodec.JSONRPC).put("id", idValue(id)).put("result", result).toString()

    private fun idValue(id: AcpId): Any = when (id) {
        is AcpId.Num -> id.value
        is AcpId.Text -> id.value
    }

    private fun textUpdate(update: JSONObject, from: AgyUpdate.TextFrom): AgyUpdate {
        val content = update.optJSONObject("content")
        val text = content?.optString("text", "") ?: update.optString("text", "")
        return AgyUpdate.Text(from, text)
    }

    private fun planEntries(update: JSONObject): List<String> {
        val entries = ArrayList<String>()
        val array = update.optJSONArray("entries") ?: return entries
        for (index in 0 until array.length()) {
            val entry = array.optJSONObject(index) ?: continue
            val content = entry.optString("content", "")
            if (content.isNotEmpty()) entries.add(content)
        }
        return entries
    }
}

/**
 * A permission request as parsed: the option lists and the tool identity, without the client's own
 * request id or generation — those are the client's to mint.
 */
data class AcpPermissionPrompt(
    val sessionId: String?,
    val toolCallId: String?,
    val title: String?,
    val kind: String?,
    val options: List<AgyPermissionOption>,
    /** Durable offers the agent advertised, by option id: never selectable, only counted. */
    val durable: Map<String, String>,
)
