package io.github.ccch1mneyyy.dsh_app.pi

import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.EngineMode
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.TurnAccounting
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.TurnBusy
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * The turn counter: per engine, per token, and it must come back to zero.
 *
 * Three defects are pinned here, all of them live before v30:
 *
 *  1. `send` entered the counter on every prompt record while only one exit happened per turn, so
 *     every turn left one unit behind — and an interjection doubled it. A leaked counter is not
 *     cosmetic: every later switch reports `engine_busy` and asks the person to confirm a switch that
 *     is not busy at all.
 *  2. one global count was cleared wholesale when the Pi host exited, so with both engines on a Pi
 *     exit marked a running DSH turn as finished.
 *  3. a replayed `turn {active:true}` for the **same token** counted twice (the Dart side puts a
 *     request back and re-sends it), which leaked a unit exactly like (1).
 */
class TurnAccountingTest {

    @Before fun setUp() = TurnBusy.reset()

    @After fun tearDown() = TurnBusy.reset()

    @Test
    fun aTurnWithPromptsAndOneSettleReturnsToZero() {
        TurnAccounting.onTurnCall(EngineMode.PI, "t1", active = true)
        assertTrue(TurnBusy.busy)
        assertEquals(1, TurnBusy.depthFor(EngineMode.PI))

        repeat(5) { TurnAccounting.onRecord(EngineMode.PI, "prompt") }
        assertEquals("a prompt is not a turn boundary", 1, TurnBusy.depthFor(EngineMode.PI))

        TurnAccounting.onRecord(EngineMode.PI, "agent_settled")
        assertEquals(0, TurnBusy.depthFor(EngineMode.PI))
        assertFalse(TurnBusy.busy)
    }

    @Test
    fun aClosedTurnReturnsToZeroWithoutASettle() {
        TurnAccounting.onTurnCall(EngineMode.DSH, "t1", active = true)
        repeat(3) { TurnAccounting.onRecord(EngineMode.DSH, "prompt") }
        TurnAccounting.onTurnCall(EngineMode.DSH, "t1", active = false)
        assertEquals(0, TurnBusy.depthFor(EngineMode.DSH))
        assertFalse(TurnBusy.busy)
    }

    @Test
    fun otherRecordsDoNotMoveTheCounter() {
        TurnAccounting.onTurnCall(EngineMode.PI, "t1", active = true)
        for (type in listOf("agent_start", "message_update", "tool_call", "prompt", null)) {
            TurnAccounting.onRecord(EngineMode.PI, type)
        }
        assertEquals(1, TurnBusy.depthFor(EngineMode.PI))
        TurnAccounting.onRecord(EngineMode.PI, "agent_settled")
        assertEquals(0, TurnBusy.depthFor(EngineMode.PI))
    }

    @Test
    fun anExtraSettleCannotGoNegative() {
        TurnAccounting.onTurnCall(EngineMode.PI, "t1", active = true)
        TurnAccounting.onRecord(EngineMode.PI, "agent_settled")
        TurnAccounting.onRecord(EngineMode.PI, "agent_settled")
        TurnAccounting.onTurnCall(EngineMode.PI, "t1", active = false)
        assertEquals(0, TurnBusy.depthFor(EngineMode.PI))
        assertFalse(TurnBusy.busy)
    }

    @Test
    fun twoInterleavedTurnsCountSeparately() {
        // A delegation adds its own unit on top of the master's open turn (see PiDelegation): the
        // counter is a depth, not a boolean — and the depth is the master's engine's.
        TurnAccounting.onTurnCall(EngineMode.DSH, "t1", active = true)
        TurnBusy.enter(EngineMode.DSH)
        assertEquals(2, TurnBusy.depthFor(EngineMode.DSH))
        TurnBusy.exit(EngineMode.DSH)
        assertEquals("the master's turn is still open", 1, TurnBusy.depthFor(EngineMode.DSH))
        TurnAccounting.onRecord(EngineMode.DSH, "agent_settled")
        assertEquals(0, TurnBusy.depthFor(EngineMode.DSH))
    }

    // ── per token: a replayed boundary is not a second turn ────────────────────────────

    @Test
    fun theSameTokenOpenedTwiceCountsOnce() {
        assertTrue(TurnAccounting.onTurnCall(EngineMode.DSH, "turn-1", active = true))
        assertFalse(
            "a replayed turn {active:true} must not count twice",
            TurnAccounting.onTurnCall(EngineMode.DSH, "turn-1", active = true),
        )
        assertEquals(1, TurnBusy.depthFor(EngineMode.DSH))
        assertTrue(TurnBusy.isOpen(EngineMode.DSH, "turn-1"))

        // …and one settle closes it, so the replay cannot leave a unit behind.
        TurnAccounting.onRecord(EngineMode.DSH, "agent_settled")
        assertEquals(0, TurnBusy.depthFor(EngineMode.DSH))
        assertFalse(TurnBusy.busy)
    }

