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
