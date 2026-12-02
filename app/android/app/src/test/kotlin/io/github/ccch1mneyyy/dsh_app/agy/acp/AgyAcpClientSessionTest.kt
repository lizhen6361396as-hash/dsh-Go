package io.github.ccch1mneyyy.dsh_app.agy.acp

import io.github.ccch1mneyyy.dsh_app.agy.AgyAcpCodes
import java.util.concurrent.TimeUnit
import org.json.JSONArray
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
        // The window closed, not the turn. The only record after it is the one `session/cancel`
        // that asks the agent to stop: the prompt is never re-sent, and the turn stays open until
        // that answer (or a person's process stop) settles it.
        val after = harness.process.drainClientRecords()
        assertEquals(1, after.size)
        val cancel = JSONObject(after[0])
        assertEquals(AcpMessages.METHOD_CANCEL, cancel.optString("method"))
        assertEquals("s1", cancel.optJSONObject("params")!!.optString("sessionId"))
        assertEquals(AgyTurnMachine.Phase.CANCELLING, harness.client.turnPhase())
    }

    @Test
    fun aPromptForAnOldSessionDoesNotReachTheAgent() {
        harness.startAgent()
        harness.openSession()
        val result = harness.client.sendPrompt("hello", expectedSession = "retired-session")
        assertTrue(result is AgyCall.Err)
        assertNull(harness.process.clientRecordOrNull(150))
        assertEquals(AgyAcpClient.Phase.READY, harness.client.phase)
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
        assertEquals("s1", (result as AgyCall.Ok<AgyLoadedSession>).value.sessionId)
        assertEquals("an empty session replayed nothing", 0, result.value.replay.received)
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

    // ---- session selectors: one session, one model ---------------------------

    private fun modelOption(current: String): JSONArray = Agent.options(
        Agent.selectOption(
            "model",
            "Model",
            current,
            category = "model",
            values = listOf(
                "gemini-4-neon" to "Gemini 4 Neon",
                "gemini-4-carbon" to "Gemini 4 Carbon",
            ),
        ),
        Agent.selectOption("thought_level", "Thinking Level", "high", category = "thought_level", values = listOf("low" to "Low", "high" to "High")),
    )

    /** Opens `id` with a catalog, so the tests below start from a real advertisement. */
    private fun openWithCatalog(id: String, current: String = "gemini-4-neon"): String {
        val call = harness.async { harness.client.newSession("/tmp/repo") }
        val rpcId = harness.expectCall(AcpMessages.METHOD_NEW_SESSION)
        harness.process.agentSends(Agent.resultRecord(rpcId, Agent.sessionNewWithOptions(id, modelOption(current))))
        val reply = call.get(3, TimeUnit.SECONDS)
        check(reply is AgyCall.Ok<*>) { "newSession() failed: $reply" }
        return (reply as AgyCall.Ok<String>).value
    }

    @Test
    fun theSessionAnswerIsTheOnlyCatalog() {
        harness.startAgent()
        assertEquals("nothing is offered before a session exists", emptyList<AgyConfigOption>(), harness.client.configOptions())
        openWithCatalog("s1")
        val options = harness.client.configOptions()
        assertEquals(listOf("model", "thought_level"), options.map { it.id })
        assertEquals("gemini-4-neon", options.first().currentValue)
    }

    @Test
    fun modeChangesRequireTheIdleSessionAndAnExactReadback() {
        fun catalog(current: String) = Agent.options(
            Agent.selectOption("mode", "Mode", current, category = "mode", values = listOf(
                "default" to "Default",
                "plan" to "Plan",
                "skip" to "Skip",
            )),
        )
        harness.startAgent()
        val opening = harness.async { harness.client.newSession("/test") }
        val sessionRequest = harness.expectCall(AcpMessages.METHOD_NEW_SESSION)
        harness.process.agentSends(Agent.resultRecord(sessionRequest, Agent.sessionNewWithOptions("s1", catalog("default"))))
        assertTrue(opening.get(3, TimeUnit.SECONDS) is AgyCall.Ok<*>)
        assertTrue(harness.client.setConfigOption("mode", "plan") is AgyCall.Err)
        assertTrue(harness.client.setConfigOption("mode", "plan", "old") is AgyCall.Err)
        assertTrue(harness.client.setConfigOption("mode", "skip", "s1") is AgyCall.Err)
        assertTrue(harness.client.setConfigOption("mode", "auto", "s1") is AgyCall.Err)

        val turn = harness.promptAsync("test")
        val prompt = harness.expectCall(AcpMessages.METHOD_PROMPT)
        assertTrue(harness.client.setConfigOption("mode", "plan", "s1") is AgyCall.Err)
        harness.process.agentSends(Agent.resultRecord(prompt, Agent.promptDone("end_turn")))
        assertTrue(turn.get(3, TimeUnit.SECONDS) is AgyCall.Ok<*>)

        harness.process.agentSends(Agent.permissionRecord(500, "s1", listOf(Agent.option("once", "Allow once", "allow_once"))))
        assertTrue(harness.waitUntil { harness.listener.permissions.size == 1 })
        val approval = harness.listener.permissions.single()
        assertTrue(harness.client.setConfigOption("mode", "plan", "s1") is AgyCall.Err)
        assertNull(harness.process.clientRecordOrNull(150))
        assertTrue(harness.client.answerPermission(approval.requestId, null, approval.generation) is AgyPermissionReply.Rejected)
        assertEquals(500L, JSONObject(harness.process.awaitClientRecord()!!).getLong("id"))

        val change = harness.async { harness.client.setConfigOption("mode", "plan", "s1") }
        val changeRequest = harness.expectCall(AcpMessages.METHOD_SET_CONFIG_OPTION)
        assertTrue(harness.client.newSession("/test") is AgyCall.Err)
        assertTrue(harness.client.sendPrompt("test") is AgyCall.Err)
        harness.process.agentSends(Agent.resultRecord(changeRequest, Agent.configOptionResult(catalog("default"))))
        assertTrue(change.get(3, TimeUnit.SECONDS) is AgyCall.Err)
        assertEquals("default", harness.client.configOptions().single().currentValue)

        val next = harness.async { harness.client.setConfigOption("mode", "plan", "s1") }
        val nextRequest = harness.expectCall(AcpMessages.METHOD_SET_CONFIG_OPTION)
        harness.process.agentSends(Agent.resultRecord(nextRequest, Agent.configOptionResult(catalog("plan"))))
        assertTrue(next.get(3, TimeUnit.SECONDS) is AgyCall.Ok<*>)
        assertEquals("plan", harness.client.configOptions().single().currentValue)
    }

    @Test
    fun setConfigOptionSendsTheAdvertisedValueAndAdoptsTheCompleteAnswer() {
        harness.startAgent()
        val sessionId = openWithCatalog("s1")

        val call = harness.async { harness.client.setConfigOption("model", "gemini-4-carbon") }
        val rpcId = harness.expectCall(AcpMessages.METHOD_SET_CONFIG_OPTION)
        // The dependent option changed with the model: the answer is the whole state, not one value.
        harness.process.agentSends(
            Agent.resultRecord(
                rpcId,
                Agent.configOptionResult(
                    Agent.options(
                        Agent.selectOption(
                            "model",
                            "Model",
                            "gemini-4-carbon",
                            category = "model",
                            values = listOf("gemini-4-neon" to "Gemini 4 Neon", "gemini-4-carbon" to "Gemini 4 Carbon"),
                        ),
                        Agent.selectOption("thought_level", "Thinking Level", "medium", category = "thought_level", values = listOf("medium" to "Medium")),
                    ),
                ),
            ),
        )

        val reply = call.get(3, TimeUnit.SECONDS)
        assertTrue("a confirmed change is Ok: $reply", reply is AgyCall.Ok<*>)
        val adopted = (reply as AgyCall.Ok<List<AgyConfigOption>>).value
        assertEquals("gemini-4-carbon", adopted.first { it.id == "model" }.currentValue)
        assertEquals("the dependent option is not stale", "medium", adopted.first { it.id == "thought_level" }.currentValue)
        assertEquals("the client's own catalog is the answer", adopted, harness.client.configOptions())
        assertEquals("the session is untouched", sessionId, harness.client.sessionId)
        assertEquals("a selector change is not a turn", AgyAcpClient.Phase.READY, harness.client.phase)
        assertEquals(1L, harness.client.generation)
        assertTrue("no approval was raised", harness.listener.permissions.isEmpty())
    }

    @Test
    fun aRejectedChangeKeepsThePreviousValueAndTheSessionReady() {
        harness.startAgent()
        openWithCatalog("s1")
        val before = harness.client.configOptions()

        val call = harness.async { harness.client.setConfigOption("model", "gemini-4-carbon") }
        val rpcId = harness.expectCall(AcpMessages.METHOD_SET_CONFIG_OPTION)
        harness.process.agentSends(Agent.errorRecord(rpcId, -32602, "Unknown model ID: gemini-4-carbon"))

        val reply = call.get(3, TimeUnit.SECONDS)
        assertTrue("the refusal is reported, not thrown: $reply", reply is AgyCall.Err)
        val failure = (reply as AgyCall.Err).failure
        assertTrue("the agent's own rejection is kept: $failure", failure is AgyFailure.Rejected)
        assertEquals(-32602, (failure as AgyFailure.Rejected).code)
        assertEquals("the previous selection is still the truth", before, harness.client.configOptions())
        assertEquals("gemini-4-neon", harness.client.configOptions().first { it.id == "model" }.currentValue)
        assertEquals("a refusal is not a broken session", AgyAcpClient.Phase.READY, harness.client.phase)
        assertEquals("s1", harness.client.sessionId)
        assertTrue("nothing was re-sent", harness.process.awaitClientRecord() == null)
    }

    @Test
    fun aValueTheSessionDidNotAdvertiseIsNeverWritten() {
        harness.startAgent()
        openWithCatalog("s1")

        val unknownValue = harness.client.setConfigOption("model", "gpt-something")
        assertTrue(unknownValue is AgyCall.Err)
        assertTrue((unknownValue as AgyCall.Err).failure is AgyFailure.State)

        val unknownOption = harness.client.setConfigOption("temperature", "1")
        assertTrue(unknownOption is AgyCall.Err)
        assertTrue((unknownOption as AgyCall.Err).failure is AgyFailure.State)

        assertNull("no guessed value reached the wire", harness.process.awaitClientRecord())
        assertEquals("gemini-4-neon", harness.client.configOptions().first { it.id == "model" }.currentValue)
    }

    @Test
    fun aChangeIsAllowedWhileATurnIsRunning() {
        harness.startAgent()
        openWithCatalog("s1")

        val turn = harness.promptAsync("运行 pwd")
        val prompt = JSONObject(harness.process.awaitClientRecord()!!)
        assertEquals("session/prompt", prompt.optString("method"))
        assertEquals(AgyAcpClient.Phase.PROMPTING, harness.client.phase)

        // ACP allows a selector change while the agent is generating; the change must not wait for
        // the turn and must not disturb it.
        val change = harness.async { harness.client.setConfigOption("model", "gemini-4-carbon") }
        val changeId = harness.expectCall(AcpMessages.METHOD_SET_CONFIG_OPTION)
        harness.process.agentSends(
            Agent.resultRecord(changeId, Agent.configOptionResult(
                Agent.options(Agent.selectOption("model", "Model", "gemini-4-carbon", category = "model", values = listOf("gemini-4-carbon" to "Gemini 4 Carbon"))),
            )),
        )
        assertTrue(change.get(3, TimeUnit.SECONDS) is AgyCall.Ok<*>)
        assertEquals("the turn is still the turn", AgyAcpClient.Phase.PROMPTING, harness.client.phase)

        harness.process.agentSends(Agent.resultRecord(prompt.getLong("id"), Agent.promptDone("end_turn")))
        assertEquals("end_turn", (turn.get(3, TimeUnit.SECONDS) as AgyCall.Ok<AgyTurn>).value.stopReason)
        assertEquals(AgyAcpClient.Phase.READY, harness.client.phase)
    }

    @Test
    fun aFailedChangeDoesNotEndARunningTurn() {
        harness.startAgent()
        openWithCatalog("s1")

        val turn = harness.promptAsync("运行 pwd")
        val prompt = JSONObject(harness.process.awaitClientRecord()!!)

        val change = harness.async { harness.client.setConfigOption("model", "gemini-4-carbon") }
        val changeId = harness.expectCall(AcpMessages.METHOD_SET_CONFIG_OPTION)
        harness.process.agentSends(Agent.errorRecord(changeId, -32602, "Unknown model ID: gemini-4-carbon"))
        assertTrue(change.get(3, TimeUnit.SECONDS) is AgyCall.Err)
        assertEquals("the rejected change leaves the turn alone", AgyAcpClient.Phase.PROMPTING, harness.client.phase)
        assertEquals("gemini-4-neon", harness.client.configOptions().first { it.id == "model" }.currentValue)

        harness.process.agentSends(Agent.resultRecord(prompt.getLong("id"), Agent.promptDone("end_turn")))
        assertTrue(turn.get(3, TimeUnit.SECONDS) is AgyCall.Ok<*>)
        assertEquals(AgyAcpClient.Phase.READY, harness.client.phase)
    }

    @Test
    fun theAgentsOwnChangeReplacesTheCatalogButNotTheSession() {
        harness.startAgent()
        openWithCatalog("s1")

        harness.process.agentSends(
            Agent.updateRecord("s1", Agent.configOptionUpdate(
                Agent.options(Agent.selectOption("model", "Model", "gemini-4-hydrogen", category = "model", values = listOf("gemini-4-hydrogen" to "Gemini 4 Hydrogen"))),
            )),
        )
        assertTrue(harness.waitUntil { harness.listener.updates.contains("config:model=gemini-4-hydrogen") })
        assertEquals("gemini-4-hydrogen", harness.client.configOptions().first { it.id == "model" }.currentValue)
        assertEquals("s1", harness.client.sessionId)
        assertEquals(AgyAcpClient.Phase.READY, harness.client.phase)

        // A stale value from the old catalog is refused now, and the new one is accepted.
        assertTrue(harness.client.setConfigOption("model", "gemini-4-neon") is AgyCall.Err)
        assertNull(harness.process.awaitClientRecord())
    }

    @Test
    fun aSecondSessionStartsWithItsOwnCatalog() {
        harness.startAgent()
        openWithCatalog("s1")
        val change = harness.async { harness.client.setConfigOption("model", "gemini-4-carbon") }
        val rpcId = harness.expectCall(AcpMessages.METHOD_SET_CONFIG_OPTION)
        harness.process.agentSends(
            Agent.resultRecord(rpcId, Agent.configOptionResult(
                Agent.options(Agent.selectOption("model", "Model", "gemini-4-carbon", category = "model", values = listOf("gemini-4-carbon" to "Gemini 4 Carbon"))),
            )),
        )
        assertTrue(change.get(3, TimeUnit.SECONDS) is AgyCall.Ok<*>)
        assertEquals("gemini-4-carbon", harness.client.configOptions().first().currentValue)

        // The next session has its own answer: the previous session's choice is not carried over.
        openWithCatalog("s2", current = "gemini-4-neon")
        assertEquals("s2", harness.client.sessionId)
        assertEquals("gemini-4-neon", harness.client.configOptions().first { it.id == "model" }.currentValue)
    }

    @Test
    fun aFailedSessionLeavesThePreviousCatalogIntact() {
        harness.startAgent()
        openWithCatalog("s1")
        val before = harness.client.configOptions()

        val call = harness.async { harness.client.newSession("/tmp/repo") }
        val rpcId = harness.expectCall(AcpMessages.METHOD_NEW_SESSION)
        harness.process.agentSends(Agent.errorRecord(rpcId, -32000, "session limit"))
        assertTrue(call.get(3, TimeUnit.SECONDS) is AgyCall.Err)

        assertEquals("the rejected session changed nothing", before, harness.client.configOptions())
        assertEquals("s1", harness.client.sessionId)
    }

    @Test
    fun aReattachAdoptsTheLoadedSessionsOwnValues() {
        harness.startAgent(loadSession = true)
        openWithCatalog("s1")

        val call = harness.async { harness.client.resumeSession("s2") }
        val rpcId = harness.expectCall(AcpMessages.METHOD_LOAD_SESSION)
        harness.process.agentSends(
            Agent.resultRecord(rpcId, Agent.sessionNewWithOptions("s2", modelOption("gemini-4-carbon")).put("sessionId", "s2")),
        )
        val loaded = call.get(3, TimeUnit.SECONDS)
        assertTrue(loaded is AgyCall.Ok<*>)
        assertEquals("s2", (loaded as AgyCall.Ok<AgyLoadedSession>).value.sessionId)
        assertEquals("s2", harness.client.sessionId)
        assertEquals(
            "the resumed session's model, not the one the page had before",
            "gemini-4-carbon",
            harness.client.configOptions().first { it.id == "model" }.currentValue,
        )
        assertEquals("a reattach is not a turn", AgyAcpClient.Phase.READY, harness.client.phase)
    }

    @Test
    fun aChangeAnsweredAfterTheSessionWasReplacedIsDropped() {
        harness.startAgent()
        openWithCatalog("s1")

        val change = harness.async { harness.client.setConfigOption("model", "gemini-4-carbon") }
        val changeId = harness.expectCall(AcpMessages.METHOD_SET_CONFIG_OPTION)

        // The person opens a new session while the agent still owes the answer.
        val next = harness.async { harness.client.newSession("/tmp/repo") }
        val newId = harness.expectCall(AcpMessages.METHOD_NEW_SESSION)
        harness.process.agentSends(Agent.resultRecord(newId, Agent.sessionNewWithOptions("s2", modelOption("gemini-4-neon"))))
        assertTrue(next.get(3, TimeUnit.SECONDS) is AgyCall.Ok<*>)
        assertEquals("s2", harness.client.sessionId)

        harness.process.agentSends(
            Agent.resultRecord(changeId, Agent.configOptionResult(
                Agent.options(Agent.selectOption("model", "Model", "gemini-4-carbon", category = "model", values = listOf("gemini-4-carbon" to "Gemini 4 Carbon"))),
            )),
        )
        val reply = change.get(3, TimeUnit.SECONDS)
        assertTrue("the late answer is refused: $reply", reply is AgyCall.Err)
        assertTrue((reply as AgyCall.Err).failure is AgyFailure.State)
        assertEquals(
            "the new session keeps its own model",
            "gemini-4-neon",
            harness.client.configOptions().first { it.id == "model" }.currentValue,
        )
        assertEquals(AgyAcpClient.Phase.READY, harness.client.phase)
    }

    // ---- session/load replay: buffered against the load, never a live turn ----------

    @Test
    fun theReplayArrivesWithTheLoadAnswerInOrderAndIsNotDeliveredAsLive() {
        harness.startAgent(loadSession = true)
        val call = harness.async { harness.client.resumeSession("s2") }
        val rpcId = harness.expectCall(AcpMessages.METHOD_LOAD_SESSION)

        // ACP replays the conversation before it answers `session/load`.
        harness.process.agentSends(Agent.updateRecord("s2", Agent.userChunk("那我们先看 ACP")))
        harness.process.agentSends(Agent.updateRecord("s2", Agent.agentChunk("好的，")))
        harness.process.agentSends(Agent.updateRecord("s2", Agent.agentChunk("我来解释。")))
        harness.process.agentSends(Agent.updateRecord("s2", Agent.toolCall("call-1", "read", "read", "completed")))
        harness.process.agentSends(Agent.resultRecord(rpcId, Agent.sessionNew("s2")))

        val reply = call.get(3, TimeUnit.SECONDS)
        assertTrue("the load succeeded: $reply", reply is AgyCall.Ok<*>)
        val loaded = (reply as AgyCall.Ok<AgyLoadedSession>).value
        assertEquals("s2", loaded.sessionId)
        val replay = loaded.replay
        assertEquals("every replayed step is kept", 4, replay.received)
        assertEquals(0, replay.dropped)
        assertTrue("nothing was dropped, so the buffered part is complete", replay.complete)
        assertEquals(
            listOf("USER:那我们先看 ACP", "AGENT:好的，", "AGENT:我来解释。", "tool:call-1:completed"),
            replay.updates.map { describe(it) },
        )
        assertTrue("a replay is not delivered as live updates", harness.listener.updates.isEmpty())
        assertEquals("s2", harness.client.sessionId)
        assertEquals(AgyAcpClient.Phase.READY, harness.client.phase)
    }

    @Test
    fun aLiveUpdateAfterTheLoadAnswerIsDeliveredLiveNotBuffered() {
        harness.startAgent(loadSession = true)
        openWithCatalog("s1")

        val call = harness.async { harness.client.resumeSession("s2") }
        val rpcId = harness.expectCall(AcpMessages.METHOD_LOAD_SESSION)
        harness.process.agentSends(Agent.updateRecord("s2", Agent.agentChunk("history")))
        harness.process.agentSends(Agent.resultRecord(rpcId, Agent.sessionNew("s2")))
        val loaded = (call.get(3, TimeUnit.SECONDS) as AgyCall.Ok<AgyLoadedSession>).value
        assertEquals(1, loaded.replay.received)

        // The answer is in: the session is adopted, so the next update is a live one.
        harness.process.agentSends(Agent.updateRecord("s2", Agent.agentChunk("live")))
        assertTrue(harness.waitUntil { harness.listener.updates.contains("AGENT:live") })
        assertEquals("the replayed chunk was never delivered as live", 1, harness.listener.updates.size)
    }

    @Test
    fun theReplayIsBoundedAndSaysHowMuchItDropped() {
        harness.startAgent(loadSession = true)
        val call = harness.async { harness.client.resumeSession("s2") }
        val rpcId = harness.expectCall(AcpMessages.METHOD_LOAD_SESSION)

        // Three chunks of 30k characters against a 64 KiB budget: the third cannot fit.
        val big = "x".repeat(30_000)
        repeat(3) { index -> harness.process.agentSends(Agent.updateRecord("s2", Agent.agentChunk("$index:" + big))) }
        harness.process.agentSends(Agent.resultRecord(rpcId, Agent.sessionNew("s2")))

        val replay = (call.get(3, TimeUnit.SECONDS) as AgyCall.Ok<AgyLoadedSession>).value.replay
        assertEquals(3, replay.received)
        assertEquals(1, replay.dropped)
        assertFalse("a truncated replay never calls itself complete", replay.complete)
        assertEquals("only the part that fit is kept", 2, replay.updates.size)
        assertTrue("the kept part is charged to the budget", replay.updates.all { it is AgyUpdate.Text })
    }

    @Test
    fun aPermissionRequestDuringLoadIsCancelledAndNeverReachesThePerson() {
        harness.startAgent(loadSession = true)
        val call = harness.async { harness.client.resumeSession("s2") }
        val rpcId = harness.expectCall(AcpMessages.METHOD_LOAD_SESSION)

        val permissionId = 900L
        val options = listOf(Agent.option("allow-once", "Allow once", "allow_once"))
        harness.process.agentSends(Agent.permissionRecord(permissionId, "s2", options))
        val answer = JSONObject(harness.process.awaitClientRecord()!!)
        assertEquals("the agent is answered, not ignored", permissionId, answer.getLong("id"))
        assertEquals(
            "cancelled",
            answer.getJSONObject("result").getJSONObject("outcome").optString("outcome"),
        )

        harness.process.agentSends(Agent.resultRecord(rpcId, Agent.sessionNew("s2")))
        val replay = (call.get(3, TimeUnit.SECONDS) as AgyCall.Ok<AgyLoadedSession>).value.replay
        assertEquals("the refusal is counted", 1, replay.permissionsCancelled)
        assertTrue("no sheet was raised over a rebuilding conversation", harness.listener.permissions.isEmpty())
    }

    @Test
    fun aFailedLoadKeepsThePreviousSessionAndDropsTheReplay() {
        harness.startAgent(loadSession = true)
        openWithCatalog("s1")

        val call = harness.async { harness.client.resumeSession("s2") }
        val rpcId = harness.expectCall(AcpMessages.METHOD_LOAD_SESSION)
        harness.process.agentSends(Agent.updateRecord("s2", Agent.agentChunk("half a history")))
        harness.process.agentSends(Agent.errorRecord(rpcId, -32000, "session not found"))

        val reply = call.get(3, TimeUnit.SECONDS)
        assertTrue("a refused load is an error: $reply", reply is AgyCall.Err)
        assertEquals("s1", harness.client.sessionId)
        assertEquals(AgyAcpClient.Phase.READY, harness.client.phase)
        assertTrue("the half-replayed history is not shown", harness.listener.updates.isEmpty())
        assertEquals("gemini-4-neon", harness.client.configOptions().first { it.id == "model" }.currentValue)
        assertTrue("the captured history went nowhere", harness.process.drainClientRecords().isEmpty())
    }

    @Test
    fun aTimedOutLoadAdoptsNothing() {
        harness = AgyHarness(AgyAcpClient.Config(sessionTimeoutMs = 150))
        harness.startAgent(loadSession = true)
        val call = harness.async { harness.client.resumeSession("s2") }
        harness.expectCall(AcpMessages.METHOD_LOAD_SESSION)
        // No answer at all.
        val reply = call.get(3, TimeUnit.SECONDS)
        assertTrue("a load nobody answered times out: $reply", reply is AgyCall.Err)
        assertTrue((reply as AgyCall.Err).failure === AgyFailure.Timeout)
        assertNull(harness.client.sessionId)
        assertEquals(AgyAcpClient.Phase.INITIALIZED, harness.client.phase)
    }

    @Test
    fun aLoadAnsweredAfterAnotherSessionWasOpenedIsDropped() {
        harness.startAgent(loadSession = true)

        val load = harness.async { harness.client.resumeSession("s2") }
        val loadId = harness.expectCall(AcpMessages.METHOD_LOAD_SESSION)
        harness.process.agentSends(Agent.updateRecord("s2", Agent.agentChunk("old history")))

        // A session is opened while the load is still in flight.
        val fresh = harness.async { harness.client.newSession("/tmp/repo") }
        val newId = harness.expectCall(AcpMessages.METHOD_NEW_SESSION)
        harness.process.agentSends(Agent.resultRecord(newId, Agent.sessionNewWithOptions("s3", modelOption("gemini-4-carbon"))))
        assertTrue(fresh.get(3, TimeUnit.SECONDS) is AgyCall.Ok<*>)

        harness.process.agentSends(Agent.resultRecord(loadId, Agent.sessionNew("s2")))
        val reply = load.get(3, TimeUnit.SECONDS)
        assertTrue("the stale load is refused: $reply", reply is AgyCall.Err)
        assertEquals("s3", harness.client.sessionId)
        assertEquals(
            "the new session keeps its own model",
            "gemini-4-carbon",
            harness.client.configOptions().first { it.id == "model" }.currentValue,
        )
        assertTrue("the old history is not delivered", harness.listener.updates.isEmpty())
    }


    private fun describe(update: AgyUpdate): String = when (update) {
        is AgyUpdate.Text -> "${update.from}:${update.text}"
        is AgyUpdate.ToolCall -> "tool:${update.toolCallId}:${update.status ?: "-"}"
        is AgyUpdate.Plan -> "plan:${update.entries.joinToString("|")}"
        is AgyUpdate.ConfigOptions -> "config:" + update.options.joinToString("|") { it.id }
        is AgyUpdate.Other -> "other:${update.kind}"
    }
}
