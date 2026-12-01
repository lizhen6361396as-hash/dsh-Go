package io.github.ccch1mneyyy.dsh_app.pi.lifecycle

import org.json.JSONObject

/**
 * The Pi rpc records this app writes and reads, kept free of Android so the rules can be checked
 * on the JVM.
 *
 * Shapes come from Pi 1.7.0's own rpc mode as captured in `pi-roles-core/EVIDENCE-RAW.json`:
 * a request is `{"id":"c1","type":"<command>",…}`, and the answer is
 * `{"id":"c1","type":"response","command":"<command>","success":true,"data":{…}}`. A prompt is
 * `{"id":"c2","type":"prompt","message":"…"}` (the same shape the seam sends). Streaming events
 * carry no id; the settled event is `agent_settled`, which is the one the seam waits for after
 * `abort`.
 *
 * Text extraction is deliberately defensive: the response envelope is authoritative, and a record
 * whose text this build cannot recognise yields null instead of a guess.
 */
object PiRpcWire {
    /** A prompt is one record; the same bound as [DelegationContract.MAX_PROMPT_BYTES]. */
    const val MAX_PROMPT_BYTES = DelegationContract.MAX_PROMPT_BYTES

    const val TYPE_RESPONSE = "response"
    const val TYPE_SETTLED = "agent_settled"

    /** One LF-terminated prompt record. [text] must already have passed [DelegationContract.promptReason]. */
    fun promptRecord(id: String, text: String): String {
        val record = JSONObject()
        record.put("id", id)
        record.put("type", "prompt")
        record.put("message", text)
        return record.toString()
    }

    fun isResponse(record: String): Boolean = typeOf(record) == TYPE_RESPONSE

    fun idOf(record: String): String? = try {
        val json = JSONObject(record)
        json.optString("id").takeIf { it.isNotEmpty() && json.has("id") }
    } catch (_: Exception) {
        null
    }

    /** The answer to *this* request, not to a later one that reused the id. */
    fun responseFor(record: String, id: String): Boolean = isResponse(record) && idOf(record) == id

    fun success(record: String): Boolean = try {
        JSONObject(record).optBoolean("success", false)
    } catch (_: Exception) {
        false
    }

    fun errorOf(record: String): String? = try {
        val json = JSONObject(record)
        if (json.optBoolean("success", false)) null
        else json.optString("error").takeIf { it.isNotEmpty() }
            ?: json.optString("message").takeIf { it.isNotEmpty() }
            ?: "pi reported success=false"
    } catch (_: Exception) {
        null
    }

    /** `agent_settled` is Pi's own "the turn is over" event (see the seam's abort path). */
    fun settled(record: String): Boolean = typeOf(record) == TYPE_SETTLED

    fun typeOf(record: String): String? = try {
        JSONObject(record).optString("type").takeIf { it.isNotEmpty() }
    } catch (_: Exception) {
        null
    }

    /**
     * The visible text of one event or response, when this build recognises the shape.
     *
     * Accepted shapes, in order: `data.text`, `text`, `data.message.content[].text` (the assistant
     * message shape), `message.content[].text`. Anything else is null: a delegation that cannot
     * read the answer must report "no text", never invent one.
     */
    fun textOf(record: String): String? {
        val json = try {
            JSONObject(record)
        } catch (_: Exception) {
            return null
        }
        directText(json)?.let { return it }
        for (holder in listOf(json.optJSONObject("data"), json.optJSONObject("params"))) {
            if (holder == null) continue
            directText(holder)?.let { return it }
            contentText(holder.optJSONObject("message"))?.let { return it }
        }
        return contentText(json.optJSONObject("message"))
    }

    private fun directText(json: JSONObject): String? =
        json.optString("text").takeIf { it.isNotEmpty() && json.has("text") }

    private fun contentText(message: JSONObject?): String? {
        val content = message?.optJSONArray("content") ?: return null
        val parts = ArrayList<String>(content.length())
        for (index in 0 until content.length()) {
            val part = content.optJSONObject(index) ?: continue
            if (part.optString("type") != "text") continue
            val text = part.optString("text")
            if (text.isNotEmpty()) parts += text
        }
        return parts.joinToString("").takeIf { it.isNotEmpty() }
    }
}
