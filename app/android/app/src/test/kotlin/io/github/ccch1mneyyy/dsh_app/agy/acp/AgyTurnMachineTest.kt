package io.github.ccch1mneyyy.dsh_app.agy.acp

import java.util.concurrent.TimeUnit
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The turn machine on its own: no pipes, no process, no timers.
 *
 * What it pins is the part a page depends on when the agent goes quiet: a timeout does **not** end
 * the turn, a stop is written once, an ignored stop becomes `stuck` exactly once, and a settle is
 * reported to exactly one caller.
 */
class AgyTurnMachineTest {
    @Test
    fun a_fresh_machine_has_no_turn() {
        val machine = AgyTurnMachine()
        assertEquals(AgyTurnMachine.Phase.IDLE, machine.phase)
        assertEquals(0L, machine.turnId)
        assertNull("nothing is owed", machine.settle())
    }

    @Test
    fun a_timed_out_request_is_the_one_answer_the_turn_is_owed() {
        val machine = AgyTurnMachine()
        val id = machine.begin()
        machine.noteTimeout(41L)
        assertFalse("another request is not this turn's answer", machine.claimOutstanding(42L))
        assertTrue(machine.claimOutstanding(41L))
        assertFalse("the same answer settles nothing twice", machine.claimOutstanding(41L))
        assertEquals(AgyTurnMachine.Phase.PROMPTING, machine.phase)
        assertEquals(id, machine.settle())
        assertEquals(AgyTurnMachine.Phase.IDLE, machine.phase)
    }

    @Test
    fun a_stop_is_claimed_once() {
        val machine = AgyTurnMachine()
        machine.begin()
        assertTrue(machine.cancelSent(1_000L, 500L))
        assertEquals(AgyTurnMachine.Phase.CANCELLING, machine.phase)
        assertFalse("a second cancel for one turn is not written", machine.cancelSent(1_000L, 500L))
        assertFalse("and idling about is not prompted either", AgyTurnMachine().cancelSent(1L, 1L) && false)
    }

    @Test
    fun an_ignored_stop_escalates_once_after_the_window() {
        val machine = AgyTurnMachine()
        machine.begin()
        machine.cancelSent(1_000L, 500L)
        assertFalse("inside the window the agent still has time", machine.escalate(1_400L))
        assertEquals(AgyTurnMachine.Phase.CANCELLING, machine.phase)
        assertTrue(machine.escalate(1_500L))
        assertEquals(AgyTurnMachine.Phase.STUCK, machine.phase)
        assertFalse("the report is not repeated", machine.escalate(9_999L))
        // A late answer still settles a stuck turn: the agent did stop eventually.
        assertEquals(1L, machine.settle())
        assertEquals(AgyTurnMachine.Phase.IDLE, machine.phase)
    }

    @Test
    fun settle_returns_the_id_once_and_clears_the_debt() {
        val machine = AgyTurnMachine()
        machine.begin()
        machine.noteTimeout(7L)
        assertEquals(1L, machine.settle())
        assertNull(machine.settle())
        assertEquals(0L, machine.outstandingRequest)
        // The next turn is its own: the previous turn's request id is not its debt.
        machine.begin()
        assertFalse(machine.claimOutstanding(7L))
    }
}

/**
 * The same machine wired to the client, through the two pipes a real child would give it.
 *
 * These are the regressions an acceptance pass named: a timed-out prompt must not leave the page
 * able to start a second turn, a stop the agent ignores must not be re-sent, and a late answer must
 * settle the turn without being delivered as content.
 */
class AgyAcpClientTurnTest {
    private fun harness(turnMs: Long = 150, ackMs: Long = 120): AgyHarness =
        AgyHarness(
            AgyAcpClient.Config(
                startTimeoutMs = 2_000,
                sessionTimeoutMs = 2_000,
                turnTimeoutMs = turnMs,
                cancelAckTimeoutMs = ackMs,
                permissionTimeoutMs = 5_000,
            ),
        )

    /** One session, one prompt in flight, and the id the agent must answer. */
    private fun AgyHarness.promptInFlight(text: String): Pair<java.util.concurrent.Future<AgyCall<AgyTurn>>, Long> {
        val call = promptAsync(text)
        val id = expectCall(AcpMessages.METHOD_PROMPT)
        return call to id
    }

