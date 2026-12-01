package io.github.ccch1mneyyy.dsh_app.agy.acp

import io.github.ccch1mneyyy.dsh_app.agy.AgyAcpPolicy
import org.json.JSONArray
import org.json.JSONObject

/**
 * The ACP v1 surface this app speaks, as strings.
 *
 * Client → agent requests: `initialize`, `session/new`, `session/prompt`, `session/load`
 * (only behind the agent's own `loadSession` claim), `session/set_config_option` (ACP's current way
 * to change a session selector, models included) and the `session/cancel` notification.
 * Agent → client requests: `session/request_permission`, answered with a selection of one of the
 * options it advertised, or with `outcome: "cancelled"`.
 *
 * `session/set_model` and the `models` field are **not** used. They are ACP's legacy model surface
 * and are absent from the current official schema; the live agent on this phone advertises its
 * models as a `configOptions` entry with `category: "model"` instead, and answers a set with the
 * complete list — which is the confirmation this page needs. See `AgyAcpClient.setConfigOption`.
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
    const val METHOD_SET_CONFIG_OPTION = "session/set_config_option"

    /** ACP's selector for models, used as the `category` of the config option that lists them. */
    const val CATEGORY_MODEL = "model"

    /** The one option type this client understands; `boolean` needs a capability it never claims. */
    const val OPTION_TYPE_SELECT = "select"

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

    fun prompt(id: Long, sessionId: String, text: String): String =
        prompt(id, sessionId, listOf(textBlock(text)))

    /**
     * One prompt made of several content blocks, in the order the caller built them.
     *
     * The text block is [textBlock]; any other block (an image, for example) is built by the caller
     * and passed through untouched — this function never invents a block type.
     */
    fun prompt(id: Long, sessionId: String, content: List<JSONObject>): String {
        val blocks = JSONArray()
        content.forEach { blocks.put(it) }
        return request(
            id,
            METHOD_PROMPT,
            JSONObject().put("sessionId", sessionId).put("prompt", blocks),
        )
    }

    /** The one text block this client writes itself (ACP `{type:"text", text}`). */
    fun textBlock(text: String): JSONObject = JSONObject().put("type", TEXT_BLOCK).put("text", text)

    /**
     * `session/set_config_option`: ACP's current way to change one session selector.
     *
     * [value] must be a value the agent advertised for [configId]; the caller proves that against
     * the session's own catalog before building this record, so this function never invents an id.
     */
    fun setConfigOption(id: Long, sessionId: String, configId: String, value: String): String = request(
        id,
        METHOD_SET_CONFIG_OPTION,
        JSONObject().put("sessionId", sessionId).put("configId", configId).put("value", value),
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
        // `promptCapabilities.image` is the agent's own claim about what it accepts; both the
        // camelCase (ACP v1) and the snake_case spelling are read, and anything else is false.
        val promptCapabilities = capabilities?.optJSONObject("promptCapabilities")
            ?: capabilities?.optJSONObject("prompt_capabilities")
        val promptImages = promptCapabilities?.opt("image") == true
        return AgyAgentInfo(version, agentName, loadSession, authMethods, promptImages)
    }

    fun sessionIdOf(params: JSONObject?): String? =
        params?.optString("sessionId", "")?.takeIf { it.isNotEmpty() }

    /**
     * The `configOptions` array of a `session/new` / `session/load` result, a
     * `session/set_config_option` result or a `config_option_update` notification.
     *
     * `null` means **the agent did not send the field at all** — the caller must then say "no
     * selectable model", not render an empty picker. An empty list means the agent sent the field
     * and it carried no option this client can use, which is a different claim.
     *
     * Only `select` options survive: `boolean` needs an ACP client capability this app never
     * advertises, so such an option is dropped rather than shown with invented values. Grouped
     * `options` (ACP `SessionConfigSelectGroup`) are flattened in the agent's order — the order is
     * the agent's priority, and a flat list keeps that visible to the person.
     *
     * The option identifier is read from `id` (ACP v1) or `configId` (ACP v2). Measured on the
     * stock agent this app ships against (agy 1.5.21, `initialize` → `protocolVersion: 1`), a
     * `session/new` answer carries the v1 shape:
     * `{"id":"model","name":"Model","category":"model","type":"select",
     *   "currentValue":"gemini-4-neon","options":[{"value":"gemini-4-neon","name":"Gemini 4 Neon"}]}`.
     */
    fun readConfigOptions(source: JSONObject?): List<AgyConfigOption>? {
        val array = source?.optJSONArray("configOptions") ?: return null
        val out = ArrayList<AgyConfigOption>()
        for (index in 0 until array.length()) {
            option(array.optJSONObject(index))?.let { out.add(it) }
        }
        return out
    }

    private fun option(raw: JSONObject?): AgyConfigOption? {
        if (raw == null) return null
        // ACP v1 names the option's identifier `id`; ACP v2 renamed the same field to `configId`
        // (the request parameter is `configId` in both). Stock agy 1.5.21 answers the v1 shape —
        // measured, see the class KDoc — but reading both keys costs nothing and stops a v2 agent
        // from silently producing an empty picker.
        val id = raw.optString("id", "")
            .ifEmpty { raw.optString("configId", "") }
            .takeIf { it.isNotEmpty() } ?: return null
        if (raw.optString("type", "") != OPTION_TYPE_SELECT) return null
        val current = raw.opt("currentValue")?.let { if (it is String) it else null }
        // A select with no value is not something a person can choose or this client can send:
        // it is dropped, and the page reports "nothing selectable" instead of an empty picker.
        val choices = values(raw.optJSONArray("options"))
        if (choices.isEmpty()) return null
        return AgyConfigOption(
            id = id,
            name = raw.optString("name", "").ifEmpty { id },
            category = raw.optString("category", "").ifEmpty { null },
            type = OPTION_TYPE_SELECT,
            currentValue = current,
            options = choices,
            description = raw.optString("description", "").ifEmpty { null },
        )
    }

    /** Flat values, or values nested one level deep inside `{group, name, options}` groups. */
    private fun values(array: JSONArray?): List<AgyConfigValue> {
        if (array == null) return emptyList()
        val out = ArrayList<AgyConfigValue>()
        for (index in 0 until array.length()) {
            val item = array.optJSONObject(index) ?: continue
            val nested = item.optJSONArray("options")
            if (nested != null) {
                out.addAll(values(nested))
                continue
            }
            val value = item.optString("value", "").takeIf { it.isNotEmpty() } ?: continue
            out.add(
                AgyConfigValue(
                    value = value,
                    name = item.optString("name", "").ifEmpty { value },
                    description = item.optString("description", "").ifEmpty { null },
                ),
            )
        }
        return out
    }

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
                content = readToolContent(update.optJSONArray("content")),
            )
            "plan" -> AgyUpdate.Plan(planEntries(update))
            // The agent changed a selector itself. Its list is taken as the whole truth for this
            // session; one with no usable option is reported as an unknown kind rather than wiping
            // the catalog the page is showing.
            "config_option_update" -> readConfigOptions(update)?.let { AgyUpdate.ConfigOptions(it) }
                ?: AgyUpdate.Other(kind)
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

    /**
     * The standard `content` blocks of a tool call, bounded and reduced to text-or-diff.
     *
     * Read: `{type:"content", content:{type:"text", text}}` and `{type:"diff", path, oldText?, newText}`.
     * Everything else is skipped — an image, an audio clip, a resource link, a terminal, or a type
     * this build has never seen — so an agent that attaches something new never breaks a call and
     * never gets its payload sent on. Budgets: 16 blocks per call, 4 KiB of text in total, 4 KiB per
     * diff side, 512 characters of path. A shortened piece carries [AgyUpdate.AgyToolContent.TRUNCATED_MARK]
     * in its text, so the person sees that it was cut rather than a silent half-output.
     */
    private fun readToolContent(array: JSONArray?): List<AgyUpdate.AgyToolContent> {
        if (array == null || array.length() == 0) return emptyList()
        val out = ArrayList<AgyUpdate.AgyToolContent>()
        var textBudget = AgyUpdate.AgyToolContent.MAX_TEXT_CHARS
        for (index in 0 until array.length()) {
            if (out.size >= AgyUpdate.AgyToolContent.MAX_BLOCKS) break
            val block = array.optJSONObject(index) ?: continue
            when (block.optString("type", "")) {
                "content" -> {
                    val inner = block.optJSONObject("content") ?: continue
                    if (inner.optString("type", "") != "text") continue
                    val text = inner.optString("text", "")
                    if (text.isEmpty() || textBudget <= 0) {
                        if (text.isNotEmpty()) out.add(AgyUpdate.AgyToolContent.Text(AgyUpdate.AgyToolContent.TRUNCATED_MARK, true))
                        continue
                    }
                    val cut = text.length > textBudget
                    val kept = if (cut) text.take(textBudget) + AgyUpdate.AgyToolContent.TRUNCATED_MARK else text
                    textBudget -= minOf(text.length, textBudget)
                    out.add(AgyUpdate.AgyToolContent.Text(kept, cut))
                }
                "diff" -> {
                    val newText = block.optString("newText", "")
                    if (newText.isEmpty()) continue
                    val path = block.optString("path", "").take(AgyUpdate.AgyToolContent.MAX_PATH_CHARS)
                    val oldRaw = block.opt("oldText")?.let { if (it is String) it else null }
                    val newCut = newText.length > AgyUpdate.AgyToolContent.MAX_DIFF_CHARS
                    val oldCut = oldRaw != null && oldRaw.length > AgyUpdate.AgyToolContent.MAX_DIFF_CHARS
                    out.add(
                        AgyUpdate.AgyToolContent.Diff(
                            path = path,
                            oldText = oldRaw?.take(AgyUpdate.AgyToolContent.MAX_DIFF_CHARS),
                            newText = newText.take(AgyUpdate.AgyToolContent.MAX_DIFF_CHARS),
                            truncated = newCut || oldCut || (block.optString("path", "").length > AgyUpdate.AgyToolContent.MAX_PATH_CHARS),
                        ),
                    )
                }
                // Anything else is not ours to interpret: dropped, not guessed, not an error.
                else -> continue
            }
        }
        return out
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
