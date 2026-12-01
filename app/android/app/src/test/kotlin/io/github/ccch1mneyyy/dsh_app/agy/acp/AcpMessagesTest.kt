package io.github.ccch1mneyyy.dsh_app.agy.acp

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The wire shapes this client is allowed to produce and the ones it reads.
 *
 * Everything here is a string in and a string out: the claims are about what a person's approval
 * can and cannot turn into on the wire, so they are checked without a process.
 */
class AcpMessagesTest {
    // ---- what the client sends ----------------------------------------------

    @Test
    fun initializeAdvertisesNoFileOrTerminalCapability() {
        val record = JSONObject(AcpMessages.initialize(3, "dsh-go", "1"))
        assertEquals("initialize", record.optString("method"))
        val params = record.getJSONObject("params")
        assertEquals(1, params.getInt("protocolVersion"))

        val capabilities = params.getJSONObject("clientCapabilities")
        val fs = capabilities.getJSONObject("fs")
        assertFalse("this client never reads the agent's files", fs.getBoolean("readTextFile"))
        assertFalse("this client never writes files for the agent", fs.getBoolean("writeTextFile"))
        assertFalse("this client never lends a terminal", capabilities.getBoolean("terminal"))
        assertFalse("nothing under clientCapabilities is true", containsTrue(capabilities))
    }

    @Test
    fun promptCarriesOneTextBlockAndNothingElse() {
        val params = paramsOf(AcpMessages.prompt(9, "s1", "运行 pwd"))
        assertEquals("s1", params.optString("sessionId"))
        val blocks = params.getJSONArray("prompt")
        assertEquals("a prompt is exactly the person's text", 1, blocks.length())
        val block = blocks.getJSONObject(0)
        assertEquals("text", block.optString("type"))
        assertEquals("运行 pwd", block.optString("text"))
        assertEquals(2, block.length())
    }

    @Test
    fun cancelIsANotificationAndNeverARequest() {
        val record = JSONObject(AcpMessages.cancel("s1"))
        assertEquals("session/cancel", record.optString("method"))
        assertFalse("a cancel carries no id", record.has("id"))
        assertEquals("s1", record.getJSONObject("params").optString("sessionId"))
    }

    @Test
    fun sessionMessagesCarryNoMcpServers() {
        val fresh = paramsOf(AcpMessages.newSession(4, "/tmp/repo"))
        assertEquals("/tmp/repo", fresh.optString("cwd"))
        assertEquals("this app starts no MCP server for the agent", 0, fresh.getJSONArray("mcpServers").length())

        val resumed = paramsOf(AcpMessages.loadSession(5, "s1", "/tmp/repo"))
        assertEquals("s1", resumed.optString("sessionId"))
        assertEquals(0, resumed.getJSONArray("mcpServers").length())
    }

    @Test
    fun permissionAnswersEchoTheAgentsOwnId() {
        val numeric = JSONObject(AcpMessages.permissionSelected(AcpId.Num(42), "allow-once"))
        assertEquals(42L, numeric.getLong("id"))
        val numericOutcome = numeric.getJSONObject("result").getJSONObject("outcome")
        assertEquals("selected", numericOutcome.optString("outcome"))
        assertEquals("allow-once", numericOutcome.optString("optionId"))

        val textual = JSONObject(AcpMessages.permissionCancelled(AcpId.Text("srv-7")))
        assertEquals("srv-7", textual.optString("id"))
        assertEquals("cancelled", textual.getJSONObject("result").getJSONObject("outcome").optString("outcome"))

        val refused = JSONObject(AcpMessages.methodNotFound(AcpId.Num(8), "fs/read_text_file"))
        assertEquals(-32601, refused.getJSONObject("error").getInt("code"))
        assertEquals(8L, refused.getLong("id"))
    }

    // ---- what the client reads ----------------------------------------------

    @Test
    fun initializeResultKeepsNameVersionAndLoadSessionClaim() {
        val info = AcpMessages.readInitialize(Agent.initializeResult(loadSession = false))!!
        assertEquals(1, info.protocolVersion)
        assertEquals("Antigravity ACP Server", info.agentName)
        assertFalse("resume is off unless the agent says otherwise", info.loadSession)
        assertTrue(info.authMethods.isEmpty())

        assertTrue(AcpMessages.readInitialize(Agent.initializeResult(loadSession = true))!!.loadSession)
        assertNull("no version, no guess", AcpMessages.readInitialize(JSONObject().put("agentCapabilities", JSONObject())))
    }

