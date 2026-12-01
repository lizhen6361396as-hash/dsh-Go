package io.github.ccch1mneyyy.dsh_app.agy.acp

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Base64

/**
 * The `image` blocks an agy prompt may carry, and what this app refuses to put on the wire.
 *
 * Everything here is a string in and a string out, so the claims need no process and no device.
 * The capability question itself (`agentCapabilities.promptCapabilities.image`) is parsed once, in
 * `AcpMessages.readInitialize`, and is covered there — this file only owns the block and its budget.
 */
class AgyImageContentTest {
    // ---- the block that carries one picture --------------------------------

    @Test
    fun imageBlockIsExactlyTheDocumentedShape() {
        val parsed = AgyImageContent.parse(listOf(mapOf("mimeType" to "image/png", "data" to PNG_BASE64)))
        val blocks = (parsed as AgyImageContent.Parsed.Ok).blocks
        assertEquals("one picture, one block", 1, blocks.size)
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
    fun picturesKeepThePersonsOrderAndTheTypeIsSentLowercased() {
        val first = mapOf("mimeType" to "image/png", "data" to PNG_BASE64)
        val second = mapOf("mimeType" to "IMAGE/JPEG", "data" to JPEG_BASE64)
        val blocks = (AgyImageContent.parse(listOf(first, second)) as AgyImageContent.Parsed.Ok).blocks
        assertEquals("two pictures, two blocks", 2, blocks.size)
        assertEquals("image/png", blocks[0].optString("mimeType"))
        assertEquals("the type is compared case-insensitively and sent lowercased", "image/jpeg", blocks[1].optString("mimeType"))
        assertEquals("image", blocks[1].optString("type"))
    }

    @Test
    fun theChannelListAndTheWrappedArrayReadTheSameWay() {
        // org.json's JSONObject has identity equality, so the records are compared as text: what
        // matters is the same key order and the same values, not the same instance.
        val fromChannel = AgyImageContent.parse(listOf(mapOf("mimeType" to "image/png", "data" to PNG_BASE64)))
        val wrapped = AgyImageContent.parse(JSONArray().put(JSONObject().put("mimeType", "image/png").put("data", PNG_BASE64)))
        val left = (fromChannel as AgyImageContent.Parsed.Ok).blocks
        val right = (wrapped as AgyImageContent.Parsed.Ok).blocks
        assertEquals("one picture, one block", 1, right.size)
        assertEquals(left[0].toString(), right[0].toString())
    }

    @Test
    fun blockBuildsTheSameRecordForOnePicture() {
        val built = AgyImageContent.block("image/png", PNG_BASE64)
        val parsed = (AgyImageContent.parse(listOf(mapOf("mimeType" to "image/png", "data" to PNG_BASE64))) as AgyImageContent.Parsed.Ok).blocks[0]
        assertEquals(parsed.toString(), built.toString())
    }

    // ---- what is refused ----------------------------------------------------

    @Test
    fun aTypeThisClientCannotRecogniseIsRefused() {
        val rejected = AgyImageContent.parse(listOf(mapOf("mimeType" to "image/tiff", "data" to PNG_BASE64)))
            as AgyImageContent.Parsed.Rejected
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
        val fitting = AgyImageContent.parse(tooMany.take(AgyImageContent.MAX_IMAGES))
        assertEquals("nine fit, the tenth does not", AgyImageContent.MAX_IMAGES, (fitting as AgyImageContent.Parsed.Ok).blocks.size)
        // `images` as something that is not a list at all is a host-side mistake, not a turn.
        assertTrue(AgyImageContent.parse("image/png") is AgyImageContent.Parsed.Rejected)
    }

    @Test
    fun onePictureBeyondTheBudgetIsRefused() {
        val oversized = ByteArray(AgyImageContent.MAX_IMAGE_BYTES + 1)
        val data = Base64.getEncoder().encodeToString(oversized)
        val rejected = AgyImageContent.parse(listOf(mapOf("mimeType" to "image/png", "data" to data)))
            as AgyImageContent.Parsed.Rejected
        assertTrue(rejected.detail.contains("MB"))
        assertTrue("the refusal is one short sentence", rejected.detail.length < 200)
        assertFalse("no slice of the base64 is quoted back", rejected.detail.contains("AAA"))
    }

    private companion object {
        /** 1×1 transparent PNG. */
        const val PNG_BASE64 =
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFAAH/q842iQAAAABJRU5ErkJggg=="

        /** The three bytes every JPEG starts with, base64-encoded. */
        const val JPEG_BASE64 = "/9j/"
    }
}