    @Test
    fun closingAnUnknownTokenChangesNothing() {
        TurnAccounting.onTurnCall(EngineMode.DSH, "turn-1", active = true)
        TurnAccounting.onTurnCall(EngineMode.DSH, "never-opened", active = false)
        TurnBusy.exit(EngineMode.DSH, "never-opened")
        assertEquals("an unknown token is a no-op, not a free exit", 1, TurnBusy.depthFor(EngineMode.DSH))
        assertTrue(TurnBusy.isOpen(EngineMode.DSH, "turn-1"))
    }

    @Test
    fun twoTurnsOfOneChatDoNotCross() {
        TurnAccounting.onTurnCall(EngineMode.PI, "a", active = true)
        TurnAccounting.onTurnCall(EngineMode.PI, "b", active = true)
        assertEquals(2, TurnBusy.depthFor(EngineMode.PI))

        // Closing "a" leaves "b" open, and a settle closes the newest one — never both at once.
        TurnAccounting.onTurnCall(EngineMode.PI, "a", active = false)
        assertEquals(1, TurnBusy.depthFor(EngineMode.PI))
        assertTrue(TurnBusy.isOpen(EngineMode.PI, "b"))

        TurnAccounting.onRecord(EngineMode.PI, "agent_settled")
        assertEquals(0, TurnBusy.depthFor(EngineMode.PI))
        assertFalse(TurnBusy.busy)
    }

    @Test
    fun aSettleClosesTheNewestTurnOfThatEngineOnly() {
        TurnAccounting.onTurnCall(EngineMode.PI, "older", active = true)
        TurnAccounting.onTurnCall(EngineMode.PI, "newer", active = true)
        TurnAccounting.onRecord(EngineMode.PI, "agent_settled")
        assertEquals(listOf("older"), TurnBusy.openTokens(EngineMode.PI))
    }

    @Test
    fun aTurnWithoutATokenStillCounts() {
        // The channel always sends a turn, but a missing token must not silently drop the busy flag.
        TurnAccounting.onTurnCall(EngineMode.DSH, null, active = true)
        assertEquals(1, TurnBusy.depthFor(EngineMode.DSH))
        TurnAccounting.onTurnCall(EngineMode.DSH, null, active = false)
        assertEquals(0, TurnBusy.depthFor(EngineMode.DSH))
    }

    // ── the cross-engine defect ─────────────────────────────────────────────────────────

    @Test
    fun aPiHostExitLeavesAnOpenDshTurnBusy() {
        // Both chats are working: the DSH turn is open, Pi is mid-turn.
        TurnAccounting.onTurnCall(EngineMode.DSH, "dsh-turn", active = true)
        TurnAccounting.onTurnCall(EngineMode.PI, "pi-turn", active = true)
        assertTrue(TurnBusy.busyIn(EngineMode.DSH))
        assertTrue(TurnBusy.busyIn(EngineMode.PI))

        // The Pi host exits (PiProcess.finish → resetEngine(PI)): Pi's turns cannot outlive it.
        TurnBusy.resetEngine(EngineMode.PI)

        assertEquals("Pi is back to zero", 0, TurnBusy.depthFor(EngineMode.PI))
        assertFalse(TurnBusy.busyIn(EngineMode.PI))
        assertEquals("the DSH turn is untouched", 1, TurnBusy.depthFor(EngineMode.DSH))
        assertTrue("the app is still busy: a DSH turn is running", TurnBusy.busy)
    }

    @Test
    fun resettingOneEngineNeverTouchesTheOther() {
        TurnAccounting.onTurnCall(EngineMode.DSH, "dsh-turn", active = true)
        TurnAccounting.onTurnCall(EngineMode.PI, "pi-turn", active = true)
        TurnBusy.resetEngine(EngineMode.DSH)
        assertEquals(0, TurnBusy.depthFor(EngineMode.DSH))
        assertEquals(1, TurnBusy.depthFor(EngineMode.PI))
        assertTrue(TurnBusy.busy)
    }

    @Test
    fun resettingAnEngineThatNeverCountedIsHarmless() {
        TurnAccounting.onTurnCall(EngineMode.DSH, "dsh-turn", active = true)
        TurnBusy.resetEngine(EngineMode.PI)
        assertEquals(1, TurnBusy.depthFor(EngineMode.DSH))
        assertTrue(TurnBusy.busy)
    }
}