    @Test
    fun authMethodsAreReportedButNeverActedOn() {
        val result = Agent.initializeResult()
        val methods = JSONArray()
        methods.put(JSONObject().put("id", "oauth-personal"))
        result.put("authMethods", methods)
        val info = AcpMessages.readInitialize(result)!!
        assertEquals(listOf("oauth-personal"), info.authMethods)
    }

    @Test
    fun updatesAreReducedToTheShapesTheChatRenders() {
        val agentText = AcpMessages.parseUpdate(
            JSONObject().put("sessionId", "s1").put("update", Agent.agentChunk("hello")),
        )
        assertEquals(AgyUpdate.Text(AgyUpdate.TextFrom.AGENT, "hello"), agentText)

        val thought = AcpMessages.parseUpdate(
            JSONObject().put("sessionId", "s1").put("update", Agent.thoughtChunk("hmm")),
        )
        assertEquals(AgyUpdate.Text(AgyUpdate.TextFrom.THOUGHT, "hmm"), thought)

        val tool = AcpMessages.parseUpdate(
            JSONObject().put("sessionId", "s1").put("update", Agent.toolCall("call-1", "pwd", "execute", "pending")),
        )
        assertEquals(AgyUpdate.ToolCall("call-1", "pwd", "execute", "pending"), tool)

        val denied = AcpMessages.parseUpdate(
            JSONObject().put("sessionId", "s1").put("update", Agent.toolCallUpdate("call-1", "cancelled")),
        )
        assertEquals(AgyUpdate.ToolCall("call-1", null, null, "cancelled"), denied)

        assertEquals(
            AgyUpdate.Other("available_commands_update"),
            AcpMessages.parseUpdate(
                JSONObject().put("sessionId", "s1").put("update", JSONObject().put("sessionUpdate", "available_commands_update")),
            ),
        )
        assertNull(AcpMessages.parseUpdate(JSONObject().put("sessionId", "s1")))
        assertNull(AcpMessages.parseUpdate(null))
    }

    @Test
    fun permissionKeepsOnlyOneShotChoices() {
        val prompt = AcpMessages.parsePermission(
            JSONObject()
                .put("sessionId", "s1")
                .put(
                    "toolCall",
                    JSONObject().put("toolCallId", "call-1").put("title", "run pwd").put("kind", "execute"),
                )
                .put(
                    "options",
                    JSONArray()
                        .put(Agent.option("allow-once", "Allow once", "allow_once"))
                        .put(Agent.option("allow-always", "Always allow", "allow_always"))
                        .put(Agent.option("reject-once", "Deny", "reject_once"))
                        .put(Agent.option("reject-always", "Always deny", "reject_always")),
                ),
        )!!
        assertEquals(listOf("allow-once", "reject-once"), prompt.options.map { it.optionId })
        assertEquals(setOf("allow-always", "reject-always"), prompt.durable.keys)
        assertEquals("run pwd", prompt.title)
        assertEquals("execute", prompt.kind)
        assertEquals("call-1", prompt.toolCallId)
    }

    @Test
    fun aRequestWithOnlyDurableOptionsHasNothingToClick() {
        val prompt = AcpMessages.parsePermission(
            JSONObject().put(
                "options",
                JSONArray().put(Agent.option("allow-always", "Always allow", "allow_always")),
            ),
        )
        assertNull("a durable grant is never offered to a person", prompt)
        assertNull(AcpMessages.parsePermission(JSONObject()))
    }

    // ---- refusals keep their content to themselves ---------------------------

    @Test
    fun aMalformedRecordIsRefusedWithoutEchoingIt() {
        val record = AcpCodec.parse("hunter2-do-not-log is not a record")
        assertTrue(record is AcpRecord.Invalid)
        val detail = (record as AcpRecord.Invalid).detail
        assertFalse("a refusal never carries the payload", detail.contains("hunter2"))
        assertFalse(detail.contains("do-not-log"))
        assertTrue(detail.contains("chars"))

        val homeless = AcpCodec.parse("{\"secret\":\"hunter2-do-not-log\"}")
        assertTrue(homeless is AcpRecord.Invalid)
        assertFalse((homeless as AcpRecord.Invalid).detail.contains("hunter2"))
    }

