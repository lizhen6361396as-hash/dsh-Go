package io.github.ccch1mneyyy.dsh_app.agy.acp

import io.github.ccch1mneyyy.dsh_app.agy.AgyAcpCodes
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * The permission seam: the one place a person's click becomes something the agent may do.
 *
 * Three properties are pinned, because each of them is a red line on a phone:
 *
 *  1. **Nothing is answered automatically.** Between the request and the click the client writes
 *     nothing at all, and the sheet exists only as a callback.
 *  2. **Only one-shot choices can be selected.** `allow_always` / `reject_always` are never offered
 *     to the person, and answering with such an option id is refused and cancelled.
 *  3. **Everything else fails closed.** A stale generation, an unknown option, a dismissed sheet, a
 *     prompt nobody answers, an agent that asks for files or a terminal — each is cancelled on the
 *     wire, and none of them turns into a service.
 */
class AgyAcpClientPermissionTest {
    private lateinit var harness: AgyHarness

    private val allowOnce = Agent.option("allow-once", "Allow once", "allow_once")
    private val allowAlways = Agent.option("allow-always", "Always allow", "allow_always")
    private val rejectOnce = Agent.option("reject-once", "Deny", "reject_once")

    @Before
    fun setUp() {
        harness = AgyHarness()
    }

    @After
    fun tearDown() {
        harness.close()
    }

    private fun openReady() {
        harness.startAgent()
        harness.openSession("s1")
    }

    private fun outcomeOf(record: JSONObject): JSONObject =
        record.getJSONObject("result").getJSONObject("outcome")

    @Test
    fun aPermissionIsNotAnsweredUntilAPersonAnswersIt() {
        openReady()
        harness.process.agentSends(Agent.permissionRecord(100, "s1", listOf(allowOnce, allowAlways, rejectOnce)))
        assertTrue(harness.waitUntil { harness.listener.permissions.size == 1 })
        val request = harness.listener.permissions[0]

        assertEquals("s1", request.sessionId)
        assertEquals("run pwd", request.title)
        assertEquals("call-1", request.toolCallId)
        assertEquals(1L, request.generation)
        assertEquals(
            "only one-shot kinds are offered to the person",
            listOf("allow-once", "reject-once"),
            request.options.map { it.optionId },
        )
        assertEquals("the durable offer is counted, not offered", 1, request.durableOptions)
        assertNull("nothing was answered on its own", harness.process.clientRecordOrNull(400))

        assertTrue(harness.client.answerPermission(request.requestId, "allow-once", request.generation) is AgyPermissionReply.Selected)
        val answer = JSONObject(harness.process.awaitClientRecord()!!)
        assertEquals(100L, answer.getLong("id"))
        assertEquals("selected", outcomeOf(answer).optString("outcome"))
        assertEquals("allow-once", outcomeOf(answer).optString("optionId"))
    }

    @Test
    fun allowAlwaysCanNeverBeSelectedAndIsCancelledInstead() {
        openReady()
        harness.process.agentSends(Agent.permissionRecord(101, "s1", listOf(allowOnce, allowAlways, rejectOnce)))
        assertTrue(harness.waitUntil { harness.listener.permissions.size == 1 })
        val request = harness.listener.permissions[0]

        val reply = harness.client.answerPermission(request.requestId, "allow-always", request.generation)
        assertTrue(reply is AgyPermissionReply.Refused)
        assertEquals(AgyAcpCodes.PERMISSION_ALWAYS_REFUSED, (reply as AgyPermissionReply.Refused).code)
        val answer = JSONObject(harness.process.awaitClientRecord()!!)
        assertEquals("the agent is not left waiting", "cancelled", outcomeOf(answer).optString("outcome"))
        assertFalse(answer.toString().contains("allow-always"))
    }

    @Test
    fun aDurableOnlyRequestIsCancelledWithoutShowingASheet() {
        openReady()
        harness.process.agentSends(Agent.permissionRecord(102, "s1", listOf(allowAlways)))
        val answer = JSONObject(harness.process.awaitClientRecord()!!)
        assertEquals(102L, answer.getLong("id"))
        assertEquals("cancelled", outcomeOf(answer).optString("outcome"))
        assertEquals("a durable grant is never a sheet", 0, harness.listener.permissions.size)
    }

    @Test
    fun anUnknownOptionIsRefusedAndCancelled() {
        openReady()
        harness.process.agentSends(Agent.permissionRecord(103, "s1", listOf(allowOnce, rejectOnce)))
        assertTrue(harness.waitUntil { harness.listener.permissions.size == 1 })
        val request = harness.listener.permissions[0]

        val reply = harness.client.answerPermission(request.requestId, "something-else", request.generation)
        assertTrue(reply is AgyPermissionReply.Refused)
        assertEquals(AgyAcpCodes.PERMISSION_UNKNOWN_OPTION, (reply as AgyPermissionReply.Refused).code)
        assertEquals("cancelled", outcomeOf(JSONObject(harness.process.awaitClientRecord()!!)).optString("outcome"))
    }

