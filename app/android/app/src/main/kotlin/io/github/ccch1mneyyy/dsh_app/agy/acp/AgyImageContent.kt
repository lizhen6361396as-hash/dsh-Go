package io.github.ccch1mneyyy.dsh_app.agy.acp

import org.json.JSONArray
import org.json.JSONObject
import java.util.Base64

/**
 * The `image` content blocks an agy prompt may carry: construction and the app's own budget.
 *
 * What this file deliberately does **not** do: it does not read ACP capabilities. The agent's own
 * `initialize` answer (`agentCapabilities.promptCapabilities.image`) is parsed once, in
 * `AcpMessages.readInitialize`, and reported to Flutter as `caps.promptImages`; a second parser
 * here would be a second truth about the same field.
 *
 * The block shape is the protocol's, unchanged:
 * `{"type":"image","mimeType":<mime>,"data":<base64>}` (content → Image content: `data` and
 * `mimeType` required, everything else optional). Nothing else is added — no `uri`, no annotations,
 * no detail about the person's phone.
 *
 * The limits below are this app's budget, not an ACP rule (ACP states none). They exist because one
 * prompt is one JSON line on a pipe, held in memory while it is written, and because the composer
 * already re-encodes every pick at most 2560 px / quality 88 (`DeviceAttachmentPicker`), so a real
 * phone photo lands far below them. A picture beyond the budget is refused, never truncated or
 * silently downscaled a second time.
 *
 * Refusals name the *problem*: never the picture, never its MIME type, never a data prefix. Nothing
 * here logs, and no raw record leaves this object.
 */
object AgyImageContent {
    /** The `type` of an ACP image content block. */
    const val BLOCK_TYPE = "image"

    /** At most this many pictures in one prompt (the composer tray's own ceiling). */
    const val MAX_IMAGES = 9

    /** Decoded bytes one picture may hold. */
    const val MAX_IMAGE_BYTES = 5 * 1024 * 1024

    /** Decoded bytes all pictures of one prompt may hold together. */
    const val MAX_TOTAL_BYTES = 10 * 1024 * 1024

    /**
     * The MIME types this client sends.
     *
     * They are exactly what the composer can recognise from the bytes themselves
     * (`inlineImageType` in the Flutter layer), so a type outside this set means the two sides
     * disagree about a file — not that a fifth format is being offered.
     */
    val ALLOWED_MIME_TYPES: Set<String> = linkedSetOf("image/png", "image/jpeg", "image/webp", "image/gif")

    /** What the channel's `images` argument became. */
    sealed class Parsed {
        /** The blocks, in the person's order. Empty means "this prompt has no pictures". */
        data class Ok(val blocks: List<JSONObject>) : Parsed()

        /** Nothing may be sent; [detail] is generic and never quotes a picture or its type. */
        data class Rejected(val detail: String) : Parsed()
    }

    /**
     * Reads and validates the `images` argument of the `prompt` channel call.
     *
     * Accepts what a Flutter `MethodChannel` delivers (`List<Map<*, *>>`) and what a host that has
     * already wrapped the argument passes (`JSONArray`). Absent or `null` means no pictures — the
     * ordinary text-only prompt — and must not change that turn. A malformed entry refuses the
     * whole batch: a prompt that silently lost one of its pictures is a different prompt than the
     * one the person wrote.
     */
    fun parse(images: Any?): Parsed {
        if (images == null) return Parsed.Ok(emptyList())
        val entries: List<Any?> = when (images) {
            is JSONArray -> (0 until images.length()).map { images.opt(it) }
            is List<*> -> images
            else -> return Parsed.Rejected("images must be a list of {mimeType, data} objects")
        }
        if (entries.isEmpty()) return Parsed.Ok(emptyList())
        if (entries.size > MAX_IMAGES) {
            return Parsed.Rejected("at most $MAX_IMAGES pictures fit in one prompt")
        }
        val blocks = ArrayList<JSONObject>(entries.size)
        var total = 0
        entries.forEachIndexed { index, entry ->
            val raw = asObject(entry) ?: return Parsed.Rejected("picture ${index + 1} is not an object")
            val mimeType = raw.optString("mimeType", "").trim().lowercase()
            if (mimeType.isEmpty()) return Parsed.Rejected("picture ${index + 1} has no mimeType")
            if (mimeType !in ALLOWED_MIME_TYPES) {
                return Parsed.Rejected("picture ${index + 1} is not a supported image type")
            }
            val data = raw.optString("data", "")
            if (data.isEmpty()) return Parsed.Rejected("picture ${index + 1} has no data")
            val decoded = decodedSize(data) ?: return Parsed.Rejected("picture ${index + 1} is not valid base64")
            if (decoded == 0) return Parsed.Rejected("picture ${index + 1} is empty")
            if (decoded > MAX_IMAGE_BYTES) {
                return Parsed.Rejected("picture ${index + 1} is larger than ${MAX_IMAGE_BYTES / (1024 * 1024)} MB")
            }
            total += decoded
            if (total > MAX_TOTAL_BYTES) {
                return Parsed.Rejected("the pictures together are larger than ${MAX_TOTAL_BYTES / (1024 * 1024)} MB")
            }
            blocks.add(JSONObject().put("type", BLOCK_TYPE).put("mimeType", mimeType).put("data", data))
        }
        return Parsed.Ok(blocks)
    }

    /** `{type:"image", mimeType, data}` for one already-validated picture. */
    fun block(mimeType: String, data: String): JSONObject =
        JSONObject().put("type", BLOCK_TYPE).put("mimeType", mimeType).put("data", data)

    /**
     * The decoded byte count of [data], or null when it is not base64. Line breaks and spaces are
     * tolerated (some encoders wrap); the decoded bytes are not kept — only their count matters to
     * a limit, and a second copy would double the prompt's memory for nothing.
     */
    private fun decodedSize(data: String): Int? {
        val compact = if (data.none { it == '\n' || it == '\r' || it == ' ' }) {
            data
        } else {
            data.filterNot { it == '\n' || it == '\r' || it == ' ' }
        }
        return try {
            Base64.getDecoder().decode(compact).size
        } catch (_: IllegalArgumentException) {
            null
        }
    }

    private fun asObject(entry: Any?): JSONObject? = when (entry) {
        is JSONObject -> entry
        is Map<*, *> -> JSONObject().also { out ->
            for ((key, value) in entry) {
                if (key is String) out.put(key, value)
            }
        }
        else -> null
    }
}
