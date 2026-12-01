package io.github.ccch1mneyyy.dsh_app.agy.acp

import java.util.concurrent.TimeUnit
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * Faults, on a fake child: each one must end the client, not leak, and not grow a buffer.
 *
 * A backlog is the interesting one. The consumer is the UI; when it stops, the reader must not
 * queue the agent's turn forever, because that is a memory leak with a chat attached. The bound is
 * small here on purpose, so the test can reach it in milliseconds.
 */
class AgyAcpClientFaultTest {
    private lateinit var harness: AgyHarness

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

    @Test
    fun aBurstOfUpdatesArrivesInOrder() {
        openReady()
        val turn = harness.promptAsync("pwd")
        val prompt = JSONObject(harness.process.awaitClientRecord()!!)

        for (index in 0 until 200) harness.process.agentSends(Agent.updateRecord("s1", Agent.agentChunk("chunk-$index")))
        harness.process.agentSends(Agent.resultRecord(prompt.getLong("id"), Agent.promptDone("end_turn")))

        assertTrue(turn.get(5, TimeUnit.SECONDS) is AgyCall.Ok<*>)
        assertTrue(harness.waitUntil { harness.listener.updates.size == 200 })
        assertEquals("chunk-0", harness.listener.updates.first().removePrefix("AGENT:"))
        assertEquals("chunk-199", harness.listener.updates.last().removePrefix("AGENT:"))
        for (index in 0 until 200) {
            assertEquals("AGENT:chunk-$index", harness.listener.updates[index])
        }
    }

    @Test
    fun aStalledConsumerFailsClosedInsteadOfGrowingTheQueue() {
        harness.close()
        harness = AgyHarness(
            AgyAcpClient.Config(
                startTimeoutMs = 2_000,
                sessionTimeoutMs = 2_000,
                turnTimeoutMs = 5_000,
                maxQueuedEvents = 2,
                permissionTimeoutMs = 5_000,
            ),
        )
        openReady()
        harness.listener.updateDelayMs = 200
        val turn = harness.promptAsync("pwd")
        val prompt = JSONObject(harness.process.awaitClientRecord()!!)

        for (index in 0 until 40) harness.process.agentSends(Agent.updateRecord("s1", Agent.agentChunk("chunk-$index")))

        assertTrue(harness.waitUntil { harness.listener.faults.any { it.kind == AgyFaultKind.BACKLOG } })
        val result = turn.get(5, TimeUnit.SECONDS)
        assertTrue(result is AgyCall.Err)
        assertTrue((result as AgyCall.Err).failure is AgyFailure.Transport)
        assertEquals(AgyAcpClient.Phase.DEAD, harness.client.phase)
        assertFalse("a dead client writes nothing more", harness.client.cancelTurn())
        assertEquals(0, harness.process.drainClientRecords().size)
    }

    @Test
    fun anOversizedRecordFailsClosedWithoutEchoingIt() {
        harness.close()
        harness = AgyHarness(
            AgyAcpClient.Config(
                startTimeoutMs = 2_000,
                sessionTimeoutMs = 2_000,
                turnTimeoutMs = 5_000,
                // Above the initialize result the harness must read before the turn (143 chars),
                // well below the oversized record this test sends next.
                maxRecordChars = 200,
                permissionTimeoutMs = 5_000,
            ),
        )
        openReady()
        val turn = harness.promptAsync("pwd")
        val prompt = JSONObject(harness.process.awaitClientRecord()!!)

        harness.process.agentSends("SECRET-MARKER " + "x".repeat(300))

        assertTrue(harness.waitUntil { harness.listener.faults.isNotEmpty() })
        val fault = harness.listener.faults[0]
        assertEquals(AgyFaultKind.PROTOCOL, fault.kind)
        assertFalse("a fault never carries the payload", fault.detail.contains("SECRET-MARKER"))
        assertTrue((turn.get(5, TimeUnit.SECONDS) as AgyCall.Err).failure is AgyFailure.Transport)
        assertEquals(AgyAcpClient.Phase.DEAD, harness.client.phase)
    }

    @Test
    fun aGarbageRecordFailsClosedWithoutEchoingIt() {
        openReady()
        val turn = harness.promptAsync("pwd")
        harness.process.awaitClientRecord()

        harness.process.agentSends("SECRET-MARKER is not a record")

        assertTrue(harness.waitUntil { harness.listener.faults.isNotEmpty() })
        val fault = harness.listener.faults[0]
        assertEquals(AgyFaultKind.PROTOCOL, fault.kind)
        assertFalse(fault.detail.contains("SECRET-MARKER"))
        assertTrue((turn.get(5, TimeUnit.SECONDS) as AgyCall.Err).failure is AgyFailure.Transport)
    }

    @Test
    fun aClosedPipeFailsPendingCallsAndIsNotRetried() {
        openReady()
        val turn = harness.promptAsync("pwd")
        harness.process.awaitClientRecord()

        harness.process.agentCloses()

        val result = turn.get(5, TimeUnit.SECONDS)
        assertTrue(result is AgyCall.Err)
        assertTrue((result as AgyCall.Err).failure is AgyFailure.Transport)
        assertTrue(harness.waitUntil { harness.listener.faults.any { it.kind == AgyFaultKind.DISCONNECTED } })
        assertEquals("nothing is re-sent after a disconnect", 0, harness.process.drainClientRecords().size)
        assertEquals(AgyAcpClient.Phase.DEAD, harness.client.phase)
        assertTrue(harness.process.wasDestroyed())
    }

    @Test
    fun closeWritesNothingAndReapsTheChild() {
        openReady()
        harness.client.close()
        assertTrue(harness.process.wasDestroyed())
        assertTrue("closing is not a conversation", harness.process.drainClientRecords().isEmpty())
        assertEquals(AgyAcpClient.Phase.DEAD, harness.client.phase)
    }
}