    @Test
    fun framingClassifiesRequestsResponsesAndNotifications() {
        assertTrue(AcpCodec.parse("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"session/new\",\"params\":{}}") is AcpRecord.Request)
        assertTrue(AcpCodec.parse("{\"jsonrpc\":\"2.0\",\"method\":\"session/update\",\"params\":{}}") is AcpRecord.Notification)
        assertTrue(AcpCodec.parse("{\"jsonrpc\":\"2.0\",\"id\":2,\"result\":{\"sessionId\":\"s1\"}}") is AcpRecord.Response)
        assertTrue(AcpCodec.parse("{\"jsonrpc\":\"2.0\",\"id\":3,\"error\":{\"code\":-32000,\"message\":\"Authentication required\"}}") is AcpRecord.Response)
        assertTrue(AcpCodec.parse("{\"id\":4,\"jsonrpc\":\"1.0\",\"result\":{}}") is AcpRecord.Invalid)
        assertTrue(AcpCodec.parse("not json at all") is AcpRecord.Invalid)
    }

    // ---- prompt content blocks: text, and an image the agent claims to take ----

    @Test
    fun theAgentsImageClaimIsReadAndAnythingElseIsFalse() {
        fun info(capabilities: JSONObject?): AgyAgentInfo? {
            val result = JSONObject().put("protocolVersion", 1)
            if (capabilities != null) result.put("agentCapabilities", capabilities)
            return AcpMessages.readInitialize(result)
        }
        assertTrue(
            "agy 1.5.21 answers exactly this",
            info(JSONObject().put("loadSession", true).put("promptCapabilities", JSONObject().put("image", true)))!!.promptImages,
        )
        assertFalse(
            "an agent that did not claim images gets no image block",
            info(JSONObject().put("promptCapabilities", JSONObject().put("image", false)))!!.promptImages,
        )
        assertFalse(
            "a missing promptCapabilities is not a claim",
            info(JSONObject().put("loadSession", true))!!.promptImages,
        )
        assertFalse(
            "a non-boolean image field is not a claim",
            info(JSONObject().put("promptCapabilities", JSONObject().put("image", "yes")))!!.promptImages,
        )
    }

    @Test
    fun aPromptOfTextAndImageKeepsTheTextFirstAndPassesTheBlockThrough() {
        val image = JSONObject()
            .put("type", "image")
            .put("mimeType", "image/png")
            .put("data", "iVBORw0KGgo=")
        val params = paramsOf(AcpMessages.prompt(11, "s1", listOf(AcpMessages.textBlock("看图"), image)))
        val blocks = params.getJSONArray("prompt")
        assertEquals(2, blocks.length())
        assertEquals("text", blocks.getJSONObject(0).optString("type"))
        assertEquals("看图", blocks.getJSONObject(0).optString("text"))
        assertEquals("image", blocks.getJSONObject(1).optString("type"))
        assertEquals("image/png", blocks.getJSONObject(1).optString("mimeType"))
        assertEquals("iVBORw0KGgo=", blocks.getJSONObject(1).optString("data"))
    }

    @Test
    fun anImageOnlyPromptCarriesNoEmptyTextBlock() {
        val image = JSONObject().put("type", "image").put("mimeType", "image/jpeg").put("data", "/9j/4AAQ")
        val blocks = paramsOf(AcpMessages.prompt(12, "s1", listOf(image))).getJSONArray("prompt")
        assertEquals("the image is the whole prompt", 1, blocks.length())
        assertEquals("image", blocks.getJSONObject(0).optString("type"))
    }

    // ---- tool output: bounded text and diffs, nothing invented ----------------

