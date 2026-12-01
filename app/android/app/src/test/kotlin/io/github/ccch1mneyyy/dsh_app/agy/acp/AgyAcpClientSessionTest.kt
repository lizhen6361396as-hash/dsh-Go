package io.github.ccch1mneyyy.dsh_app.agy.acp

import io.github.ccch1mneyyy.dsh_app.agy.AgyAcpCodes
import java.util.concurrent.TimeUnit
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * The session state machine on a fake child.
 *
 * The claims pinned here are the ones that would be a red line on a phone: one turn at a time, no
 * prompt before a session exists, no blank prompt on the wire, a replacement that is transactional
 * and cancels the approvals of the session it replaces, a resume only after the agent advertises
 * it, and above all **no replay** — a failure is reported, never re-sent, and a resume never turns
 * into a prompt.
 */
class AgyAcpClientSessionTest {
    private lateinit var harness: AgyHarness

    @Before
    fun setUp() {
        harness = AgyHarness()
    }

    @After
    fun tearDown() {
        harness.close()
    }

    @Test
    fun initializeThenSessionThenPromptUsesTheWireAsSpecified() {
        val info = harness.startAgent()
        assertEquals(1, info.protocolVersion)
        assertEquals("Antigravity ACP Server", info.agentName)
        assertEquals(AgyAcpClient.Phase.INITIALIZED, harness.client.phase)
        assertEquals(0L, harness.client.generation)

        val sessionId = harness.openSession("s1")
        assertEquals("s1", sessionId)
        assertEquals("s1", harness.client.sessionId)
        assertEquals("a session stamps a new generation", 1L, harness.client.generation)
        assertEquals(AgyAcpClient.Phase.READY, harness.client.phase)

        val turn = harness.promptAsync("运行 pwd")
        val prompt = JSONObject(harness.process.awaitClientRecord()!!)
        assertEquals("session/prompt", prompt.optString("method"))
        val params = prompt.getJSONObject("params")
        assertEquals("s1", params.optString("sessionId"))
        val blocks = params.getJSONArray("prompt")
        assertEquals(1, blocks.length())
        assertEquals("运行 pwd", blocks.getJSONObject(0).optString("text"))

        harness.process.agentSends(Agent.updateRecord("s1", Agent.agentChunk("hi")))
        harness.process.agentSends(Agent.updateRecord("s1", Agent.toolCallUpdate("call-1", "completed")))
        harness.process.agentSends(Agent.resultRecord(prompt.getLong("id"), Agent.promptDone("end_turn")))

        val result = turn.get(3, TimeUnit.SECONDS)
        assertTrue(result is AgyCall.Ok<*>)
        assertEquals("end_turn", (result as AgyCall.Ok<AgyTurn>).value.stopReason)
        assertTrue(harness.waitUntil { harness.listener.updates.size == 2 })
        assertEquals(listOf("AGENT:hi", "tool:call-1:completed"), harness.listener.updates.toList())
        assertEquals(AgyAcpClient.Phase.READY, harness.client.phase)
    }

    @Test
    fun aSecondSessionReplacesTheFirstInsteadOfBeingRefused() {
        harness.startAgent()
        harness.openSession("s1")

        val call = harness.async { harness.client.newSession("/tmp/repo") }
        val id = harness.expectCall(AcpMessages.METHOD_NEW_SESSION)
        harness.process.agentSends(Agent.resultRecord(id, Agent.sessionNew("s2")))
        val reply = call.get(3, TimeUnit.SECONDS)

        assertTrue(reply is AgyCall.Ok<*>)
        assertEquals("s2", (reply as AgyCall.Ok<String>).value)
        assertEquals("the client speaks for the new session", "s2", harness.client.sessionId)
        // A new session is a new stamp: an answer minted for the old one can never apply to it.
        assertEquals(2L, harness.client.generation)
        assertEquals(AgyAcpClient.Phase.READY, harness.client.phase)
    }

