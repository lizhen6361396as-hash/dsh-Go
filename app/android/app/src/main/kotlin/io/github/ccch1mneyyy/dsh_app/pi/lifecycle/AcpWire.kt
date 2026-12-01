package io.github.ccch1mneyyy.dsh_app.pi.lifecycle

import org.json.JSONArray
import org.json.JSONObject

/**
 * The Agent Client Protocol messages this app needs to drive `dsh --profile acp` as a child.
 *
 * Framing and method surface are taken from the verified seam (`pi-roles-core/src/dsh-child.mjs`,
 * `EVIDENCE.md`): JSON-RPC 2.0, **one JSON object per LF-terminated line** (not Content-Length
 * framing), protocol version 1, and the methods `initialize`, `session/new`, `session/prompt`,
 * `session/cancel`, `session/close`. Server→client requests (permission prompts) are answered with
 * a one-shot cancellation, exactly as the seam does, so a child can never block on a person who is
 * not there.
 *
 * Everything here is pure string/JSON work: the transport (a proot child on the device) is the
 * caller's job, which is what keeps this half testable on the JVM.
 */
object AcpWire {
    const val PROTOCOL_VERSION = 1
    const val JSONRPC = "2.0"

    /** Largest line accepted from the child, in chars. A record above it is a protocol fault. */
    const val MAX_RECORD_CHARS = 1024 * 1024

    fun initialize(id: Int): String = request(id, "initialize", JSONObject().apply {
        put("protocolVersion", PROTOCOL_VERSION)
        put("clientCapabilities", JSONObject())
    })

    /** The child's session is created in its own state home; it never resumes a master session. */
    fun newSession(id: Int, cwd: String): String = request(id, "session/new", JSONObject().apply {
        put("cwd", cwd)
        put("mcpServers", JSONArray())
    })

    fun prompt(id: Int, sessionId: String, text: String): String = request(id, "session/prompt", JSONObject().apply {
        put("sessionId", sessionId)
        put("prompt", JSONArray().put(JSONObject().apply {
            put("type", "text")
            put("text", text)
        }))
    })

    fun cancel(id: Int, sessionId: String): String = request(id, "session/cancel", JSONObject().apply {
        put("sessionId", sessionId)
    })

    fun close(id: Int, sessionId: String): String = request(id, "session/close", JSONObject().apply {
        put("sessionId", sessionId)
    })

    fun request(id: Int, method: String, params: JSONObject?): String {
        val json = JSONObject()
        json.put("jsonrpc", JSONRPC)
        json.put("id", id)
        json.put("method", method)
        if (params != null) json.put("params", params)
        return json.toString()
    }

    /** The one-shot rejection of a server→client request (permission prompt). */
    fun cancelled(id: Any?): String {
        val json = JSONObject()
        json.put("jsonrpc", JSONRPC)
        if (id != null) json.put("id", id)
        json.put("result", JSONObject().put("outcome", JSONObject().put("outcome", "cancelled")))
        return json.toString()
    }

    fun idOf(record: String): Int? = try {
        val json = JSONObject(record)
        if (json.has("id")) json.optInt("id", Int.MIN_VALUE).takeIf { it != Int.MIN_VALUE } else null
    } catch (_: Exception) {
        null
    }

    fun methodOf(record: String): String? = try {
        JSONObject(record).optString("method").takeIf { it.isNotEmpty() }
    } catch (_: Exception) {
        null
    }

    fun isResult(record: String): Boolean = try {
        JSONObject(record).has("result") && !JSONObject(record).has("error")
    } catch (_: Exception) {
        false
    }

    fun errorOf(record: String): String? = try {
        val error = JSONObject(record).optJSONObject("error") ?: return null
        val message = error.optString("message").ifEmpty { "acp error" }
        val code = error.optInt("code", Int.MIN_VALUE)
        if (code == Int.MIN_VALUE) message else "$message ($code)"
    } catch (_: Exception) {
        null
    }

    fun resultOf(record: String): JSONObject? = try {
        JSONObject(record).optJSONObject("result")
    } catch (_: Exception) {
        null
    }

    fun sessionIdOf(record: String): String? =
        resultOf(record)?.optString("sessionId")?.takeIf { it.isNotEmpty() }

    /** A `session/update` notification's params, or null for any other record. */
    fun updateOf(record: String): JSONObject? {
        if (methodOf(record) != "session/update") return null
        return try {
            JSONObject(record).optJSONObject("params")
        } catch (_: Exception) {
            null
        }
    }

    /**
     * The visible text of one `session/update`, when this build recognises the shape:
     * `update.content.text` (the ACP agent-message chunk), or `update.text`.
     */
    fun updateText(params: JSONObject?): String? {
        val update = params?.optJSONObject("update") ?: params ?: return null
        update.optString("text").takeIf { it.isNotEmpty() && update.has("text") }?.let { return it }
        val content = update.optJSONObject("content") ?: return null
        if (content.optString("type") != "text") return null
        return content.optString("text").takeIf { it.isNotEmpty() }
    }
}