    @Test
    fun dismissingTheSheetCancelsTheRequest() {
        openReady()
        harness.process.agentSends(Agent.permissionRecord(104, "s1", listOf(allowOnce, rejectOnce)))
        assertTrue(harness.waitUntil { harness.listener.permissions.size == 1 })
        val request = harness.listener.permissions[0]

        assertTrue(harness.client.answerPermission(request.requestId, null, request.generation) is AgyPermissionReply.Rejected)
        assertEquals("cancelled", outcomeOf(JSONObject(harness.process.awaitClientRecord()!!)).optString("outcome"))
    }

    @Test
    fun anAnswerForAnOlderGenerationIsRefused() {
        openReady()
        harness.process.agentSends(Agent.permissionRecord(105, "s1", listOf(allowOnce, rejectOnce)))
        assertTrue(harness.waitUntil { harness.listener.permissions.size == 1 })
        val request = harness.listener.permissions[0]

        val stale = harness.client.answerPermission(request.requestId, "allow-once", request.generation - 1)
        assertTrue(stale is AgyPermissionReply.Refused)
        assertEquals(AgyAcpCodes.PERMISSION_STALE, (stale as AgyPermissionReply.Refused).code)
        assertNull("a stale answer writes nothing", harness.process.clientRecordOrNull(150))

        assertTrue(harness.client.answerPermission(request.requestId, "reject-once", request.generation) is AgyPermissionReply.Selected)
        assertEquals(
            "the person's later choice is the one that goes out",
            "reject-once",
            outcomeOf(JSONObject(harness.process.awaitClientRecord()!!)).optString("optionId"),
        )
    }

    @Test
    fun anUnansweredRequestExpiresAsCancelled() {
        harness.close()
        harness = AgyHarness(
            AgyAcpClient.Config(
                startTimeoutMs = 2_000,
                sessionTimeoutMs = 2_000,
                turnTimeoutMs = 2_000,
                permissionTimeoutMs = 150,
            ),
        )
        openReady()
        harness.process.agentSends(Agent.permissionRecord(106, "s1", listOf(allowOnce, rejectOnce)))
        assertTrue(harness.waitUntil { harness.listener.permissions.size == 1 })
        val request = harness.listener.permissions[0]

        assertTrue(harness.waitUntil { harness.listener.expired.contains(request.requestId) })
        assertEquals("cancelled", outcomeOf(JSONObject(harness.process.awaitClientRecord()!!)).optString("outcome"))
        assertTrue(
            "an expired request cannot be answered later",
            harness.client.answerPermission(request.requestId, "allow-once", request.generation) is AgyPermissionReply.Refused,
        )
    }

    @Test
    fun aPermissionForAnotherSessionIsCancelled() {
        openReady()
        harness.process.agentSends(Agent.permissionRecord(107, "somewhere-else", listOf(allowOnce, rejectOnce)))
        assertEquals("cancelled", outcomeOf(JSONObject(harness.process.awaitClientRecord()!!)).optString("outcome"))
        assertEquals(0, harness.listener.permissions.size)
    }

    @Test
    fun aFileOrTerminalRequestIsRefusedNotServed() {
        openReady()
        harness.process.agentSends(
            JSONObject()
                .put("jsonrpc", AcpCodec.JSONRPC)
                .put("id", 200)
                .put("method", "fs/read_text_file")
                .put("params", JSONObject().put("path", "/root/.gemini/oauth-token"))
                .toString(),
        )
        val answer = JSONObject(harness.process.awaitClientRecord()!!)
        assertEquals(200L, answer.getLong("id"))
        assertEquals(-32601, answer.getJSONObject("error").getInt("code"))
        assertTrue(harness.waitUntil { harness.listener.unsupported.contains("fs/read_text_file") })
        assertEquals("no file is ever read for the agent", 0, harness.listener.permissions.size)
        assertTrue("a refusal is not a fault", harness.listener.faults.isEmpty())

        val turn = harness.promptAsync("pwd")
        val prompt = JSONObject(harness.process.awaitClientRecord()!!)
        assertEquals("session/prompt", prompt.optString("method"))
        harness.process.agentSends(Agent.resultRecord(prompt.getLong("id"), Agent.promptDone("end_turn")))
        assertTrue("the session survives a refused method", turn.get(3, java.util.concurrent.TimeUnit.SECONDS) is AgyCall.Ok<*>)
    }
}