    @Test
    fun aFailedReplacementLeavesThePreviousSessionUsable() {
        harness.startAgent()
        harness.openSession("s1")

        val call = harness.async { harness.client.newSession("/tmp/repo") }
        val id = harness.expectCall(AcpMessages.METHOD_NEW_SESSION)
        harness.process.agentSends(Agent.errorRecord(id, -32603, "no new session for you"))
        val reply = call.get(3, TimeUnit.SECONDS)

        assertTrue(reply is AgyCall.Err)
        assertEquals("the old session survives a refused replacement", "s1", harness.client.sessionId)
        assertEquals(1L, harness.client.generation)
        assertEquals(AgyAcpClient.Phase.READY, harness.client.phase)
    }

    @Test
    fun replacingASessionCancelsTheApprovalsItHadPending() {
        harness.startAgent()
        harness.openSession("s1")
        harness.process.agentSends(
            Agent.permissionRecord(100, "s1", listOf(Agent.option("allow-once", "Allow once", "allow_once"))),
        )
        assertTrue(harness.waitUntil { harness.listener.permissions.size == 1 })
        val stale = harness.listener.permissions[0]
        harness.process.drainClientRecords()

        val call = harness.async { harness.client.newSession("/tmp/repo") }
        val id = harness.expectCall(AcpMessages.METHOD_NEW_SESSION)
        harness.process.agentSends(Agent.resultRecord(id, Agent.sessionNew("s2")))
        assertTrue(call.get(3, TimeUnit.SECONDS) is AgyCall.Ok<*>)

        // The agent is told the old prompt is cancelled instead of being left waiting for it.
        assertTrue(
            "the replaced session's prompt is cancelled on the wire",
            harness.process.drainClientRecords().any { it.contains("cancelled") },
        )
        // And the click a person made for the old card can never reach the new session.
        val answered = harness.client.answerPermission(stale.requestId, "allow-once", stale.generation)
        assertTrue(answered is AgyPermissionReply.Refused)
        assertEquals(AgyAcpCodes.PERMISSION_STALE, (answered as AgyPermissionReply.Refused).code)
    }

    @Test
    fun aPromptBeforeASessionIsRefused() {
        harness.startAgent()
        val refused = harness.client.sendPrompt("hello")
        assertTrue(refused is AgyCall.Err)
        assertTrue((refused as AgyCall.Err).failure is AgyFailure.State)
        assertNull(harness.process.clientRecordOrNull(150))
    }

    @Test
    fun aBlankPromptIsNeverSent() {
        harness.startAgent()
        harness.openSession()
        val refused = harness.client.sendPrompt("  \n\t ")
        assertTrue(refused is AgyCall.Err)
        assertNull("a blank prompt is not a message", harness.process.clientRecordOrNull(150))
        assertEquals(AgyAcpClient.Phase.READY, harness.client.phase)
    }

    @Test
    fun cancelSendsANotificationOnlyWhileATurnRuns() {
        harness.startAgent()
        harness.openSession()
        assertFalse("no turn is running yet", harness.client.cancelTurn())

        val turn = harness.promptAsync("pwd")
        val prompt = JSONObject(harness.process.awaitClientRecord()!!)
        assertEquals("session/prompt", prompt.optString("method"))
        assertTrue(harness.client.cancelTurn())

        val cancel = JSONObject(harness.process.awaitClientRecord()!!)
        assertEquals("session/cancel", cancel.optString("method"))
        assertFalse("a cancel is not a request", cancel.has("id"))

        harness.process.agentSends(Agent.resultRecord(prompt.getLong("id"), Agent.promptDone("cancelled")))
        val result = turn.get(3, TimeUnit.SECONDS)
        assertTrue((result as AgyCall.Ok<AgyTurn>).value.cancelled)
        assertFalse("the turn is over", harness.client.cancelTurn())
    }

