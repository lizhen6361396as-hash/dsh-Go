package io.github.ccch1mneyyy.dsh_app.agy.acp

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Base64

/**
 * The two facts the agy composer depends on before a picture can leave the phone: whether the
 * agent said it takes pictures at all, and the exact block that carries one.
 *
 * Everything here is a string in and a string out, so the claims need no process and no device.
 * The initialize result in [AGENT_ANSWER] is the live stock agent's own (agy 1.5.21, captured by
 * an isolated `initialize`-only probe), reduced to the fields this file reads.
 */
class AgyImageContentTest {
    // ---- may this agent take a picture --------------------------------------

    @Test
    fun imageCapabilityIsReadFromTheAgentsOwnAnswer() {
        assertTrue(
            "the stock agent advertises image prompts; a client must not invent this either way",
            AgyImageContent.readPromptImages(JSONObject(AGENT_ANSWER)),
        )
    }

    @Test
    fun anUnadvertisedCapabilityIsNotAPermission() {
        assertFalse("no agentCapabilities at all", AgyImageContent.readPromptImages(JSONObject()))
        assertFalse(
            "promptCapabilities absent",
            AgyImageContent.readPromptImages(agentAnswerWithout { it.remove("promptCapabilities") }),
        )
        assertFalse(
            "image absent from promptCapabilities",
            AgyImageContent.readPromptImages(
                agentAnswerWithout { it.getJSONObject("agentCapabilities").getJSONObject("promptCapabilities").remove("image") },
            ),
        )
        assertFalse(
            "a string is not the boolean ACP types",
            AgyImageContent.readPromptImages(agentAnswerWithout { it.setPromptCapabilitiesImage("\"true\"") }),
        )
        assertFalse(
            "zero is not a claim either",
            AgyImageContent.readPromptImages(agentAnswerWithout { it.setPromptCapabilitiesImage("0") }),
        )
    }

    @Test
    fun audioStaysOffEvenWhenImageIsOn() {
        val answer = JSONObject(AGENT_ANSWER)
        val prompt = answer.getJSONObject("agentCapabilities").getJSONObject("promptCapabilities")
        assertTrue(prompt.getBoolean("image"))
        assertFalse(
            "only image was advertised; audio is a different block this client never sends",
            prompt.getBoolean("audio"),
        )
    }

    @Test
    fun theSnakeCaseSpellingCarriesTheSameClaim() {
        val answer = JSONObject(AGENT_ANSWER)
        val capabilities = answer.getJSONObject("agentCapabilities")
        capabilities.put("prompt_capabilities", capabilities.getJSONObject("promptCapabilities"))
        capabilities.remove("promptCapabilities")
        assertTrue(AgyImageContent.readPromptImages(answer))
    }

    // ---- the block that carries one ----------------------------------------

    @Test
    fun imageBlockIsExactlyTheDocumentedShape() {
        val parsed = AgyImageContent.parse(listOf(mapOf("mimeType" to "image/png", "data" to PNG_BASE64)))
        val blocks = (parsed as AgyImageContent.Parsed.Ok).blocks
        assertEquals(1, blocks.size)
        val block = blocks[0]
        assertEquals(AgyImageContent.BLOCK_TYPE, block.optString("type"))
        assertEquals("image/png", block.optString("mimeType"))
        assertEquals(PNG_BASE64, block.optString("data"))
        assertEquals("nothing beyond the documented fields is invented", 3, block.length())
        assertFalse(block.has("uri"))
        assertFalse(block.has("annotations"))
    }

    @Test
    fun aPromptWithoutPicturesIsUnchanged() {
        assertEquals(AgyImageContent.Parsed.Ok(emptyList()), AgyImageContent.parse(null))
        assertEquals(AgyImageContent.Parsed.Ok(emptyList()), AgyImageContent.parse(emptyList<Any?>()))
        assertEquals(AgyImageContent.Parsed.Ok(emptyList()), AgyImageContent.parse(JSONArray()))
    }

    @Test
    fun picturesKeepThePersonsOrderAndTextStaysFirst() {
        val first = mapOf("mimeType" to "image/png", "data" to PNG_BASE64)
        val second = mapOf("mimeType" to "IMAGE/JPEG", "data" to JPEG_BASE64)
        val blocks = (AgyImageContent.parse(listOf(first, second)) as AgyImageContent.Parsed.Ok).blocks
        assertEquals(2, blocks.size)
        assertEquals("image/png", blocks[0].optString("mimeType"))
        assertEquals("the type is compared case-insensitively and sent lowercased", "image/jpeg", blocks[1].optString("mimeType"))

        val content = AgyImageContent.promptContent("看看这个", blocks)
        assertEquals(3, content.size)
        assertEquals("text", content[0].optString("type"))
        assertEquals("看看这个", content[0].optString("text"))
        assertEquals("image", content[1].optString("type"))

        val pictureOnly = AgyImageContent.promptContent("", blocks)
        assertEquals("an empty text block is not sent; the turn is the picture", 2, pictureOnly.size)
        assertEquals("image", pictureOnly[0].optString("type"))
    }