    private fun toolUpdateWith(vararg blocks: JSONObject): AgyUpdate.ToolCall? {
        val content = JSONArray()
        blocks.forEach { content.put(it) }
        val params = JSONObject()
            .put("sessionId", "s1")
            .put(
                "update",
                JSONObject()
                    .put("sessionUpdate", "tool_call")
                    .put("toolCallId", "call-1")
                    .put("title", "Update file")
                    .put("kind", "edit")
                    .put("status", "completed")
                    .put("content", content),
            )
        return AcpMessages.parseUpdate(params) as? AgyUpdate.ToolCall
    }

    @Test
    fun aToolCallsTextAndDiffAreReadAsContent() {
        val update = toolUpdateWith(
            JSONObject().put("type", "content").put("content", JSONObject().put("type", "text").put("text", "wrote 3 lines")),
            JSONObject()
                .put("type", "diff")
                .put("path", "/tmp/repo/a.txt")
                .put("oldText", "one")
                .put("newText", "one" + "\n" + "two"),
        )!!
        assertEquals("edit", update.kind)
        assertEquals(2, update.content.size)
        val text = update.content[0] as AgyUpdate.AgyToolContent.Text
        assertEquals("wrote 3 lines", text.text)
        assertFalse(text.truncated)
        val diff = update.content[1] as AgyUpdate.AgyToolContent.Diff
        assertEquals("/tmp/repo/a.txt", diff.path)
        assertEquals("one", diff.oldText)
        assertEquals("one" + "\n" + "two", diff.newText)
        assertFalse(diff.truncated)
    }

    @Test
    fun contentTypesThisBuildDoesNotUnderstandAreDroppedNotGuessed() {
        val update = toolUpdateWith(
            JSONObject().put("type", "image").put("data", "AAAA"),
            JSONObject().put("type", "terminal").put("terminalId", "t1"),
            JSONObject().put("type", "content").put("content", JSONObject().put("type", "resource_link").put("uri", "file:///etc/passwd")),
            JSONObject().put("type", "content").put("content", JSONObject().put("type", "text").put("text", "kept")),
        )!!
        assertEquals("only the text block survives", 1, update.content.size)
        assertEquals("kept", (update.content.single() as AgyUpdate.AgyToolContent.Text).text)
        assertEquals("the rest of the call is untouched", "edit", update.kind)
        assertEquals("completed", update.status)
    }

    @Test
    fun toolOutputIsBoundedAndSaysWhenItWasCut() {
        val big = "x".repeat(AgyUpdate.AgyToolContent.MAX_TEXT_CHARS + 500)
        val update = toolUpdateWith(
            JSONObject().put("type", "content").put("content", JSONObject().put("type", "text").put("text", big)),
            JSONObject().put("type", "content").put("content", JSONObject().put("type", "text").put("text", "after the budget")),
        )!!
        val first = update.content.first() as AgyUpdate.AgyToolContent.Text
        assertTrue("a shortened piece says so", first.truncated)
        assertTrue("and carries the mark", first.text.endsWith(AgyUpdate.AgyToolContent.TRUNCATED_MARK))
        assertTrue(first.text.length <= AgyUpdate.AgyToolContent.MAX_TEXT_CHARS + AgyUpdate.AgyToolContent.TRUNCATED_MARK.length)
        val second = update.content.last() as AgyUpdate.AgyToolContent.Text
        assertTrue("nothing fits after the budget, so only the mark is kept", second.truncated)
    }

    @Test
    fun onlySixteenContentBlocksAreKept() {
        val blocks = (0 until AgyUpdate.AgyToolContent.MAX_BLOCKS + 4).map { index ->
            JSONObject().put("type", "content").put("content", JSONObject().put("type", "text").put("text", "line $index"))
        }
        val update = toolUpdateWith(*blocks.toTypedArray())!!
        assertEquals(AgyUpdate.AgyToolContent.MAX_BLOCKS, update.content.size)
        assertEquals("line 0", (update.content.first() as AgyUpdate.AgyToolContent.Text).text)
    }