    @Test
    fun aRejectedPromptIsReportedAndNeverReplayed() {
        harness.startAgent()
        harness.openSession()
        val turn = harness.promptAsync("pwd")
        val prompt = JSONObject(harness.process.awaitClientRecord()!!)
        harness.process.agentSends(Agent.errorRecord(prompt.getLong("id"), -32000, "Authentication required"))

        val result = turn.get(3, TimeUnit.SECONDS)
        assertTrue(result is AgyCall.Err)
        val failure = (result as AgyCall.Err).failure
        assertTrue(failure is AgyFailure.Rejected)
        val rejected = failure as AgyFailure.Rejected
        assertEquals(-32000, rejected.code)
        assertEquals("Authentication required", rejected.message)
        assertEquals("a failure is not a reason to write again", 0, harness.process.drainClientRecords().size)
        assertEquals(AgyAcpClient.Phase.READY, harness.client.phase)
    }

    @Test
    fun aTimedOutTurnStaysPromptingUntilItIsCancelled() {
        harness.close()
        harness = AgyHarness(
            AgyAcpClient.Config(
                startTimeoutMs = 2_000,
                sessionTimeoutMs = 2_000,
                turnTimeoutMs = 150,
                permissionTimeoutMs = 5_000,
            ),
        )
        harness.startAgent()
        harness.openSession()
        val turn = harness.promptAsync("pwd")
        assertEquals("session/prompt", JSONObject(harness.process.awaitClientRecord()!!).optString("method"))
        val result = turn.get(3, TimeUnit.SECONDS)
        assertTrue(result is AgyCall.Err)
        assertEquals(AgyFailure.Timeout, (result as AgyCall.Err).failure)
        assertEquals("the agent may still be running it", AgyAcpClient.Phase.PROMPTING, harness.client.phase)
        assertFalse("nothing was re-sent", harness.process.drainClientRecords().isNotEmpty())
    }

    @Test
    fun resumeWithoutTheAgentsClaimWritesNothing() {
        harness.startAgent(loadSession = false)
        val refused = harness.client.resumeSession("s1")
        assertTrue(refused is AgyCall.Err)
        assertTrue((refused as AgyCall.Err).failure is AgyFailure.State)
        assertNull("session/load is not probed hopefully", harness.process.clientRecordOrNull(150))
        assertNull(harness.client.sessionId)
    }

    @Test
    fun resumeWithTheClaimLoadsAndNeverPrompts() {
        harness.startAgent(loadSession = true)
        val call = harness.async { harness.client.resumeSession("s1", "/tmp/repo") }
        val load = JSONObject(harness.process.awaitClientRecord()!!)
        assertEquals("session/load", load.optString("method"))
        val params = load.getJSONObject("params")
        assertEquals("s1", params.optString("sessionId"))
        assertEquals("/tmp/repo", params.optString("cwd"))
        assertEquals(0, params.getJSONArray("mcpServers").length())

        harness.process.agentSends(Agent.resultRecord(load.getLong("id"), JSONObject()))
        val result = call.get(3, TimeUnit.SECONDS)
        assertTrue(result is AgyCall.Ok<*>)
        assertEquals("s1", (result as AgyCall.Ok<String>).value)
        assertEquals("a resume is its own generation", 1L, harness.client.generation)
        assertEquals("resuming never sends a prompt", 0, harness.process.drainClientRecords().size)
    }

    @Test
    fun updatesForAnotherSessionAreNotShown() {
        harness.startAgent()
        harness.openSession("s1")
        harness.process.agentSends(Agent.updateRecord("other", Agent.agentChunk("not mine")))
        harness.process.agentSends(Agent.updateRecord("s1", Agent.agentChunk("mine")))
        assertTrue(harness.waitUntil { harness.listener.updates.size == 1 })
        assertEquals(listOf("AGENT:mine"), harness.listener.updates.toList())
    }
}
