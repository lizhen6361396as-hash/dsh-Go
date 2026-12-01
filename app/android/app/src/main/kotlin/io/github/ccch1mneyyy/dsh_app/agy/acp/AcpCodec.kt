package io.github.ccch1mneyyy.dsh_app.agy.acp

import org.json.JSONObject

/**
 * A JSON-RPC id, kept as the agent will echo it: numbers and strings are both legal, and the
 * client must answer a server request with the same shape it received.
 */
sealed class AcpId {
    data class Num(val value: Long) : AcpId()
    data class Text(val value: String) : AcpId()

    companion object {
        fun of(raw: Any?): AcpId? = when (raw) {
            null, JSONObject.NULL -> null
            is Int -> Num(raw.toLong())
            is Long -> Num(raw)
            is Number -> Num(raw.toLong())
            is String -> Text(raw)
            else -> null
        }
    }
}

/** A JSON-RPC error object. The message is the agent's own text. */
data class AcpError(val code: Int, val message: String)

/** One parsed record: exactly one of a response, a request, a notification, or a refusal. */
sealed class AcpRecord {
    data class Response(val id: AcpId, val result: JSONObject?, val error: AcpError?) : AcpRecord()
    data class Request(val id: AcpId, val method: String, val params: JSONObject?) : AcpRecord()
    data class Notification(val method: String, val params: JSONObject?) : AcpRecord()

    /**
     * A record this client will not act on. [detail] describes the *shape* of the problem and a
     * length, never the bytes: a malformed record may hold anything, including a prompt.
     */
    data class Invalid(val detail: String) : AcpRecord()
}

/**
 * ACP v1 over stdio: JSON-RPC 2.0, one object per LF-terminated line.
 *
 * The codec is deliberately narrow. It classifies a line and nothing else: no retries, no
 * buffering state, no method knowledge. That keeps the framing rules testable without a process,
 * and it keeps every "what does this mean" decision in [AcpMessages] and [AgyAcpClient].
 */
object AcpCodec {
    const val JSONRPC = "2.0"

    fun parse(line: String): AcpRecord {
        val json = try {
            JSONObject(line)
        } catch (_: Exception) {
            return AcpRecord.Invalid("a record of ${line.length} chars is not a JSON object")
        }
        if (json.has("jsonrpc") && json.optString("jsonrpc", "") != JSONRPC) {
            return AcpRecord.Invalid("jsonrpc is not $JSONRPC")
        }
        val method = json.optString("method", "")
        val params = json.optJSONObject("params")
        if (method.isNotEmpty()) {
            val id = AcpId.of(json.opt("id"))
            return if (id == null) {
                AcpRecord.Notification(method, params)
            } else {
                AcpRecord.Request(id, method, params)
            }
        }
        val id = AcpId.of(json.opt("id")) ?: return AcpRecord.Invalid("a record has neither a method nor an id")
        val error = json.optJSONObject("error")
        if (error != null) {
            return AcpRecord.Response(id, null, AcpError(error.optInt("code", 0), error.optString("message", "error")))
        }
        if (!json.has("result")) return AcpRecord.Invalid("a response has neither a result nor an error")
        return AcpRecord.Response(id, json.optJSONObject("result"), null)
    }
}