    @Test
    fun aDiffSideIsBoundedAndAPathIsClipped() {
        val longPath = "/tmp/" + "d".repeat(600)
        val update = toolUpdateWith(
            JSONObject()
                .put("type", "diff")
                .put("path", longPath)
                .put("oldText", "a".repeat(AgyUpdate.AgyToolContent.MAX_DIFF_CHARS + 10))
                .put("newText", "b".repeat(AgyUpdate.AgyToolContent.MAX_DIFF_CHARS + 10)),
        )!!
        val diff = update.content.single() as AgyUpdate.AgyToolContent.Diff
        assertTrue(diff.truncated)
        assertEquals(AgyUpdate.AgyToolContent.MAX_PATH_CHARS, diff.path.length)
        assertEquals(AgyUpdate.AgyToolContent.MAX_DIFF_CHARS, diff.newText.length)
        assertEquals(AgyUpdate.AgyToolContent.MAX_DIFF_CHARS, diff.oldText?.length)
    }

    // ---- session selectors: the model picker's wire -------------------------

    @Test
    fun setConfigOptionIsARequestWithTheSessionAndTheAdvertisedValue() {
        val record = JSONObject(AcpMessages.setConfigOption(7, "s1", "model", "gemini-4-carbon"))
        assertEquals("session/set_config_option", record.optString("method"))
        assertTrue("a selector change is a request, so it can be confirmed", record.has("id"))
        val params = record.getJSONObject("params")
        assertEquals("s1", params.optString("sessionId"))
        assertEquals("model", params.optString("configId"))
        assertEquals("gemini-4-carbon", params.optString("value"))
        assertEquals("nothing else is invented", 3, params.length())
    }

    @Test
    fun aMissingConfigOptionsFieldIsNotAnEmptyCatalog() {
        assertNull(
            "an answer without the field means the agent advertised no selector",
            AcpMessages.readConfigOptions(JSONObject().put("sessionId", "s1")),
        )
        assertNull(AcpMessages.readConfigOptions(null))
        assertEquals(
            "an explicit empty array is a real, empty answer",
            0,
            AcpMessages.readConfigOptions(JSONObject().put("configOptions", JSONArray()))
                ?.size,
        )
    }

    @Test
    fun onlyUsableSelectOptionsSurvive() {
        val array = Agent.options(
            Agent.selectOption("model", "Model", "gemini-4-carbon", category = "model", values = listOf("gemini-4-neon" to "Gemini 4 Neon", "gemini-4-carbon" to "Gemini 4 Carbon")),
            JSONObject().put("id", "brave_mode").put("name", "Brave").put("type", "boolean").put("currentValue", true),
            JSONObject().put("id", "no_values").put("name", "Empty").put("type", "select").put("options", JSONArray()),
            JSONObject().put("name", "No id").put("type", "select"),
        )
        val options = AcpMessages.readConfigOptions(JSONObject().put("configOptions", array))!!
        assertEquals("only the select option with values is usable", 1, options.size)
        val model = options.single()
        assertEquals("model", model.id)
        assertEquals("Model", model.name)
        assertEquals("model", model.category)
        assertEquals("select", model.type)
        assertEquals("gemini-4-carbon", model.currentValue)
        assertEquals(listOf("gemini-4-neon", "gemini-4-carbon"), model.options.map { it.value })
        assertEquals("Gemini 4 Carbon", model.valueOf("gemini-4-carbon")?.name)
        assertNull("a value the agent did not list is never produced", model.valueOf("gemini-4-hydrogen"))
    }

    @Test
    fun anUnlistedCurrentValueIsKeptAsSentRatherThanReplaced() {
        // The agent may report a current value that is not among the offered ones (a deprecated
        // model, a stale conversation). The client must not silently pick another one.
        val array = Agent.options(
            Agent.selectOption("model", "Model", "gemini-3-legacy", category = "model", values = listOf("gemini-4-neon" to "Gemini 4 Neon")),
        )
        val model = AcpMessages.readConfigOptions(JSONObject().put("configOptions", array))!!.single()
        assertEquals("gemini-3-legacy", model.currentValue)
        assertNull(model.valueOf("gemini-3-legacy"))
    }