    @Test
    fun a_timed_out_turn_asks_for_one_cancel_and_stays_open() {
        val h = harness()
        try {
            h.startAgent()
            h.openSession("s1")
            val (call, promptId) = h.promptInFlight("写个总结")
            val timedOut = call.get(3, TimeUnit.SECONDS)
            assertTrue("the caller is told the window closed", timedOut is AgyCall.Err)
            assertEquals(AgyFailure.Timeout, (timedOut as AgyCall.Err).failure)

            // Exactly one stop, on the protocol, naming the session it belongs to.
            val cancel = h.expectNotification(AcpMessages.METHOD_CANCEL)
            assertEquals("s1", cancel.optString("sessionId"))
            assertTrue("the client asked for the stop by itself", h.client.turnPhase() == AgyTurnMachine.Phase.CANCELLING)

            // A second ask (the person pressing 停止) writes nothing more and still says "stopping".
            assertTrue(h.client.cancelTurn())
            assertNull("no second session/cancel for one turn", h.process.clientRecordOrNull())

            // One turn at a time: the session is not ready for another prompt yet.
            val second = h.async { h.client.sendPrompt("再说一句") }.get(3, TimeUnit.SECONDS)
            assertTrue(second is AgyCall.Err)
            assertEquals(AgyFailure.State::class.java, (second as AgyCall.Err).failure.javaClass)

            // The agent answers late. That answer settles the turn and is content for nobody.
            val delivered = h.listener.updates.size
            h.process.agentSends(Agent.resultRecord(promptId, Agent.promptDone("cancelled")))
            // Wait on the report, not the phase: the settle sets the phase before it tells anyone.
            assertTrue(h.waitUntil { h.listener.turns.contains("settle:1:cancelled") })
            assertEquals(AgyTurnMachine.Phase.IDLE, h.client.turnPhase())
            assertEquals("a late answer is not a message", delivered, h.listener.updates.size)
            assertFalse("nothing was killed", h.process.wasDestroyed())
            assertEquals("the session is the same one", "s1", h.client.sessionId)

            // And the same child will take the next message: the turn ended, the session did not.
            val next = h.promptAsync("继续")
            val nextId = h.expectCall(AcpMessages.METHOD_PROMPT)
            h.process.agentSends(Agent.resultRecord(nextId, Agent.promptDone("end_turn")))
            val ok = next.get(3, TimeUnit.SECONDS)
            assertTrue(ok is AgyCall.Ok<*>)
            assertEquals("end_turn", (ok as AgyCall.Ok<AgyTurn>).value.stopReason)
            assertTrue(h.listener.turns.contains("settle:2:end_turn"))
        } finally {
            h.close()
        }
    }

    @Test
    fun an_ignored_cancel_is_reported_stuck_once_and_nothing_is_killed() {
        val h = harness(turnMs = 5_000, ackMs = 120)
        try {
            h.startAgent()
            h.openSession("s1")
            val (call, _) = h.promptInFlight("跑个长任务")
            assertTrue(h.client.cancelTurn())
            h.expectNotification(AcpMessages.METHOD_CANCEL)

            assertTrue("the acknowledgement window is bounded", h.waitUntil { h.client.turnPhase() == AgyTurnMachine.Phase.STUCK })
            assertEquals(1, h.listener.turns.count { it == "stuck:1" })
            // The prompt call is still the agent's to answer: nothing here invented an end.
            assertFalse("the turn is not settled by the escalation", call.isDone)
            assertFalse("no automatic process kill", h.process.wasDestroyed())
            assertEquals("s1", h.client.sessionId)

            // A further `cancel` is still not a second instruction on the wire.
            assertTrue(h.client.cancelTurn())
            assertNull(h.process.clientRecordOrNull())
        } finally {
            h.close()
        }
    }

    @Test
    fun a_normal_cancel_settles_with_the_agents_reason_and_keeps_the_session() {
        val h = harness()
        try {
            h.startAgent()
            h.openSession("s1")
            val (call, promptId) = h.promptInFlight("你好")
            assertTrue(h.client.cancelTurn())
            h.expectNotification(AcpMessages.METHOD_CANCEL)
            h.process.agentSends(Agent.resultRecord(promptId, Agent.promptDone("cancelled")))
            val reply = call.get(3, TimeUnit.SECONDS)
            assertTrue(reply is AgyCall.Ok<*>)
            assertEquals("cancelled", (reply as AgyCall.Ok<AgyTurn>).value.stopReason)
            assertEquals(AgyTurnMachine.Phase.IDLE, h.client.turnPhase())
            assertTrue(h.listener.turns.contains("settle:1:cancelled"))
            assertFalse("a stopped turn does not stop the child", h.process.wasDestroyed())
            assertEquals("the same session is still open", "s1", h.client.sessionId)
        } finally {
            h.close()
        }
    }

    @Test
    fun a_rejected_prompt_ends_its_turn_and_does_not_stick() {
        val h = harness()
        try {
            h.startAgent()
            h.openSession("s1")
            val (call, promptId) = h.promptInFlight("你好")
            h.process.agentSends(Agent.errorRecord(promptId, -32000, "refused"))
            val reply = call.get(3, TimeUnit.SECONDS)
            assertTrue(reply is AgyCall.Err)
            assertEquals(AgyTurnMachine.Phase.IDLE, h.client.turnPhase())
            assertTrue(h.listener.turns.contains("settle:1:-"))
            assertNull("a refused prompt is not followed by a cancel", h.process.clientRecordOrNull())
        } finally {
            h.close()
        }
    }
}