    // ---- what is refused ----------------------------------------------------

    @Test
    fun aTypeThisClientCannotRecogniseIsRefused() {
        val parsed = AgyImageContent.parse(listOf(mapOf("mimeType" to "image/tiff", "data" to PNG_BASE64)))
        val rejected = parsed as AgyImageContent.Parsed.Rejected
        assertTrue(rejected.detail.isNotBlank())
        assertFalse("the person's file type is not repeated back", rejected.detail.contains("tiff"))
    }

    @Test
    fun emptyAndMalformedPayloadsAreRefusedWithoutQuotingThem() {
        val cases = listOf(
            mapOf("mimeType" to "image/png", "data" to ""),
            mapOf("mimeType" to "image/png", "data" to "not base64 !!!"),
            mapOf("mimeType" to "", "data" to PNG_BASE64),
            mapOf("data" to PNG_BASE64),
        )
        for (case in cases) {
            val rejected = AgyImageContent.parse(listOf(case)) as? AgyImageContent.Parsed.Rejected
                ?: throw AssertionError("expected a refusal for $case")
            assertFalse(rejected.detail.contains("base64 !!!"))
            assertFalse(rejected.detail.contains(PNG_BASE64))
        }
    }

    @Test
    fun moreThanNinePicturesIsOneRefusalNotNineBlocks() {
        val one = mapOf("mimeType" to "image/png", "data" to PNG_BASE64)
        val tooMany = List(AgyImageContent.MAX_IMAGES + 1) { one }
        assertTrue(AgyImageContent.parse(tooMany) is AgyImageContent.Parsed.Rejected)
        assertTrue(AgyImageContent.parse(tooMany.take(AgyImageContent.MAX_IMAGES)) is AgyImageContent.Parsed.Ok)
        // "images" as something that is not a list at all is a host-side mistake, not a turn.
        assertTrue(AgyImageContent.parse("image/png") is AgyImageContent.Parsed.Rejected)
    }

    @Test
    fun onePictureBeyondTheBudgetIsRefused() {
        val oversized = ByteArray(AgyImageContent.MAX_IMAGE_BYTES + 1)
        val data = Base64.getEncoder().encodeToString(oversized)
        val rejected = AgyImageContent.parse(listOf(mapOf("mimeType" to "image/png", "data" to data)))
            as AgyImageContent.Parsed.Rejected
        assertTrue(rejected.detail.contains("MB"))
    }

    // ---- helpers ------------------------------------------------------------

    private fun agentAnswerWithout(edit: (JSONObject) -> Unit): JSONObject = JSONObject(AGENT_ANSWER).also(edit)

    /** Replaces `promptCapabilities.image` with a raw JSON literal, so the type can be wrong. */
    private fun JSONObject.setPromptCapabilitiesImage(literal: String) {
        val capabilities = getJSONObject("agentCapabilities")
        val prompt = capabilities.getJSONObject("promptCapabilities")
        // Round-trip through the string form: JSONObject has no way to put raw JSON otherwise.
        val rebuilt = JSONObject(prompt.toString().let { json ->
            val marker = "\"image\":true"
            if (json.contains(marker)) json.replace(marker, "\"image\":$literal") else json.replace("\"image\":false", "\"image\":$literal")
        })
        capabilities.put("promptCapabilities", rebuilt)
    }

    private companion object {
        /** 1×1 transparent PNG. */
        const val PNG_BASE64 =
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFAAH/q842iQAAAABJRU5ErkJggg=="

        /** The three bytes every JPEG starts with, base64-encoded. */
        const val JPEG_BASE64 = "/9j/"

        /** agy 1.5.21's own answer, trimmed to what this file reads. */
        const val AGENT_ANSWER = """
        {
          "protocolVersion": 1,
          "agentCapabilities": {
            "loadSession": true,
            "promptCapabilities": {"image": true, "audio": false, "embeddedContext": true}
          },
          "agentInfo": {"name": "Antigravity ACP Server", "version": "1.5.21"},
          "authMethods": [{"id": "oauth-personal"}]
        }
        """
    }
}