    @Test
    fun theV1AndV2SpellingsOfAnOptionsIdentifierBothRead() {
        // ACP v1 calls the option's identifier `id`; v2 renamed it `configId`. The two payloads
        // below are otherwise identical, and both must produce the same picker.
        val v1 = JSONObject()
            .put("id", "model")
            .put("name", "Model")
            .put("category", "model")
            .put("type", "select")
            .put("currentValue", "gemini-4-carbon")
            .put(
                "options",
                JSONArray()
                    .put(JSONObject().put("value", "gemini-4-neon").put("name", "Gemini 4 Neon"))
                    .put(JSONObject().put("value", "gemini-4-carbon").put("name", "Gemini 4 Carbon")),
            )
        val v2 = JSONObject(v1.toString().replaceFirst("\"id\"", "\"configId\""))

        val fromV1 = AcpMessages.readConfigOptions(JSONObject().put("configOptions", Agent.options(v1)))!!.single()
        val fromV2 = AcpMessages.readConfigOptions(JSONObject().put("configOptions", Agent.options(v2)))!!.single()
        assertEquals("model", fromV1.id)
        assertEquals("model", fromV2.id)
        assertEquals(fromV1, fromV2)
        assertEquals("gemini-4-carbon", fromV2.currentValue)
        assertEquals(listOf("gemini-4-neon", "gemini-4-carbon"), fromV2.options.map { it.value })
    }

    @Test
    fun anOptionWithNeitherIdentifierIsDroppedNotTurnedIntoAnEmptyCatalog() {
        val nameless = JSONObject()
            .put("name", "Model")
            .put("type", "select")
            .put("options", JSONArray().put(JSONObject().put("value", "x").put("name", "X")))
        val readable = JSONObject()
            .put("id", "model")
            .put("name", "Model")
            .put("type", "select")
            .put("currentValue", "x")
            .put("options", JSONArray().put(JSONObject().put("value", "x").put("name", "X")))
        val options = AcpMessages.readConfigOptions(
            JSONObject().put("configOptions", Agent.options(nameless, readable)),
        )!!
        assertEquals("the unusable entry is dropped, the usable one is kept", 1, options.size)
        assertEquals("model", options.single().id)
    }

    @Test
    fun groupedValuesAreFlattenedInTheAgentsOrder() {
        val group = JSONObject()
            .put("group", "recommended")
            .put("name", "Recommended")
            .put("options", JSONArray().put(JSONObject().put("value", "a").put("name", "A")))
        val group2 = JSONObject()
            .put("group", "other")
            .put("name", "Other")
            .put("options", JSONArray().put(JSONObject().put("value", "b").put("name", "B")))
        val array = Agent.options(
            JSONObject()
                .put("id", "model")
                .put("name", "Model")
                .put("type", "select")
                .put("currentValue", "b")
                .put("options", JSONArray().put(group).put(group2)),
        )
        val model = AcpMessages.readConfigOptions(JSONObject().put("configOptions", array))!!.single()
        assertEquals("the agent's order is the priority and is kept", listOf("a", "b"), model.options.map { it.value })
        assertEquals("B", model.currentName)
    }

    @Test
    fun aConfigOptionUpdateBecomesATypedUpdateAndNothingElse() {
        val params = JSONObject()
            .put("sessionId", "s1")
            .put(
                "update",
                Agent.configOptionUpdate(
                    Agent.options(Agent.selectOption("model", "Model", "gemini-4-hydrogen", category = "model", values = listOf("gemini-4-hydrogen" to "Gemini 4 Hydrogen"))),
                ),
            )
        val update = AcpMessages.parseUpdate(params)
        assertTrue(update is AgyUpdate.ConfigOptions)
        val options = (update as AgyUpdate.ConfigOptions).options
        assertEquals("gemini-4-hydrogen", options.single().currentValue)

        // An update whose list cannot be read is reported as unknown, never as a wipe.
        val broken = AcpMessages.parseUpdate(
            JSONObject().put("sessionId", "s1").put("update", JSONObject().put("sessionUpdate", "config_option_update")),
        )
        assertTrue(broken is AgyUpdate.Other)
    }

    private fun paramsOf(record: String): JSONObject = JSONObject(record).getJSONObject("params")

    private fun containsTrue(node: JSONObject): Boolean {
        val keys = node.keys()
        while (keys.hasNext()) {
            val value = node.opt(keys.next())
            when (value) {
                is Boolean -> if (value) return true
                is JSONObject -> if (containsTrue(value)) return true
                else -> Unit
            }
        }
        return false
    }
}
