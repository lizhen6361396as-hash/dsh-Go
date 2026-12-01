package io.github.ccch1mneyyy.dsh_app.agy.acp

import org.json.JSONArray
import org.json.JSONObject
import java.util.Base64

/**
 * ACP `image` content blocks, and the agent capability that permits them.
 *
 * Two separate facts live here, and this file keeps them apart:
 *
 *  * **may this agent take a picture at all** — the agent's own
 *    `initialize` answer, `agentCapabilities.promptCapabilities.image`. ACP types it as a boolean
 *    on the **agent** side ("The prompt may include `image` content blocks", initialization →
 *    Prompt capabilities); a client has no `promptCapabilities` of its own, so nothing is
 *    advertised from this side. Missing, non-boolean or ancestor-less answers read as "no":
 *    "not advertised" is the only honest reading of an absent field, and a picture sent against it
 *    would be a block the agent never agreed to accept.
 *  * **the block itself** — `{"type":"image","mimeType":<mime>,"data":<base64>}`, exactly the
 *    documented shape (content → Image content: `data` and `mimeType` required). Nothing else is
 *    added: no `uri`, no annotations, no metadata about the person's phone.
 *
 * What arrives from the channel is a picture as bytes, base64-encoded, with a MIME type. It is
 * validated here and either turned into a block or refused; a refusal names the *problem*, never
 * the picture — no MIME text, no data prefix, no size of a specific file beyond the generic limit
 * sentence. Nothing in this file logs, and no raw record ever leaves it.
 *
 * Limits are this app's own budget, not an ACP rule (ACP states none). They exist because one
 * prompt is one JSON line on a pipe, and because the composer already re-encodes every pick
 * (`maxWidth/maxHeight 2560`, quality 88 — see `DeviceAttachmentPicker`), so a real phone photo
 * lands far below them. A file that exceeds them is refused instead of being truncated or
 * silently downscaled a second time.
 */
object AgyImageContent {
    /** The `type` of an ACP image content block. */
    const val BLOCK_TYPE = "image"

    /** The `type` of an ACP text content block; named here so callers do not repeat the literal. */
    const val TEXT_TYPE = "text"

    /** At most this many pictures in one prompt (the composer tray's own ceiling). */
    const val MAX_IMAGES = 9

    /** Decoded bytes one picture may hold. */
    const val MAX_IMAGE_BYTES = 5 * 1024 * 1024

    /** Decoded bytes all pictures of one prompt may hold together. */
    const val MAX_TOTAL_BYTES = 12 * 1024 * 1024

    /**
     * The MIME types this client sends. ACP examples name png/jpeg and leave the list open; these
     * four are exactly what the composer can recognise from the bytes themselves
     * (`inlineImageType`), so a type outside it means the two sides disagree about the file — not
     * that a fifth format is being offered.
     */
    val ALLOWED_MIME_TYPES: Set<String> = linkedSetOf("image/png", "image/jpeg", "image/webp", "image/gif")

    /**
     * `agentCapabilities.promptCapabilities.image` from an `initialize` result.
     *
     * `true` only when the agent literally said so. A string `"true"`, a number `1`, an open
     * `prompt_capabilities` spelling (some agents emit both cases) are read as the agent sent
     * them: the snake_case field is honoured because it is unambiguous and carries the same
     * claim, but no coercion is ever applied to the value.
     */
    fun readPromptImages(result: JSONObject): Boolean {
        val capabilities = result.optJSONObject("agentCapabilities") ?: return false
        val prompt = capabilities.optJSONObject("promptCapabilities")
            ?: capabilities.optJSONObject("prompt_capabilities")
            ?: return false
        val image = prompt.opt("image") ?: return false
        return image is Boolean && image
    }

    /** A text block: the person's words, unchanged. */
    fun textBlock(text: String): JSONObject = JSONObject().put("type", TEXT_TYPE).put("text", text)

    /**
     * The content array of one `session/prompt`: the text first (when there is any), then the
     * pictures in the order the person picked them.
     *
     * An empty text with pictures is a legal, complete turn — "look at this" with no words. An
     * empty everything is not a turn, and is refused here rather than by the agent.
     */
    fun promptContent(text: String, images: List<JSONObject>): List<JSONObject> {
        val content = ArrayList<JSONObject>(images.size + 1)
        if (text.isNotEmpty()) content.add(textBlock(text))
        content.addAll(images)
        return content
    }

    /**
     * What the channel's `images` argument became.
     *
     * [Ok] with an empty list is the ordinary text-only prompt: no `images` argument at all is not
     * a mistake and must not change a turn that has none.
     */
    sealed class Parsed {
        data class Ok(val blocks: List<JSONObject>) : Parsed()

        /** Nothing may be sent; [detail] is generic and never quotes a picture or its type. */
        data class Rejected(val detail: String) : Parsed()
    }

    /**
     * Reads and validates the `images` argument of the `prompt` channel call.
     *
     * Accepts what a Flutter `MethodChannel` delivers (`List<Map<*, *>>`) and what a host that has
     * already wrapped the argument passes (`JSONArray`). Absent/`null` means no pictures; a
     * malformed entry refuses the whole batch, because a prompt that lost one of its pictures
     * silently would be a different prompt than the person typed.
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
                // The type is not echoed: a MIME type is the person's file, and this message may
                // end up on a screen someone else reads.
                return Parsed.Rejected("picture ${index + 1} is not a supported image type")
            }
            val data = raw.optString("data", "")
            if (data.isEmpty()) return Parsed.Rejected("picture ${index + 1} has no data")
            val decoded = decode(data) ?: return Parsed.Rejected("picture ${index + 1} is not valid base64")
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

    /** The decoded byte count of [data], or null when it is not base64. Whitespace is tolerated. */
    private fun decode(data: String): Int? {
        val compact = if (data.indexOf('\n') < 0 && data.indexOf('\r') < 0) {
            data
        } else {
            data.filterNot { it == '\n' || it == '\r' || it == ' ' }
        }
        return try {
            Base64.getDecoder().decode(compact).size
        } catch (_: IllegalArgumentException) {
            // The bytes are deliberately not kept: only their count matters to a limit, and a
            // decoded copy would double the prompt's memory for no gain.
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
